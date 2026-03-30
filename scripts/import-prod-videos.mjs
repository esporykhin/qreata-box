import { mkdir, readFile, writeFile } from "node:fs/promises";
import { createWriteStream } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { pipeline } from "node:stream/promises";
import { fileURLToPath } from "node:url";

const ROOT_DIR = resolve(fileURLToPath(new URL("..", import.meta.url)));
const DEFAULT_RUNTIME_DIR = join(ROOT_DIR, ".qreata-box-runtime");
const DEFAULT_QREATA_ENV_PATH = "/Users/evgeny/Desktop/Проекты разработка/qreata/.env";
const IMPORT_COUNT = Number(process.env.QREATA_BOX_PROD_IMPORT_COUNT ?? 3);
const MAX_FILE_SIZE_BYTES = Number(process.env.QREATA_BOX_PROD_IMPORT_MAX_BYTES ?? 55 * 1024 * 1024);
const TARGET_USER_ID = "user_demo";
const TARGET_ORGANIZATION_ID = "org_demo";

function parseEnvFile(content) {
  return Object.fromEntries(
    content
      .split(/\r?\n/)
      .filter(Boolean)
      .filter((line) => !line.startsWith("#"))
      .map((line) => {
        const separatorIndex = line.indexOf("=");
        return [line.slice(0, separatorIndex), line.slice(separatorIndex + 1)];
      })
  );
}

function publicStorageUrl(baseUrl, bucket, objectPath) {
  return `${baseUrl}/storage/v1/object/public/${bucket}/${objectPath
    .split("/")
    .map((part) => encodeURIComponent(part))
    .join("/")}`;
}

function titleFromSource(source) {
  const raw = (source.original_filename || source.filename || "Видео").trim();
  if (/\.[a-zA-Z0-9]{2,5}$/.test(raw)) {
    return raw.replace(/\.[^/.]+$/, "");
  }
  return raw;
}

function importedVideoId(sourceId) {
  return `video_prod_${sourceId.replace(/[^a-zA-Z0-9]+/g, "")}`;
}

async function downloadFile(url, destinationPath) {
  const response = await fetch(url, { redirect: "follow" });
  if (!response.ok || !response.body) {
    throw new Error(`Не удалось скачать ${url}: ${response.status}`);
  }

  await mkdir(dirname(destinationPath), { recursive: true });
  await pipeline(response.body, createWriteStream(destinationPath));
}

async function queryCompletedVideos({ supabaseUrl, serviceRoleKey }) {
  const query = new URL(`${supabaseUrl}/rest/v1/videos`);
  query.searchParams.set(
    "select",
    "id,user_id,filename,original_filename,mime_type,file_size,duration,status,thumbnail_path,created_at,updated_at"
  );
  query.searchParams.set("status", "eq.completed");
  query.searchParams.set("mime_type", "eq.video/mp4");
  query.searchParams.set("file_size", `lte.${MAX_FILE_SIZE_BYTES}`);
  query.searchParams.set("order", "created_at.desc");
  query.searchParams.set("limit", String(Math.max(IMPORT_COUNT * 3, 10)));

  const response = await fetch(query, {
    headers: {
      apikey: serviceRoleKey,
      Authorization: `Bearer ${serviceRoleKey}`,
      Accept: "application/json"
    }
  });

  if (!response.ok) {
    throw new Error(`Не удалось получить список продовых видео: ${response.status} ${await response.text()}`);
  }

  const items = await response.json();
  return items.filter((item) => item.filename && item.user_id).slice(0, IMPORT_COUNT);
}

async function main() {
  const runtimeDir = resolve(process.env.QREATA_BOX_DATA_DIR ?? DEFAULT_RUNTIME_DIR);
  const statePath = join(runtimeDir, "state.json");
  const videosDir = join(runtimeDir, "videos");
  const envPath = resolve(process.env.QREATA_SAAS_ENV_PATH ?? DEFAULT_QREATA_ENV_PATH);

  const env = parseEnvFile(await readFile(envPath, "utf8"));
  const supabaseUrl = env.NEXT_PUBLIC_SUPABASE_URL;
  const serviceRoleKey = env.SUPABASE_SERVICE_ROLE_KEY;

  if (!supabaseUrl || !serviceRoleKey) {
    throw new Error("Не найдены SUPABASE credentials в референсном .env");
  }

  const state = JSON.parse(await readFile(statePath, "utf8"));
  const sources = await queryCompletedVideos({ supabaseUrl, serviceRoleKey });

  if (!sources.length) {
    throw new Error("Не найдено completed-видео для импорта.");
  }

  const importedIds = [];

  for (const source of sources) {
    const objectPath = `${source.user_id}/${source.filename}`;
    const targetFilename = `imported-${source.id}.mp4`;
    const storageKey = `${TARGET_USER_ID}/${targetFilename}`;
    const absolutePath = join(videosDir, storageKey);
    const videoUrl = publicStorageUrl(supabaseUrl, "videos", objectPath);

    await downloadFile(videoUrl, absolutePath);

    const importedId = importedVideoId(source.id);
    importedIds.push(importedId);

    const thumbnailUrl = source.thumbnail_path
      ? publicStorageUrl(supabaseUrl, "thumbnails", source.thumbnail_path)
      : null;

    const nextVideo = {
      id: importedId,
      title: titleFromSource(source),
      originalFilename: source.original_filename || source.filename,
      storageKey,
      mimeType: source.mime_type || "video/mp4",
      fileSizeBytes: source.file_size,
      durationSeconds: source.duration ? Math.round(source.duration) : null,
      status: "ready",
      source: "extension",
      ownerUserId: TARGET_USER_ID,
      organizationId: TARGET_ORGANIZATION_ID,
      folderId: null,
      folderName: null,
      tags: [],
      thumbnailUrl,
      playbackUrl: `/api/videos/${importedId}/stream`,
      createdAt: source.created_at,
      updatedAt: source.updated_at || source.created_at
    };

    state.videos = state.videos.filter((video) => video.id !== importedId);
    state.videos.unshift(nextVideo);
    state.editStates[importedId] ??= null;
  }

  const brokenSeedIds = new Set(["video_demo_1", "video_demo_2"]);
  state.videos = state.videos.filter((video) => !brokenSeedIds.has(video.id));

  for (const removedId of brokenSeedIds) {
    delete state.editStates[removedId];
  }

  state.transcripts = state.transcripts.filter((transcript) => !brokenSeedIds.has(transcript.videoId));
  state.chapters = state.chapters.filter((chapter) => !brokenSeedIds.has(chapter.videoId));
  state.documents = state.documents.filter((document) => !brokenSeedIds.has(document.videoId));
  state.views = state.views.filter((view) => !brokenSeedIds.has(view.videoId));
  state.renderJobs = state.renderJobs.filter((job) => !brokenSeedIds.has(job.videoId));

  await writeFile(statePath, JSON.stringify(state, null, 2));

  console.log(
    JSON.stringify(
      {
        imported: importedIds.length,
        importedIds,
        runtimeDir,
        statePath
      },
      null,
      2
    )
  );
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});

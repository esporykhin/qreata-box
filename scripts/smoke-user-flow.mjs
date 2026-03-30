import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";

const apiBaseUrl = process.env.QREATA_BOX_SMOKE_API_URL ?? process.env.QREATA_BOX_API_URL ?? "http://127.0.0.1:4010";
const email = process.env.QREATA_BOX_SMOKE_EMAIL ?? "demo@qreata.box";
const password = process.env.QREATA_BOX_SMOKE_PASSWORD ?? "demo12345";
const uploadPath = process.env.QREATA_BOX_SMOKE_UPLOAD_PATH ?? "/tmp/qreata-box-smoke-video.mp4";

function ensureSmokeVideo(filePath) {
  if (process.env.QREATA_BOX_SMOKE_UPLOAD_PATH && fs.existsSync(filePath)) {
    return;
  }

  execFileSync(
    "ffmpeg",
    [
      "-y",
      "-f",
      "lavfi",
      "-i",
      "testsrc=size=640x360:rate=25",
      "-f",
      "lavfi",
      "-i",
      "sine=frequency=440:sample_rate=16000",
      "-t",
      "5",
      "-c:v",
      "libx264",
      "-pix_fmt",
      "yuv420p",
      "-c:a",
      "aac",
      "-shortest",
      filePath
    ],
    { stdio: "ignore" }
  );
}

async function api(pathname, init = {}, accessToken) {
  const response = await fetch(`${apiBaseUrl}${pathname}`, {
    ...init,
    headers: {
      ...(init.body && !(init.body instanceof Uint8Array) ? { "Content-Type": "application/json" } : {}),
      ...(accessToken ? { Authorization: `Bearer ${accessToken}` } : {}),
      ...(init.headers ?? {})
    }
  });

  const text = await response.text();
  let payload = null;

  try {
    payload = text ? JSON.parse(text) : null;
  } catch {
    payload = text;
  }

  if (!response.ok) {
    throw new Error(`${pathname} ${response.status}: ${typeof payload === "string" ? payload : JSON.stringify(payload)}`);
  }

  return payload;
}

async function main() {
  ensureSmokeVideo(uploadPath);
  const fileStats = fs.statSync(uploadPath);

  const login = await api("/api/auth/login", {
    method: "POST",
    body: JSON.stringify({ email, password })
  });
  const accessToken = login.session.accessToken;

  const upload = await api(
    "/api/extension/uploads/init",
    {
      method: "POST",
      body: JSON.stringify({
        title: "Проверка пользовательского потока",
        originalFilename: path.basename(uploadPath),
        mimeType: "video/mp4",
        fileSizeBytes: fileStats.size,
        durationSeconds: 5,
        source: "extension"
      })
    },
    accessToken
  );

  const buffer = fs.readFileSync(uploadPath);
  await api(
    `/api/extension/uploads/${upload.uploadId}/part?partNumber=1`,
    {
      method: "PUT",
      body: buffer,
      headers: { "Content-Type": "application/octet-stream" }
    },
    accessToken
  );

  const complete = await api(
    `/api/extension/uploads/${upload.uploadId}/complete`,
    {
      method: "POST",
      body: JSON.stringify({ expectedPartCount: 1 })
    },
    accessToken
  );
  const videoId = complete.video.id;

  const transcript = await api(`/api/videos/${videoId}/transcript`, { method: "POST" }, accessToken);
  const chapters = await api(`/api/videos/${videoId}/chapters`, { method: "POST" }, accessToken);
  const scenarios = await api("/api/ai/scenarios", { method: "GET" }, accessToken);
  const customDocument = await api(
    "/api/ai/documents",
    {
      method: "POST",
      body: JSON.stringify({
        videoId,
        title: "Проверочный документ",
        content: "Этот документ подтверждает, что пользовательский поток работает корректно."
      })
    },
    accessToken
  );

  const sseResponse = await fetch(`${apiBaseUrl}/api/ai/generate`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json"
    },
    body: JSON.stringify({
      videoId,
      scenarioId: scenarios.scenarios[0].id
    })
  });
  const sseText = await sseResponse.text();
  if (!sseResponse.ok || !sseText.includes('"type":"done"')) {
    throw new Error(`SSE generation failed: ${sseResponse.status} ${sseText}`);
  }

  const render = await api(
    "/api/videos/render",
    {
      method: "POST",
      body: JSON.stringify({
        videoId,
        segments: [],
        zoomRegions: [],
        background: { type: "solid", color: "#1a1a2e" },
        videoPadding: 0,
        videoBorderRadius: 16
      })
    },
    accessToken
  );

  let renderJob = null;
  for (let index = 0; index < 12; index += 1) {
    renderJob = await api(`/api/videos/render/${render.jobId}`, { method: "GET" }, accessToken);
    if (renderJob.job.status === "completed") {
      break;
    }
    await new Promise((resolve) => setTimeout(resolve, 500));
  }

  if (!renderJob || renderJob.job.status !== "completed") {
    throw new Error(`Render job did not complete: ${JSON.stringify(renderJob)}`);
  }

  const documents = await api(`/api/ai/documents?videoId=${videoId}`, { method: "GET" }, accessToken);
  const dashboard = await api("/api/dashboard/stats?period=30", { method: "GET" }, accessToken);

  console.log(
    JSON.stringify(
      {
        ok: true,
        apiBaseUrl,
        user: email,
        videoId,
        transcriptSegments: transcript.transcript.segments.length,
        chapters: chapters.chapters.length,
        scenarios: scenarios.scenarios.length,
        customDocumentId: customDocument.document.id,
        totalDocuments: documents.documents.length,
        renderStatus: renderJob.job.status,
        renderPlaybackUrl: renderJob.job.outputPlaybackUrl,
        dashboardTotalVideos: dashboard.totalVideos,
        dashboardTotalViews: dashboard.totalViews
      },
      null,
      2
    )
  );
}

main().catch((error) => {
  console.error(error.stack || String(error));
  process.exit(1);
});

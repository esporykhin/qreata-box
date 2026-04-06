import { mkdir, readFile, rename, rm, stat, writeFile } from "node:fs/promises";
import { createWriteStream } from "node:fs";
import { spawn } from "node:child_process";
import { dirname, join, resolve } from "node:path";
import { randomBytes, randomUUID, scryptSync, timingSafeEqual } from "node:crypto";
import type {
  AuthSession,
  AuthUser,
  CreateVideoCommentRequest,
  CreateCustomDocumentRequest,
  CreateFolderRequest,
  CreateScenarioRequest,
  CreateTagRequest,
  CreateVideoRequest,
  DashboardActivityItem,
  DashboardStats,
  DashboardTopVideo,
  DashboardViewsByDay,
  ExtensionUploadCompleteRequest,
  ExtensionUploadCompleteResponse,
  ExtensionUploadInitRequest,
  ExtensionUploadInitResponse,
  ExtensionUploadPartResponse,
  GenerateContentRequest,
  GenerateContentResponse,
  GenerateTranscriptResponse,
  GeneratedDocument,
  GenerationScenario,
  ForgotPasswordResponse,
  ResetPasswordRequest,
  ResetPasswordResponse,
  RenderJob,
  RenderVideoRequest,
  RenderVideoResponse,
  Transcript,
  TranscriptResponse,
  TranscriptSegment,
  PublicVideoResponse,
  RecordViewResponse,
  VideoComment,
  VideoViewer,
  ViewStatsResponse,
  RenderJobResponse,
  UpdateDocumentRequest,
  UpdateScenarioRequest,
  UpdateVideoRequest,
  VideoChapter,
  VideoEditState,
  VideoFolder,
  VideoListItem,
  VideoTag
} from "@qreata-box/contracts";
import { resolveBoxEnvironment, type BoxEnvironmentShape } from "@qreata-box/config";
import {
  DomainError,
  createBoxContextFromFoundation,
  createDefaultExtensionConfig,
  type BoxContext,
  type Clock,
  type ExtensionCodeRecord,
  type ExtensionCodeRepository,
  type IdGenerator,
  type LimitsPolicy,
  type PasswordHasher,
  type SessionRecord,
  type SessionRepository,
  type UserRecord,
  type UserRepository,
  type VideoRecord,
  type VideoRepository
} from "@qreata-box/domain";
import {
  buildChaptersFromTranscript,
  resolveGeneratedDocument,
  resolveTranscriptDraft
} from "./intelligence.js";

interface FolderRecord extends VideoFolder {
  userId: string;
}

interface TagRecord extends VideoTag {
  userId: string;
}

interface UploadRecord {
  id: string;
  userId: string;
  videoId: string;
  originalFilename: string;
  mimeType: string;
  expectedBytes: number;
  durationSeconds: number | null;
  uploadedBytes: number;
  partSizeBytes: number;
  createdAt: string;
  expiresAt: string;
  completedAt: string | null;
  partNumbers: number[];
}

interface ViewRecord {
  id: string;
  videoId: string;
  viewerKey: string;
  createdAt: string;
  userAgent: string | null;
}

interface TranscriptRecord extends Omit<Transcript, "segments"> {
  segments: TranscriptSegment[];
}

interface ScenarioRecord extends GenerationScenario {}

interface DocumentRecord extends GeneratedDocument {}

interface RenderJobRecord extends RenderJob {
  outputStorageKey: string | null;
}

interface CommentRecord {
  id: string;
  videoId: string;
  userId: string | null;
  content: string;
  timestamp: number;
  createdAt: string;
  updatedAt: string;
}

interface PasswordResetTokenRecord {
  id: string;
  userId: string;
  token: string;
  expiresAt: string;
  consumedAt: string | null;
  createdAt: string;
}

interface BoxState {
  version: number;
  users: UserRecord[];
  sessions: SessionRecord[];
  extensionCodes: ExtensionCodeRecord[];
  passwordResetTokens: PasswordResetTokenRecord[];
  videos: VideoRecord[];
  folders: FolderRecord[];
  tags: TagRecord[];
  uploads: UploadRecord[];
  editStates: Record<string, VideoEditState | null>;
  views: ViewRecord[];
  comments: CommentRecord[];
  transcripts: TranscriptRecord[];
  chapters: VideoChapter[];
  scenarios: ScenarioRecord[];
  documents: DocumentRecord[];
  renderJobs: RenderJobRecord[];
  llmSettings?: {
    provider: "openrouter" | "openai" | "custom";
    baseUrl: string;
    apiKey: string;
    chaptersModel: string;
    documentsModel: string;
  };
  brandingSettings?: {
    productName: string;
  };
  smtpSettings?: {
    enabled: boolean;
    host: string;
    port: number;
    secure: boolean;
    user: string;
    pass: string;
    from: string;
  };
}

const STATE_VERSION = 1;
const DEFAULT_ORGANIZATION_ID = "org_default";

function clone<T>(value: T): T {
  return structuredClone(value);
}

function normalizeName(name: string, max: number): string {
  return name.trim().replace(/\s+/g, " ").slice(0, max);
}

function defaultEditState(): VideoEditState {
  return {
    version: 2,
    segments: [],
    zoomRegions: [],
    background: { type: "solid", color: "#1a1a2e" },
    videoPadding: 0,
    videoBorderRadius: 16,
    updatedAt: new Date().toISOString()
  };
}

function chunkContent(content: string, size = 240): string[] {
  const normalized = content.trim();
  if (!normalized) {
    return [];
  }

  const chunks: string[] = [];
  for (let index = 0; index < normalized.length; index += size) {
    chunks.push(normalized.slice(index, index + size));
  }
  return chunks;
}

function replaceExtension(filename: string, nextExtension: string): string {
  const normalizedExtension = nextExtension.startsWith(".") ? nextExtension : `.${nextExtension}`;
  if (!filename.trim()) {
    return `video${normalizedExtension}`;
  }

  return filename.includes(".")
    ? filename.replace(/\.[^/.]+$/, normalizedExtension)
    : `${filename}${normalizedExtension}`;
}

function normalizePlaybackStorageKey(storageKey: string): string {
  return replaceExtension(storageKey, ".mp4");
}

function normalizePlaybackFilename(filename: string): string {
  return replaceExtension(filename, ".mp4");
}

async function normalizeUploadedVideoToMp4(input: {
  sourcePath: string;
  sourceMimeType: string;
  sourceStorageKey: string;
  sourceFilename: string;
  videosDir: string;
}): Promise<{
  absolutePath: string;
  storageKey: string;
  mimeType: string;
  originalFilename: string;
}> {
  const alreadyMp4 =
    input.sourceMimeType.trim().toLowerCase() === "video/mp4" &&
    input.sourceStorageKey.toLowerCase().endsWith(".mp4");

  if (alreadyMp4) {
    return {
      absolutePath: input.sourcePath,
      storageKey: input.sourceStorageKey,
      mimeType: "video/mp4",
      originalFilename: input.sourceFilename.toLowerCase().endsWith(".mp4")
        ? input.sourceFilename
        : normalizePlaybackFilename(input.sourceFilename)
    };
  }

  const normalizedStorageKey = normalizePlaybackStorageKey(input.sourceStorageKey);
  const normalizedPath = join(input.videosDir, normalizedStorageKey);
  const workspaceOutputPath = `${normalizedPath}.tmp.mp4`;

  await mkdir(dirname(normalizedPath), { recursive: true });
  await runCommand("ffmpeg", [
    "-y",
    "-i",
    input.sourcePath,
    "-c:v",
    "libx264",
    "-preset",
    "veryfast",
    "-crf",
    "23",
    "-c:a",
    "aac",
    "-movflags",
    "+faststart",
    workspaceOutputPath
  ]);

  await rename(workspaceOutputPath, normalizedPath);

  if (normalizedPath !== input.sourcePath) {
    await rm(input.sourcePath, { force: true });
  }

  return {
    absolutePath: normalizedPath,
    storageKey: normalizedStorageKey,
    mimeType: "video/mp4",
    originalFilename: normalizePlaybackFilename(input.sourceFilename)
  };
}

async function runCommand(command: string, args: string[]): Promise<void> {
  await new Promise<void>((resolvePromise, rejectPromise) => {
    const child = spawn(command, args, { stdio: ["ignore", "pipe", "pipe"] });
    let stderr = "";

    child.stderr.on("data", (chunk) => {
      stderr += chunk.toString();
    });

    child.on("error", (error) => {
      rejectPromise(error);
    });

    child.on("close", (code) => {
      if (code === 0) {
        resolvePromise();
        return;
      }

      rejectPromise(new Error(stderr.trim() || `${command} exited with code ${code}`));
    });
  });
}

function defaultSystemScenarios(): ScenarioRecord[] {
  const createdAt = "2026-03-19T09:00:00.000Z";
  const defaultModelId = "deepseek/deepseek-v3.2";
  return [
    {
      id: "scenario_system_summary",
      userId: null,
      name: "Итоги встречи",
      description: "Краткая сводка с контекстом, решениями и следующими шагами.",
      systemPrompt: "Подготовь понятное резюме встречи в Markdown: контекст, ключевые решения и следующие шаги.",
      modelId: defaultModelId,
      temperature: 0.2,
      maxTokens: 2000,
      isSystem: true,
      createdAt,
      updatedAt: createdAt
    },
    {
      id: "scenario_system_actions",
      userId: null,
      name: "Задачи и договорённости",
      description: "Выделяет ответственных, сроки и последующие действия.",
      systemPrompt: "Выдели из транскрипта задачи и договорённости. По возможности сгруппируй их по ответственным и сформулируй кратко.",
      modelId: defaultModelId,
      temperature: 0.1,
      maxTokens: 1500,
      isSystem: true,
      createdAt,
      updatedAt: createdAt
    },
    {
      id: "scenario_system_article",
      userId: null,
      name: "База знаний",
      description: "Преобразует видео в структурированную внутреннюю статью.",
      systemPrompt: "Преобразуй транскрипт в структурированную внутреннюю статью базы знаний с обзором, шагами, рисками и рекомендациями.",
      modelId: defaultModelId,
      temperature: 0.4,
      maxTokens: 2400,
      isSystem: true,
      createdAt,
      updatedAt: createdAt
    }
  ];
}

class SystemClock implements Clock {
  now(): Date {
    return new Date();
  }
}

class RandomIdGenerator implements IdGenerator {
  id(prefix: string): string {
    return `${prefix}_${randomUUID()}`;
  }

  token(prefix: string): string {
    return `${prefix}_${randomBytes(24).toString("hex")}`;
  }
}

class ScryptPasswordHasher implements PasswordHasher {
  hash(password: string): string {
    const salt = randomBytes(16).toString("hex");
    const hash = scryptSync(password, salt, 64).toString("hex");
    return `${salt}:${hash}`;
  }

  verify(password: string, hash: string): boolean {
    const [salt, expected] = hash.split(":");
    if (!salt || !expected) {
      return false;
    }

    const actual = scryptSync(password, salt, 64);
    const expectedBuffer = Buffer.from(expected, "hex");
    return actual.length === expectedBuffer.length && timingSafeEqual(actual, expectedBuffer);
  }
}

class UnlimitedSelfHostedLimits implements LimitsPolicy {
  forUser(user: AuthUser, videos: VideoListItem[]) {
    const storageUsedBytes = videos.reduce((sum, video) => sum + video.fileSizeBytes, 0);
    return {
      allowed: true,
      plan: { id: "self-hosted", name: "Self-hosted" },
      limits: {
        maxVideos: null,
        maxDurationSeconds: null,
        maxStorageBytes: null,
        maxQuality: "4k" as const
      },
      usage: {
        videosCount: videos.length,
        storageUsedBytes,
        videosRemaining: null,
        storageRemainingBytes: null
      },
      actor: {
        id: user.id,
        email: user.email,
        displayName: user.displayName
      }
    };
  }
}

class JsonStateStore {
  private initialized = false;
  private cache: BoxState | null = null;
  private writeQueue: Promise<unknown> = Promise.resolve();
  readonly dataDir: string;
  readonly stateFile: string;
  readonly videosDir: string;
  readonly uploadsDir: string;
  readonly rendersDir: string;

  constructor(private readonly environment: BoxEnvironmentShape, private readonly passwords: PasswordHasher) {
    this.dataDir = resolve(environment.dataDir);
    this.stateFile = join(this.dataDir, "state.json");
    this.videosDir = join(this.dataDir, "videos");
    this.uploadsDir = join(this.dataDir, "uploads");
    this.rendersDir = join(this.dataDir, "renders");
  }

  private createSeedState(): BoxState {
    return {
      version: STATE_VERSION,
      users: [],
      sessions: [],
      extensionCodes: [],
      passwordResetTokens: [],
      videos: [],
      folders: [],
      tags: [],
      uploads: [],
      editStates: {},
      views: [],
      comments: [],
      transcripts: [],
      chapters: [],
      scenarios: defaultSystemScenarios(),
      documents: [],
      renderJobs: [],
      llmSettings: undefined,
      brandingSettings: undefined,
      smtpSettings: undefined,
    };
  }

  async ensureInitialized(): Promise<void> {
    if (this.initialized) {
      return;
    }

    await mkdir(this.dataDir, { recursive: true });
    await mkdir(this.videosDir, { recursive: true });
    await mkdir(this.uploadsDir, { recursive: true });
    await mkdir(this.rendersDir, { recursive: true });

    try {
      const existing = await readFile(this.stateFile, "utf8");
      const parsed = JSON.parse(existing) as Partial<BoxState>;
      this.cache = {
        version: parsed.version ?? STATE_VERSION,
        users: (parsed.users ?? []).map((user) => ({
          ...user,
          organizationId: DEFAULT_ORGANIZATION_ID
        })),
        sessions: parsed.sessions ?? [],
        extensionCodes: parsed.extensionCodes ?? [],
        passwordResetTokens: parsed.passwordResetTokens ?? [],
        videos: (parsed.videos ?? []).map((video) => ({
          ...video,
          access: video.access === "public" ? "public" : "authenticated",
          organizationId: video.organizationId || DEFAULT_ORGANIZATION_ID
        })),
        folders: parsed.folders ?? [],
        tags: parsed.tags ?? [],
        uploads: parsed.uploads ?? [],
        editStates: parsed.editStates ?? {},
        views: parsed.views ?? [],
        comments: parsed.comments ?? [],
        transcripts: parsed.transcripts ?? [],
        chapters: parsed.chapters ?? [],
        scenarios: parsed.scenarios?.length ? parsed.scenarios : defaultSystemScenarios(),
        documents: parsed.documents ?? [],
        renderJobs: parsed.renderJobs ?? [],
        llmSettings: parsed.llmSettings ?? undefined,
        brandingSettings: parsed.brandingSettings ?? undefined,
        smtpSettings: parsed.smtpSettings ?? undefined,
      };
      this.cache.scenarios = mergeSystemScenarios(this.cache.scenarios);

      // Migration: assign admin role to first user if no one has a role
      if (this.cache.users.length > 0 && !this.cache.users.some((u) => u.role)) {
        this.cache.users[0].role = "admin";
        await this.persist();
      }
    } catch {
      this.cache = this.createSeedState();
      await this.persist();
    }

    this.initialized = true;
  }

  private async persist(): Promise<void> {
    if (!this.cache) {
      return;
    }

    await mkdir(dirname(this.stateFile), { recursive: true });
    await writeFile(this.stateFile, `${JSON.stringify(this.cache, null, 2)}\n`, "utf8");
  }

  async read(): Promise<BoxState> {
    await this.ensureInitialized();
    return clone(this.cache!);
  }

  async update<T>(mutator: (draft: BoxState) => Promise<T> | T): Promise<T> {
    await this.ensureInitialized();

    const task = this.writeQueue.then(async () => {
      const draft = clone(this.cache!);
      const result = await mutator(draft);
      this.cache = draft;
      await this.persist();
      return result;
    });

    this.writeQueue = task.then(() => undefined, () => undefined);
    return task;
  }

  absoluteVideoPath(storageKey: string): string {
    return join(this.videosDir, storageKey);
  }

  uploadPartPath(uploadId: string, partNumber: number): string {
    return join(this.uploadsDir, uploadId, `part-${String(partNumber).padStart(5, "0")}.bin`);
  }

  absoluteRenderPath(storageKey: string): string {
    return join(this.rendersDir, storageKey);
  }

  async removeVideoFile(storageKey: string): Promise<void> {
    await rm(this.absoluteVideoPath(storageKey), { force: true });
  }

  async removeUploadWorkspace(uploadId: string): Promise<void> {
    await rm(join(this.uploadsDir, uploadId), { recursive: true, force: true });
  }

  async removeRenderFile(storageKey: string): Promise<void> {
    await rm(this.absoluteRenderPath(storageKey), { force: true });
  }
}

function mergeSystemScenarios(existing: ScenarioRecord[]): ScenarioRecord[] {
  const defaults = defaultSystemScenarios();
  const byId = new Map(existing.map((scenario) => [scenario.id, scenario]));

  for (const defaultScenario of defaults) {
    const current = byId.get(defaultScenario.id);
    if (!current) {
      byId.set(defaultScenario.id, defaultScenario);
      continue;
    }

    if (current.isSystem) {
      current.modelId = defaultScenario.modelId;
      current.systemPrompt = defaultScenario.systemPrompt;
      current.description = defaultScenario.description;
      current.name = defaultScenario.name;
      current.maxTokens = defaultScenario.maxTokens;
      current.temperature = defaultScenario.temperature;
    }
  }

  return Array.from(byId.values()).sort((left, right) => left.createdAt.localeCompare(right.createdAt));
}

class PersistentUserRepository implements UserRepository {
  constructor(private readonly store: JsonStateStore) {}

  async create(input: UserRecord): Promise<UserRecord> {
    return this.store.update((draft) => {
      draft.users.push(input);
      return input;
    });
  }

  async findById(id: string): Promise<UserRecord | null> {
    const state = await this.store.read();
    return state.users.find((user) => user.id === id) ?? null;
  }

  async findByEmail(email: string): Promise<UserRecord | null> {
    const state = await this.store.read();
    return state.users.find((user) => user.email.toLowerCase() === email.trim().toLowerCase()) ?? null;
  }
}

class PersistentSessionRepository implements SessionRepository {
  constructor(private readonly store: JsonStateStore) {}

  async create(input: SessionRecord): Promise<SessionRecord> {
    return this.store.update((draft) => {
      draft.sessions = draft.sessions.filter((session) => session.accessToken !== input.accessToken);
      draft.sessions.push(input);
      return input;
    });
  }

  async findByAccessToken(accessToken: string): Promise<SessionRecord | null> {
    const state = await this.store.read();
    return state.sessions.find((session) => session.accessToken === accessToken) ?? null;
  }

  async findByRefreshToken(refreshToken: string): Promise<SessionRecord | null> {
    const state = await this.store.read();
    return state.sessions.find((session) => session.refreshToken === refreshToken) ?? null;
  }

  async revoke(accessToken: string): Promise<void> {
    await this.store.update((draft) => {
      draft.sessions = draft.sessions.map((session) =>
        session.accessToken === accessToken
          ? { ...session, revokedAt: new Date().toISOString() }
          : session
      );
    });
  }
}

class PersistentExtensionCodeRepository implements ExtensionCodeRepository {
  constructor(private readonly store: JsonStateStore) {}

  async save(input: ExtensionCodeRecord): Promise<ExtensionCodeRecord> {
    return this.store.update((draft) => {
      draft.extensionCodes = draft.extensionCodes.filter((record) => record.code !== input.code);
      draft.extensionCodes.push(input);
      return input;
    });
  }

  async consume(code: string): Promise<ExtensionCodeRecord | null> {
    return this.store.update((draft) => {
      const record = draft.extensionCodes.find((item) => item.code === code && item.consumedAt === null);
      if (!record) {
        return null;
      }

      record.consumedAt = new Date().toISOString();
      return clone(record);
    });
  }
}

class PersistentVideoRepository implements VideoRepository {
  constructor(private readonly store: JsonStateStore) {}

  async listByOwner(ownerUserId: string): Promise<VideoRecord[]> {
    const state = await this.store.read();
    return state.videos
      .filter((video) => video.ownerUserId === ownerUserId)
      .sort((left, right) => right.createdAt.localeCompare(left.createdAt));
  }

  async findById(id: string): Promise<VideoRecord | null> {
    const state = await this.store.read();
    return state.videos.find((video) => video.id === id) ?? null;
  }

  async create(input: VideoRecord): Promise<VideoRecord> {
    return this.store.update((draft) => {
      draft.videos.push(input);
      return input;
    });
  }

  async update(id: string, patch: UpdateVideoRequest & Partial<VideoRecord>): Promise<VideoRecord | null> {
    return this.store.update((draft) => {
      const video = draft.videos.find((item) => item.id === id);
      if (!video) {
        return null;
      }

      const next = { ...video, ...patch, tags: patch.tags ?? video.tags };
      Object.assign(video, next);
      return clone(video);
    });
  }

  async delete(id: string): Promise<boolean> {
    return this.store.update((draft) => {
      const sizeBefore = draft.videos.length;
      draft.videos = draft.videos.filter((video) => video.id !== id);
      delete draft.editStates[id];
      draft.uploads = draft.uploads.filter((upload) => upload.videoId !== id);
      draft.views = draft.views.filter((view) => view.videoId !== id);
      draft.comments = draft.comments.filter((comment) => comment.videoId !== id);
      draft.transcripts = draft.transcripts.filter((transcript) => transcript.videoId !== id);
      draft.chapters = draft.chapters.filter((chapter) => chapter.videoId !== id);
      draft.documents = draft.documents.filter((document) => document.videoId !== id);
      draft.renderJobs = draft.renderJobs.filter((job) => job.videoId !== id);
      return draft.videos.length !== sizeBefore;
    });
  }
}

export interface ApiRuntime {
  environment: BoxEnvironmentShape;
  context: BoxContext;
  getSessionFromAccessToken(accessToken: string | null): Promise<AuthSession | null>;
  runBackgroundCycle(input?: { maxRenderJobs?: number; maxTranscriptJobs?: number; maxChapterJobs?: number }): Promise<{
    processedRenderJobs: number;
    processedTranscriptJobs: number;
    processedChapterJobs: number;
  }>;
  listFolders(accessToken: string): Promise<VideoFolder[]>;
  createFolder(accessToken: string, input: CreateFolderRequest): Promise<VideoFolder>;
  listTags(accessToken: string): Promise<VideoTag[]>;
  createTag(accessToken: string, input: CreateTagRequest): Promise<VideoTag>;
  getEditState(accessToken: string, videoId: string): Promise<VideoEditState | null>;
  saveEditState(accessToken: string, videoId: string, input: Partial<VideoEditState>): Promise<VideoEditState>;
  clearEditState(accessToken: string, videoId: string): Promise<void>;
  initExtensionUpload(accessToken: string, input: ExtensionUploadInitRequest): Promise<ExtensionUploadInitResponse>;
  putExtensionUploadPart(accessToken: string, uploadId: string, partNumber: number, buffer: Buffer): Promise<ExtensionUploadPartResponse>;
  completeExtensionUpload(accessToken: string, uploadId: string, input: ExtensionUploadCompleteRequest): Promise<ExtensionUploadCompleteResponse>;
  removeVideo(accessToken: string, videoId: string): Promise<void>;
  resolveVideoFile(videoId: string, accessToken: string): Promise<{ video: VideoListItem; absolutePath: string; size: number }>;
  getTranscript(accessToken: string, videoId: string): Promise<TranscriptResponse>;
  generateTranscript(accessToken: string, videoId: string): Promise<GenerateTranscriptResponse>;
  listChapters(accessToken: string, videoId: string): Promise<VideoChapter[]>;
  generateChapters(accessToken: string, videoId: string): Promise<{ success: true; chapters: VideoChapter[] }>;
  listScenarios(accessToken: string | null): Promise<GenerationScenario[]>;
  createScenario(accessToken: string, input: CreateScenarioRequest): Promise<GenerationScenario>;
  updateScenario(accessToken: string, scenarioId: string, input: UpdateScenarioRequest): Promise<GenerationScenario>;
  deleteScenario(accessToken: string, scenarioId: string): Promise<void>;
  listDocuments(accessToken: string, videoId?: string): Promise<GeneratedDocument[]>;
  createCustomDocument(accessToken: string, input: CreateCustomDocumentRequest): Promise<GeneratedDocument>;
  updateDocument(accessToken: string, documentId: string, input: UpdateDocumentRequest): Promise<GeneratedDocument>;
  deleteDocument(accessToken: string, documentId: string): Promise<void>;
  generateDocument(accessToken: string, input: GenerateContentRequest): Promise<GenerateContentResponse>;
  streamGenerateDocument(accessToken: string, input: GenerateContentRequest): Promise<{ document: GeneratedDocument; chunks: string[]; scenarioName: string; model: string }>;
  createRenderJob(accessToken: string, input: RenderVideoRequest): Promise<RenderVideoResponse>;
  getRenderJob(accessToken: string, jobId: string): Promise<RenderJobResponse>;
  resolveRenderOutput(jobId: string, accessToken: string): Promise<{ job: RenderJob; absolutePath: string; size: number; mimeType: string }>;
  getPublicVideo(videoId: string, accessToken?: string | null): Promise<PublicVideoResponse>;
  getPublicTranscript(videoId: string, accessToken?: string | null): Promise<TranscriptResponse>;
  listPublicChapters(videoId: string, accessToken?: string | null): Promise<VideoChapter[]>;
  listPublicDocuments(videoId: string, accessToken?: string | null): Promise<GeneratedDocument[]>;
  resolvePublicVideoFile(videoId: string, accessToken?: string | null): Promise<{ video: VideoListItem; absolutePath: string; size: number }>;
  recordView(accessToken: string | null, input: { videoId: string; viewerId?: string; anonymousId?: string; userAgent?: string }): Promise<RecordViewResponse>;
  getViewStats(accessToken: string, videoId: string): Promise<ViewStatsResponse>;
  listViewers(accessToken: string, videoId: string): Promise<VideoViewer[]>;
  listComments(videoId: string, accessToken: string | null): Promise<VideoComment[]>;
  createComment(accessToken: string | null, videoId: string, input: CreateVideoCommentRequest): Promise<VideoComment>;
  requestPasswordReset(input: { email: string }): Promise<ForgotPasswordResponse>;
  resetPassword(input: ResetPasswordRequest): Promise<ResetPasswordResponse>;
  getDashboardStats(accessToken: string, period: number): Promise<DashboardStats>;
  getLlmSettings(accessToken: string): Promise<{ provider: "openrouter" | "openai" | "custom"; baseUrl: string; apiKey: string; chaptersModel: string; documentsModel: string }>;
  updateLlmSettings(accessToken: string, input: { provider: string; baseUrl: string; apiKey?: string; chaptersModel: string; documentsModel: string }): Promise<{ provider: string; baseUrl: string; apiKey: string; chaptersModel: string; documentsModel: string }>;
  fetchLlmModels(accessToken: string): Promise<{ models: Array<{ id: string; name: string }>; error?: string }>;
  getUserRole(userId: string): Promise<"admin" | "user">;
  getPublicBranding(): Promise<{ productName: string; hasLogo: boolean }>;
  getBrandingSettings(accessToken: string): Promise<{ productName: string; hasLogo: boolean }>;
  updateBrandingSettings(accessToken: string, input: { productName?: string }): Promise<{ productName: string }>;
  uploadBrandingLogo(accessToken: string, logoBuffer: Buffer): Promise<{ success: boolean }>;
  getSmtpSettings(accessToken: string): Promise<{ enabled: boolean; host: string; port: number; secure: boolean; user: string; pass: string; from: string }>;
  updateSmtpSettings(accessToken: string, input: { enabled?: boolean; host?: string; port?: number; secure?: boolean; user?: string; pass?: string; from?: string }): Promise<{ enabled: boolean; host: string; port: number; secure: boolean; user: string; pass: string; from: string }>;
  testSmtp(accessToken: string): Promise<{ success: boolean; error?: string }>;
  listEmployees(accessToken: string): Promise<Array<{ id: string; email: string; displayName: string; role: "admin" | "user"; status: "active" | "invited"; createdAt: string }>>;
  inviteEmployee(accessToken: string, input: { email: string; displayName?: string }): Promise<{ id: string; email: string; inviteToken: string }>;
  removeEmployee(accessToken: string, userId: string): Promise<{ success: boolean }>;
  acceptInvite(input: { token: string; password: string; displayName?: string }): Promise<{ session: AuthSession }>;
}

function parseVideoTitle(input: ExtensionUploadInitRequest): string {
  if (input.title?.trim()) {
    return input.title.trim();
  }

  const fromFilename = input.originalFilename.replace(/\.[^/.]+$/, "").trim();
  return fromFilename || "Qreata recording";
}

function buildPersistentFoundation(store: JsonStateStore, passwords: PasswordHasher) {
  return {
    users: new PersistentUserRepository(store),
    sessions: new PersistentSessionRepository(store),
    extensionCodes: new PersistentExtensionCodeRepository(store),
    videos: new PersistentVideoRepository(store),
    clock: new SystemClock(),
    ids: new RandomIdGenerator(),
    passwords,
    limits: new UnlimitedSelfHostedLimits()
  };
}

async function ensureFolderBelongsToUser(store: JsonStateStore, folderId: string, userId: string): Promise<FolderRecord> {
  const state = await store.read();
  const folder = state.folders.find((item) => item.id === folderId && item.userId === userId);
  if (!folder) {
    throw new DomainError("Folder not found.", "FOLDER_NOT_FOUND", 404);
  }
  return folder;
}

async function ensureScenarioBelongsToUser(store: JsonStateStore, scenarioId: string, userId: string): Promise<ScenarioRecord> {
  const state = await store.read();
  const scenario = state.scenarios.find((item) => item.id === scenarioId);
  if (!scenario) {
    throw new DomainError("Scenario not found.", "SCENARIO_NOT_FOUND", 404);
  }

  if (!scenario.isSystem && scenario.userId !== userId) {
    throw new DomainError("Scenario not found.", "SCENARIO_NOT_FOUND", 404);
  }

  return scenario;
}

async function ensureDocumentBelongsToUser(store: JsonStateStore, documentId: string, userId: string): Promise<DocumentRecord> {
  const state = await store.read();
  const document = state.documents.find((item) => item.id === documentId);
  if (!document) {
    throw new DomainError("Document not found.", "DOCUMENT_NOT_FOUND", 404);
  }

  const video = state.videos.find((item) => item.id === document.videoId && item.ownerUserId === userId);
  if (!video) {
    throw new DomainError("Document not found.", "DOCUMENT_NOT_FOUND", 404);
  }

  return document;
}

function formatDocumentTitle(scenario: GenerationScenario, video: VideoListItem): string {
  return `${scenario.name} · ${video.title}`.slice(0, 120);
}

async function existsFile(path: string): Promise<boolean> {
  try {
    await stat(path);
    return true;
  } catch {
    return false;
  }
}

function resolveLlmConfig(
  stateSettings: BoxState["llmSettings"],
  env: BoxEnvironmentShape
): { baseUrl: string; apiKey: string; chaptersModel: string; documentsModel: string } {
  return {
    baseUrl: stateSettings?.baseUrl || env.llmBaseUrl,
    apiKey: stateSettings?.apiKey || env.llmApiKey,
    chaptersModel: stateSettings?.chaptersModel || "google/gemini-2.0-flash-001",
    documentsModel: stateSettings?.documentsModel || "deepseek/deepseek-v3.2",
  };
}

function maskApiKey(key: string): string {
  if (!key || key.length <= 8) return key ? "****" : "";
  return `${key.slice(0, 6)}...****${key.slice(-4)}`;
}

const VALID_LLM_PROVIDERS = new Set(["openrouter", "openai", "custom"]);

function resolveSmtpConfig(state: BoxState): {
  enabled: boolean; host: string; port: number; secure: boolean; user: string; pass: string; from: string;
} {
  const s = state.smtpSettings;
  return {
    enabled: s?.enabled ?? false,
    host: s?.host ?? "",
    port: s?.port ?? 587,
    secure: s?.secure ?? false,
    user: s?.user ?? "",
    pass: s?.pass ?? "",
    from: s?.from ?? "noreply@qreata.box",
  };
}

export function createApiRuntime(environment: BoxEnvironmentShape = resolveBoxEnvironment()): ApiRuntime {
  const passwords = new ScryptPasswordHasher();
  const store = new JsonStateStore(environment, passwords);
  const extensionConfig = createDefaultExtensionConfig({
    apiBaseUrl: environment.apiUrl,
    webBaseUrl: environment.appUrl,
    maxPartSizeBytes: environment.extensionMaxUploadPartSizeBytes,
    minimumExtensionVersion: environment.minimumExtensionVersion
  });

  const foundation = buildPersistentFoundation(store, passwords);
  const context = createBoxContextFromFoundation(foundation, { extensionConfig });

  // Wrap register to assign role: first user = admin, rest = user
  const originalRegister = context.register.bind(context);
  context.register = async function(input) {
    const session = await originalRegister(input);
    // After registration, check if this is the first user and assign admin role
    await store.update((draft) => {
      const user = draft.users.find((u) => u.id === session.user.id);
      if (user) {
        // If this is the only user, make them admin
        user.role = draft.users.length === 1 ? "admin" : "user";
      }
    });
    return session;
  };

  async function requireAdmin(accessToken: string): Promise<UserRecord> {
    const session = await context.resolveSession(accessToken);
    if (!session) throw new DomainError("Authentication required.", "UNAUTHORIZED", 401);
    const state = await store.read();
    const user = state.users.find((u) => u.id === session.user.id);
    if (!user) throw new DomainError("User not found.", "NOT_FOUND", 404);
    if (user.role !== "admin") throw new DomainError("Admin access required.", "FORBIDDEN", 403);
    return user;
  }

  async function findTranscriptRecord(videoId: string): Promise<TranscriptRecord | null> {
    const state = await store.read();
    return state.transcripts.find((transcript) => transcript.videoId === videoId) ?? null;
  }

  async function findAccessibleScenario(accessToken: string, scenarioId: string): Promise<ScenarioRecord> {
    const user = await context.ensureUser(accessToken);
    return ensureScenarioBelongsToUser(store, scenarioId, user.id);
  }

  async function ensureCompletedTranscript(accessToken: string, videoId: string): Promise<TranscriptRecord> {
    await context.getVideo(accessToken, videoId);
    const transcript = await findTranscriptRecord(videoId);
    if (!transcript) {
      throw new DomainError("Transcript not found. Generate it first.", "TRANSCRIPT_NOT_FOUND", 404);
    }

    if (transcript.status !== "completed") {
      throw new DomainError("Transcript is not ready yet.", "TRANSCRIPT_NOT_READY", 409);
    }

    return transcript;
  }

  async function processRenderJob(jobId: string): Promise<void> {
    const workspaceDir = join(store.rendersDir, ".work", jobId);
    try {
      const state = await store.read();
      const job = state.renderJobs.find((item) => item.id === jobId);
      if (!job) {
        return;
      }

      const video = state.videos.find((item) => item.id === job.videoId);
      if (!video) {
        throw new DomainError("Video not found for render job.", "VIDEO_NOT_FOUND", 404);
      }

      const sourcePath = store.absoluteVideoPath(video.storageKey);
      await stat(sourcePath);

      await mkdir(workspaceDir, { recursive: true });

      await store.update((draft) => {
        const target = draft.renderJobs.find((item) => item.id === jobId);
        if (target) {
          target.status = "processing";
          target.progress = 15;
          target.updatedAt = context.clock.now().toISOString();
        }
      });

      const requestedSegments =
        job.config.segments?.length
          ? [...job.config.segments].sort((left, right) => left.start - right.start)
          : [{ id: "full", start: 0, end: video.durationSeconds ?? 0 }];
      const effectiveSegments = requestedSegments.filter((segment) => segment.end > segment.start);
      const editedDuration = effectiveSegments.reduce((sum, segment) => sum + (segment.end - segment.start), 0);
      const needsTrim =
        effectiveSegments.length > 1 ||
        (effectiveSegments.length === 1 &&
          (effectiveSegments[0].start > 0.01 || Math.abs(effectiveSegments[0].end - (video.durationSeconds ?? effectiveSegments[0].end)) > 0.01));

      const outputStorageKey = `${video.ownerUserId}/${job.id}-${video.originalFilename.replace(/\.[^/.]+$/, "").replace(/[^a-zA-Z0-9._-]+/g, "-")}.mp4`;
      const absoluteRenderPath = store.absoluteRenderPath(outputStorageKey);
      await mkdir(dirname(absoluteRenderPath), { recursive: true });

      await store.update((draft) => {
        const target = draft.renderJobs.find((item) => item.id === jobId);
        if (target) {
          target.outputStorageKey = outputStorageKey;
          target.progress = 65;
          target.updatedAt = context.clock.now().toISOString();
        }
      });

      if (!needsTrim) {
        const buffer = await readFile(sourcePath);
        await writeFile(absoluteRenderPath, buffer);
      } else if (effectiveSegments.length === 1) {
        const segment = effectiveSegments[0];
        await runCommand("ffmpeg", [
          "-y",
          "-ss",
          String(segment.start),
          "-to",
          String(segment.end),
          "-i",
          sourcePath,
          "-c:v",
          "libx264",
          "-preset",
          "veryfast",
          "-crf",
          "23",
          "-c:a",
          "aac",
          "-movflags",
          "+faststart",
          absoluteRenderPath
        ]);
      } else {
        const segmentPaths: string[] = [];

        for (let index = 0; index < effectiveSegments.length; index += 1) {
          const segment = effectiveSegments[index];
          const segmentPath = join(workspaceDir, `segment-${String(index).padStart(3, "0")}.mp4`);
          segmentPaths.push(segmentPath);
          await runCommand("ffmpeg", [
            "-y",
            "-ss",
            String(segment.start),
            "-to",
            String(segment.end),
            "-i",
            sourcePath,
            "-c:v",
            "libx264",
            "-preset",
            "veryfast",
            "-crf",
            "23",
            "-c:a",
            "aac",
            "-movflags",
            "+faststart",
            segmentPath
          ]);

          await store.update((draft) => {
            const target = draft.renderJobs.find((item) => item.id === jobId);
            if (target) {
              const progressBase = 35;
              const progressRange = 45;
              target.progress = progressBase + Math.round(((index + 1) / effectiveSegments.length) * progressRange);
              target.updatedAt = context.clock.now().toISOString();
            }
          });
        }

        const concatFilePath = join(workspaceDir, "concat.txt");
        const concatFileContent = segmentPaths
          .map((segmentPath) => `file '${segmentPath.replace(/'/g, "'\\''")}'`)
          .join("\n");
        await writeFile(concatFilePath, `${concatFileContent}\n`, "utf8");

        await runCommand("ffmpeg", [
          "-y",
          "-f",
          "concat",
          "-safe",
          "0",
          "-i",
          concatFilePath,
          "-c",
          "copy",
          absoluteRenderPath
        ]);
      }

      const renderedBuffer = await readFile(absoluteRenderPath);
      await writeFile(sourcePath, renderedBuffer);
      const updatedSourceStats = await stat(sourcePath);
      const renderCompletedAt = context.clock.now().toISOString();
      const nextDuration = Math.round((needsTrim ? editedDuration : video.durationSeconds ?? editedDuration) * 100) / 100;

      await store.update((draft) => {
        const targetVideo = draft.videos.find((item) => item.id === video.id);
        const target = draft.renderJobs.find((item) => item.id === jobId);
        const existingTranscript = draft.transcripts.find((item) => item.videoId === video.id);

        if (targetVideo) {
          targetVideo.fileSizeBytes = updatedSourceStats.size;
          targetVideo.durationSeconds = Number.isFinite(nextDuration) && nextDuration > 0 ? nextDuration : targetVideo.durationSeconds;
          targetVideo.status = "ready";
          targetVideo.updatedAt = renderCompletedAt;
        }

        draft.editStates[video.id] = null;
        draft.chapters = draft.chapters.filter((chapter) => chapter.videoId !== video.id);

        if (existingTranscript) {
          existingTranscript.status = "pending";
          existingTranscript.errorMessage = null;
          existingTranscript.updatedAt = renderCompletedAt;
          existingTranscript.segments = [];
        } else {
          draft.transcripts.push({
            id: context.ids.id("transcript"),
            videoId: video.id,
            language: "ru",
            status: "pending",
            errorMessage: null,
            createdAt: renderCompletedAt,
            updatedAt: renderCompletedAt,
            segments: []
          });
        }

        if (target) {
          target.status = "completed";
          target.progress = 100;
          target.completedAt = renderCompletedAt;
          target.updatedAt = renderCompletedAt;
          target.outputPlaybackUrl = `/api/videos/${video.id}/stream`;
        }
      });

      await rm(workspaceDir, { recursive: true, force: true }).catch(() => undefined);
    } catch (error) {
      await rm(workspaceDir, { recursive: true, force: true }).catch(() => undefined);
      await store.update((draft) => {
        const target = draft.renderJobs.find((item) => item.id === jobId);
        if (target) {
          target.status = "failed";
          target.error = error instanceof Error ? error.message : "Render failed";
          target.updatedAt = context.clock.now().toISOString();
        }
      });
    }
  }

  async function resolveViewerSession(accessToken: string | null): Promise<AuthSession | null> {
    if (!accessToken) {
      return null;
    }
    return context.resolveSession(accessToken);
  }

  async function ensureVideoVisibleForViewer(videoId: string, accessToken: string | null): Promise<{ video: VideoListItem; session: AuthSession | null }> {
    const video = await context.videos.findById(videoId);
    if (!video) {
      throw new DomainError("Public video not found.", "PUBLIC_VIDEO_NOT_FOUND", 404);
    }

    const session = await resolveViewerSession(accessToken);
    const sameOrganization = session?.user.organizationId === video.organizationId;

    // Owner can always see their video (even while uploading/processing)
    if (session && video.ownerUserId === session.user.id) {
      return { video, session };
    }

    // Non-owners can only see ready videos
    if (video.status !== "ready") {
      throw new DomainError("Video is still processing.", "VIDEO_PROCESSING", 202);
    }

    if (video.access === "public") {
      return { video, session };
    }

    if (!session || !sameOrganization) {
      throw new DomainError("Authentication required.", "UNAUTHORIZED", 401);
    }

    return { video, session };
  }

  async function generateTranscriptForVideo(videoId: string, input: { markProcessing: boolean }): Promise<TranscriptRecord> {
    const video = await context.videos.findById(videoId);
    if (!video) {
      throw new DomainError("Video not found.", "VIDEO_NOT_FOUND", 404);
    }

    const sourcePath = store.absoluteVideoPath(video.storageKey);
    try {
      await stat(sourcePath);
    } catch {
      throw new DomainError("Video file not found on disk.", "VIDEO_FILE_NOT_FOUND", 404);
    }

    if (input.markProcessing) {
      const processingTimestamp = context.clock.now().toISOString();
      await store.update((state) => {
        const existing = state.transcripts.find((item) => item.videoId === videoId);
        if (existing) {
          existing.status = "processing";
          existing.errorMessage = null;
          existing.updatedAt = processingTimestamp;
          existing.segments = [];
          return;
        }

        state.transcripts.push({
          id: context.ids.id("transcript"),
          videoId,
          language: "ru",
          status: "processing",
          errorMessage: null,
          createdAt: processingTimestamp,
          updatedAt: processingTimestamp,
          segments: []
        });
      });
    }

    let draft: Awaited<ReturnType<typeof resolveTranscriptDraft>>;
    try {
      draft = await resolveTranscriptDraft(environment, {
        absoluteVideoPath: sourcePath,
        video: {
          id: video.id,
          title: video.title,
          originalFilename: video.originalFilename,
          durationSeconds: video.durationSeconds,
          tags: video.tags
        }
      });
    } catch (error) {
      const message =
        error instanceof Error
          ? error.message
          : "STT service is unavailable. Start local STT and retry transcript generation.";
      const failedAt = context.clock.now().toISOString();

      await store.update((state) => {
        const existing = state.transcripts.find((item) => item.videoId === videoId);
        if (existing) {
          existing.status = "error";
          existing.errorMessage = message;
          existing.updatedAt = failedAt;
          existing.segments = [];
          return;
        }

        state.transcripts.push({
          id: context.ids.id("transcript"),
          videoId,
          language: "ru",
          status: "error",
          errorMessage: message,
          createdAt: failedAt,
          updatedAt: failedAt,
          segments: []
        });
      });

      throw new DomainError(message, "TRANSCRIPT_GENERATION_FAILED", 502);
    }

    const now = context.clock.now().toISOString();

    return store.update((state) => {
      const existing = state.transcripts.find((item) => item.videoId === videoId);
      const transcriptId = existing?.id ?? context.ids.id("transcript");
      const segments: TranscriptSegment[] = draft.segments.map((segment, index) => ({
        id: context.ids.id("tseg"),
        transcriptId,
        index,
        startTime: segment.startTime,
        endTime: segment.endTime,
        text: segment.text,
        createdAt: now
      }));

      const next: TranscriptRecord = {
        id: transcriptId,
        videoId,
        language: draft.language,
        status: "completed",
        errorMessage: null,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
        segments
      };

      state.transcripts = state.transcripts.filter((item) => item.videoId !== videoId);
      state.transcripts.push(next);
      return next;
    });
  }

  async function generateChaptersForVideo(videoId: string): Promise<VideoChapter[]> {
    const transcript = await findTranscriptRecord(videoId);
    if (!transcript || transcript.status !== "completed") {
      return [];
    }

    const currentState = await store.read();
    const llmConfig = resolveLlmConfig(currentState.llmSettings, environment);
    const effectiveEnv = { ...environment, llmBaseUrl: llmConfig.baseUrl, llmApiKey: llmConfig.apiKey };
    const drafts = await buildChaptersFromTranscript(transcript, effectiveEnv, llmConfig.chaptersModel);
    const now = context.clock.now().toISOString();

    return store.update((state) => {
      state.chapters = state.chapters.filter((chapter) => chapter.videoId !== videoId);
      const next = drafts.map((chapter) => ({
        id: context.ids.id("chapter"),
        videoId,
        title: chapter.title,
        startTime: chapter.startTime,
        endTime: chapter.endTime,
        summary: chapter.summary,
        index: chapter.index,
        createdAt: now,
        updatedAt: now
      }));
      state.chapters.push(...next);
      return next;
    });
  }

  async function claimNextRenderJobId(): Promise<string | null> {
    const staleAfterMs = 5 * 60 * 1000;
    return store.update((draft) => {
      const now = context.clock.now();
      const nowIso = now.toISOString();
      const candidate = draft.renderJobs.find((job) => {
        if (job.status === "pending") {
          return true;
        }
        if (job.status !== "processing") {
          return false;
        }
        const updatedAt = new Date(job.updatedAt);
        return Number.isFinite(updatedAt.getTime()) && now.getTime() - updatedAt.getTime() > staleAfterMs;
      });

      if (!candidate) {
        return null;
      }

      candidate.status = "processing";
      candidate.progress = Math.max(1, candidate.progress ?? 0);
      candidate.error = null;
      candidate.updatedAt = nowIso;
      return candidate.id;
    });
  }

  async function claimNextTranscriptVideoId(): Promise<string | null> {
    return store.update((draft) => {
      const now = context.clock.now().toISOString();
      const transcript = draft.transcripts.find((item) => item.status === "pending");
      if (!transcript) {
        return null;
      }
      transcript.status = "processing";
      transcript.errorMessage = null;
      transcript.updatedAt = now;
      transcript.segments = [];
      return transcript.videoId;
    });
  }

  async function claimNextChapterVideoId(): Promise<string | null> {
    const state = await store.read();
    const completedByVideoId = new Set(
      state.transcripts
        .filter((item) => item.status === "completed" && item.segments.length > 0)
        .map((item) => item.videoId)
    );

    for (const videoId of completedByVideoId) {
      const hasChapters = state.chapters.some((chapter) => chapter.videoId === videoId);
      if (!hasChapters) {
        return videoId;
      }
    }

    return null;
  }

  return {
    environment,
    context,
    async getSessionFromAccessToken(accessToken) {
      return accessToken ? context.resolveSession(accessToken) : null;
    },
    async runBackgroundCycle(input) {
      const maxRenderJobs = Math.max(0, input?.maxRenderJobs ?? 1);
      const maxTranscriptJobs = Math.max(0, input?.maxTranscriptJobs ?? 1);
      const maxChapterJobs = Math.max(0, input?.maxChapterJobs ?? 1);

      let processedRenderJobs = 0;
      let processedTranscriptJobs = 0;
      let processedChapterJobs = 0;

      for (let index = 0; index < maxRenderJobs; index += 1) {
        const jobId = await claimNextRenderJobId();
        if (!jobId) {
          break;
        }
        await processRenderJob(jobId);
        processedRenderJobs += 1;
      }

      for (let index = 0; index < maxTranscriptJobs; index += 1) {
        const videoId = await claimNextTranscriptVideoId();
        if (!videoId) {
          break;
        }
        try {
          await generateTranscriptForVideo(videoId, { markProcessing: false });
        } catch {
          // Errors are persisted in transcript state by generateTranscriptForVideo.
        }
        processedTranscriptJobs += 1;
      }

      for (let index = 0; index < maxChapterJobs; index += 1) {
        const videoId = await claimNextChapterVideoId();
        if (!videoId) {
          break;
        }
        await generateChaptersForVideo(videoId);
        processedChapterJobs += 1;
      }

      return { processedRenderJobs, processedTranscriptJobs, processedChapterJobs };
    },
    async requestPasswordReset(input) {
      const email = input.email.trim().toLowerCase();
      if (!email) {
        throw new DomainError("Email is required.", "INVALID_INPUT", 400);
      }

      const user = await context.users.findByEmail(email);
      if (!user) {
        return {
          success: true,
          message: "Если аккаунт с таким email существует, код сброса уже отправлен администратору."
        };
      }

      const token = randomBytes(20).toString("hex");
      const now = context.clock.now();
      const nowIso = now.toISOString();
      const expiresAt = new Date(now.getTime() + 1000 * 60 * 30).toISOString();

      await store.update((draft) => {
        draft.passwordResetTokens = draft.passwordResetTokens.filter((item) => item.userId !== user.id);
        draft.passwordResetTokens.push({
          id: context.ids.id("pwdreset"),
          userId: user.id,
          token,
          expiresAt,
          consumedAt: null,
          createdAt: nowIso
        });
      });

      if (environment.nodeEnv === "production") {
        console.log(
          JSON.stringify(
            {
              service: "qreata-box-api",
              event: "password-reset-token-created",
              email,
              token,
              expiresAt
            },
            null,
            2
          )
        );
      }

      // Send password reset email via SMTP if configured
      const smtpConfig = resolveSmtpConfig(await store.read());
      const brandingName = (await store.read()).brandingSettings?.productName || "Qreata Box";
      const { sendPasswordResetEmail } = await import("./email.js");
      await sendPasswordResetEmail(smtpConfig, email, token, environment.appUrl, brandingName).catch((err) => {
        console.error("[email] Failed to send reset email:", err);
      });

      return {
        success: true,
        message:
          environment.nodeEnv === "production"
            ? "Если аккаунт с таким email существует, ссылка для сброса пароля отправлена."
            : "Код сброса создан. Используйте его в форме нового пароля.",
        resetToken: environment.nodeEnv === "production" ? undefined : token
      };
    },
    async resetPassword(input) {
      const token = input.token.trim();
      const nextPassword = input.newPassword;
      if (!token) {
        throw new DomainError("Reset token is required.", "RESET_TOKEN_REQUIRED", 400);
      }
      if (nextPassword.trim().length < 8) {
        throw new DomainError("Password must contain at least 8 characters.", "WEAK_PASSWORD", 400);
      }

      const updated = await store.update((draft) => {
        const tokenRecord = draft.passwordResetTokens.find((item) => item.token === token && item.consumedAt === null);
        if (!tokenRecord) {
          return null;
        }
        if (new Date(tokenRecord.expiresAt) <= context.clock.now()) {
          return null;
        }

        const user = draft.users.find((item) => item.id === tokenRecord.userId);
        if (!user) {
          return null;
        }

        user.passwordHash = passwords.hash(nextPassword);
        tokenRecord.consumedAt = context.clock.now().toISOString();
        for (const session of draft.sessions) {
          if (session.userId === user.id) {
            session.revokedAt = context.clock.now().toISOString();
          }
        }

        return true;
      });

      if (!updated) {
        throw new DomainError("Reset token is invalid or expired.", "INVALID_RESET_TOKEN", 400);
      }

      return {
        success: true,
        message: "Пароль успешно обновлён."
      };
    },
    async listFolders(accessToken) {
      const user = await context.ensureUser(accessToken);
      const state = await store.read();
      return state.folders
        .filter((folder) => folder.userId === user.id)
        .map(({ userId: _userId, ...folder }) => folder)
        .sort((left, right) => left.name.localeCompare(right.name));
    },
    async createFolder(accessToken, input) {
      const user = await context.ensureUser(accessToken);
      const name = normalizeName(input.name, 80);

      if (!name) {
        throw new DomainError("Folder name cannot be empty.", "FOLDER_NAME_REQUIRED", 400);
      }

      if (input.parentId) {
        await ensureFolderBelongsToUser(store, input.parentId, user.id);
      }

      return store.update((draft) => {
        const duplicate = draft.folders.find((folder) => folder.userId === user.id && folder.name.toLowerCase() === name.toLowerCase());
        if (duplicate) {
          throw new DomainError("Folder with this name already exists.", "FOLDER_EXISTS", 409);
        }

        const folder: FolderRecord = {
          id: context.ids.id("folder"),
          userId: user.id,
          name,
          parentId: input.parentId ?? null,
          createdAt: context.clock.now().toISOString()
        };

        draft.folders.push(folder);
        const { userId: _userId, ...publicFolder } = folder;
        return publicFolder;
      });
    },
    async listTags(accessToken) {
      const user = await context.ensureUser(accessToken);
      const state = await store.read();
      return state.tags
        .filter((tag) => tag.userId === user.id)
        .map(({ userId: _userId, ...tag }) => tag)
        .sort((left, right) => left.name.localeCompare(right.name));
    },
    async createTag(accessToken, input) {
      const user = await context.ensureUser(accessToken);
      const name = normalizeName(input.name, 50);

      if (!name) {
        throw new DomainError("Tag name cannot be empty.", "TAG_NAME_REQUIRED", 400);
      }

      return store.update((draft) => {
        const duplicate = draft.tags.find((tag) => tag.userId === user.id && tag.name.toLowerCase() === name.toLowerCase());
        if (duplicate) {
          throw new DomainError("Tag with this name already exists.", "TAG_EXISTS", 409);
        }

        const tag: TagRecord = {
          id: context.ids.id("tag"),
          userId: user.id,
          name,
          createdAt: context.clock.now().toISOString()
        };

        draft.tags.push(tag);
        const { userId: _userId, ...publicTag } = tag;
        return publicTag;
      });
    },
    async getEditState(accessToken, videoId) {
      await context.getVideo(accessToken, videoId);
      const state = await store.read();
      return state.editStates[videoId] ?? null;
    },
    async saveEditState(accessToken, videoId, input) {
      await context.getVideo(accessToken, videoId);
      return store.update((draft) => {
        const next: VideoEditState = {
          version: input.version ?? 2,
          segments: input.segments ?? [],
          zoomRegions: input.zoomRegions ?? [],
          background: input.background ?? { type: "solid", color: "#1a1a2e" },
          videoPadding: input.videoPadding ?? 0,
          videoBorderRadius: input.videoBorderRadius ?? 16,
          updatedAt: context.clock.now().toISOString()
        };

        draft.editStates[videoId] = next;
        return next;
      });
    },
    async clearEditState(accessToken, videoId) {
      await context.getVideo(accessToken, videoId);
      await store.update((draft) => {
        draft.editStates[videoId] = null;
      });
    },
    async getTranscript(accessToken, videoId) {
      await context.getVideo(accessToken, videoId);
      return { transcript: await findTranscriptRecord(videoId) };
    },
    async generateTranscript(accessToken, videoId) {
      await context.getVideo(accessToken, videoId);
      const transcript = await generateTranscriptForVideo(videoId, { markProcessing: true });
      return { success: true, transcript };
    },
    async listChapters(accessToken, videoId) {
      await context.getVideo(accessToken, videoId);
      const state = await store.read();
      return state.chapters
        .filter((chapter) => chapter.videoId === videoId)
        .sort((left, right) => left.index - right.index);
    },
    async generateChapters(accessToken, videoId) {
      await context.getVideo(accessToken, videoId);
      await ensureCompletedTranscript(accessToken, videoId);
      const chapters = await generateChaptersForVideo(videoId);
      return { success: true, chapters };
    },
    async listScenarios(accessToken) {
      const user = accessToken ? await context.resolveSession(accessToken) : null;
      const state = await store.read();
      return state.scenarios
        .filter((scenario) => scenario.isSystem || (user && scenario.userId === user.user.id))
        .sort((left, right) => {
          if (left.isSystem !== right.isSystem) {
            return left.isSystem ? -1 : 1;
          }
          return right.createdAt.localeCompare(left.createdAt);
        });
    },
    async createScenario(accessToken, input) {
      const user = await context.ensureUser(accessToken);
      const name = normalizeName(input.name, 80);
      const systemPrompt = input.systemPrompt.trim();
      if (!name) {
        throw new DomainError("Scenario name cannot be empty.", "SCENARIO_NAME_REQUIRED", 400);
      }
      if (!systemPrompt) {
        throw new DomainError("System prompt cannot be empty.", "SCENARIO_PROMPT_REQUIRED", 400);
      }

      return store.update((state) => {
        const now = context.clock.now().toISOString();
        const scenario: ScenarioRecord = {
          id: context.ids.id("scenario"),
          userId: user.id,
          name,
          description: input.description?.trim() || null,
          systemPrompt,
          modelId: input.modelId?.trim() || "deepseek/deepseek-v3.2",
          temperature: input.temperature ?? 0.3,
          maxTokens: input.maxTokens ?? 2000,
          isSystem: false,
          createdAt: now,
          updatedAt: now
        };
        state.scenarios.push(scenario);
        return scenario;
      });
    },
    async updateScenario(accessToken, scenarioId, input) {
      const user = await context.ensureUser(accessToken);
      await ensureScenarioBelongsToUser(store, scenarioId, user.id);

      return store.update((state) => {
        const scenario = state.scenarios.find((item) => item.id === scenarioId && !item.isSystem && item.userId === user.id);
        if (!scenario) {
          throw new DomainError("Scenario not found.", "SCENARIO_NOT_FOUND", 404);
        }

        scenario.name = input.name?.trim() || scenario.name;
        scenario.description = input.description === undefined ? scenario.description : input.description.trim() || null;
        scenario.systemPrompt = input.systemPrompt?.trim() || scenario.systemPrompt;
        scenario.modelId = input.modelId?.trim() || scenario.modelId;
        scenario.temperature = input.temperature ?? scenario.temperature;
        scenario.maxTokens = input.maxTokens ?? scenario.maxTokens;
        scenario.updatedAt = context.clock.now().toISOString();
        return clone(scenario);
      });
    },
    async deleteScenario(accessToken, scenarioId) {
      const user = await context.ensureUser(accessToken);
      const scenario = await ensureScenarioBelongsToUser(store, scenarioId, user.id);
      if (scenario.isSystem) {
        throw new DomainError("System scenario cannot be deleted.", "SCENARIO_SYSTEM_LOCKED", 409);
      }

      await store.update((state) => {
        state.scenarios = state.scenarios.filter((item) => item.id !== scenarioId);
      });
    },
    async listDocuments(accessToken, videoId) {
      const user = await context.ensureUser(accessToken);
      if (videoId) {
        await context.getVideo(accessToken, videoId);
      }
      const state = await store.read();
      const videoIds = new Set(
        state.videos.filter((video) => video.ownerUserId === user.id).map((video) => video.id)
      );

      return state.documents
        .filter((document) => videoIds.has(document.videoId) && (!videoId || document.videoId === videoId))
        .sort((left, right) => right.createdAt.localeCompare(left.createdAt));
    },
    async createCustomDocument(accessToken, input) {
      const video = await context.getVideo(accessToken, input.videoId);
      const title = normalizeName(input.title, 120);
      const content = input.content.trim();
      if (!title) {
        throw new DomainError("Document title cannot be empty.", "DOCUMENT_TITLE_REQUIRED", 400);
      }
      if (!content) {
        throw new DomainError("Document content cannot be empty.", "DOCUMENT_CONTENT_REQUIRED", 400);
      }

      return store.update((state) => {
        const now = context.clock.now().toISOString();
        const document: DocumentRecord = {
          id: context.ids.id("doc"),
          videoId: video.id,
          scenarioId: null,
          scenarioName: "Custom document",
          title,
          content,
          modelUsed: "manual",
          tokensUsed: null,
          isPublic: input.isPublic ?? false,
          isCustom: true,
          createdAt: now,
          updatedAt: now
        };
        state.documents.push(document);
        return document;
      });
    },
    async updateDocument(accessToken, documentId, input) {
      const user = await context.ensureUser(accessToken);
      await ensureDocumentBelongsToUser(store, documentId, user.id);

      return store.update((state) => {
        const document = state.documents.find((item) => item.id === documentId);
        if (!document) {
          throw new DomainError("Document not found.", "DOCUMENT_NOT_FOUND", 404);
        }

        document.title = input.title?.trim() || document.title;
        document.content = input.content?.trim() || document.content;
        document.isPublic = input.isPublic ?? document.isPublic;
        document.updatedAt = context.clock.now().toISOString();
        return clone(document);
      });
    },
    async deleteDocument(accessToken, documentId) {
      const user = await context.ensureUser(accessToken);
      await ensureDocumentBelongsToUser(store, documentId, user.id);
      await store.update((state) => {
        state.documents = state.documents.filter((item) => item.id !== documentId);
      });
    },
    async generateDocument(accessToken, input) {
      const video = await context.getVideo(accessToken, input.videoId);
      const scenario = await findAccessibleScenario(accessToken, input.scenarioId);
      const transcript = await ensureCompletedTranscript(accessToken, input.videoId);
      const chapters = await this.listChapters(accessToken, input.videoId);
      const docState = await store.read();
      const docLlmConfig = resolveLlmConfig(docState.llmSettings, environment);
      const docEffectiveEnv = { ...environment, llmBaseUrl: docLlmConfig.baseUrl, llmApiKey: docLlmConfig.apiKey };
      const generated = await resolveGeneratedDocument(docEffectiveEnv, {
        request: input,
        video,
        transcript,
        scenario,
        chapters
      });
      const now = context.clock.now().toISOString();

      const document = await store.update((state) => {
        const next: DocumentRecord = {
          id: context.ids.id("doc"),
          videoId: video.id,
          scenarioId: scenario.id,
          scenarioName: scenario.name,
          title: formatDocumentTitle(scenario, video),
          content: generated.content,
          modelUsed: generated.modelUsed,
          tokensUsed: generated.tokensUsed,
          isPublic: false,
          isCustom: false,
          createdAt: now,
          updatedAt: now
        };
        state.documents.push(next);
        return next;
      });

      return { success: true, document };
    },
    async streamGenerateDocument(accessToken, input) {
      const scenario = await findAccessibleScenario(accessToken, input.scenarioId);
      const result = await this.generateDocument(accessToken, input);
      return {
        document: result.document,
        chunks: chunkContent(result.document.content),
        scenarioName: scenario.name,
        model: result.document.modelUsed
      };
    },
    async createRenderJob(accessToken, input) {
      await context.getVideo(accessToken, input.videoId);
      const user = await context.ensureUser(accessToken);
      const now = context.clock.now().toISOString();
      const job = await store.update((state) => {
        const next: RenderJobRecord = {
          id: context.ids.id("render"),
          videoId: input.videoId,
          userId: user.id,
          status: "pending",
          progress: 0,
          error: null,
          outputPlaybackUrl: null,
          outputStorageKey: null,
          createdAt: now,
          updatedAt: now,
          completedAt: null,
          config: {
            segments: input.segments,
            zoomRegions: input.zoomRegions,
            background: input.background,
            videoPadding: input.videoPadding,
            videoBorderRadius: input.videoBorderRadius
          }
        };
        state.renderJobs.push(next);
        return next;
      });

      return { success: true, jobId: job.id };
    },
    async getRenderJob(accessToken, jobId) {
      const user = await context.ensureUser(accessToken);
      const state = await store.read();
      const job = state.renderJobs.find((item) => item.id === jobId && item.userId === user.id);
      if (!job) {
        throw new DomainError("Render job not found.", "RENDER_JOB_NOT_FOUND", 404);
      }
      return { job };
    },
    async resolveRenderOutput(jobId, accessToken) {
      const { job } = await this.getRenderJob(accessToken, jobId);
      if (job.status !== "completed" || !("outputStorageKey" in job) || !(job as RenderJobRecord).outputStorageKey) {
        throw new DomainError("Render output is not ready yet.", "RENDER_NOT_READY", 409);
      }

      const outputStorageKey = (job as RenderJobRecord).outputStorageKey!;
      const absolutePath = store.absoluteRenderPath(outputStorageKey);
      const fileInfo = await stat(absolutePath);
      return { job, absolutePath, size: fileInfo.size, mimeType: "video/mp4" };
    },
    async initExtensionUpload(accessToken, input) {
      const user = await context.ensureUser(accessToken);
      const storageKey = `${user.id}/${Date.now()}-${input.originalFilename.replace(/[^a-zA-Z0-9._-]+/g, "-")}`;

      const video = await context.createVideo(accessToken, {
        title: parseVideoTitle(input),
        originalFilename: input.originalFilename,
        storageKey,
        mimeType: input.mimeType,
        fileSizeBytes: input.fileSizeBytes,
        durationSeconds: input.durationSeconds ?? null,
        source: "extension"
      });

      const uploadId = context.ids.id("upload");
      const expiresAt = new Date(context.clock.now().getTime() + 1000 * 60 * 60).toISOString();
      await mkdir(join(store.uploadsDir, uploadId), { recursive: true });

      await store.update((draft) => {
        draft.uploads.push({
          id: uploadId,
          userId: user.id,
          videoId: video.id,
          originalFilename: input.originalFilename,
          mimeType: input.mimeType,
          expectedBytes: input.fileSizeBytes,
          durationSeconds: input.durationSeconds ?? null,
          uploadedBytes: 0,
          partSizeBytes: environment.extensionMaxUploadPartSizeBytes,
          createdAt: context.clock.now().toISOString(),
          expiresAt,
          completedAt: null,
          partNumbers: []
        });
      });

      return {
        uploadId,
        partSizeBytes: environment.extensionMaxUploadPartSizeBytes,
        expiresAt,
        video
      };
    },
    async putExtensionUploadPart(accessToken, uploadId, partNumber, buffer) {
      const user = await context.ensureUser(accessToken);
      if (!Number.isInteger(partNumber) || partNumber < 1) {
        throw new DomainError("Part number must be a positive integer.", "INVALID_PART_NUMBER", 400);
      }

      const upload = await store.update(async (draft) => {
        const found = draft.uploads.find((item) => item.id === uploadId && item.userId === user.id);
        if (!found) {
          throw new DomainError("Upload not found.", "UPLOAD_NOT_FOUND", 404);
        }
        if (found.completedAt) {
          throw new DomainError("Upload already completed.", "UPLOAD_COMPLETED", 409);
        }
        if (new Date(found.expiresAt) <= context.clock.now()) {
          throw new DomainError("Upload has expired.", "UPLOAD_EXPIRED", 410);
        }

        const existingIndex = found.partNumbers.indexOf(partNumber);
        const partPath = store.uploadPartPath(uploadId, partNumber);
        await mkdir(dirname(partPath), { recursive: true });
        await writeFile(partPath, buffer);

        if (existingIndex === -1) {
          found.partNumbers.push(partNumber);
        }

        found.partNumbers = Array.from(new Set(found.partNumbers));
        found.uploadedBytes = 0;
        for (const currentPartNumber of found.partNumbers) {
          const partInfo = await stat(store.uploadPartPath(uploadId, currentPartNumber));
          found.uploadedBytes += partInfo.size;
        }

        return clone(found);
      });

      return {
        uploadId,
        partNumber,
        receivedBytes: buffer.byteLength,
        totalUploadedBytes: upload.uploadedBytes
      };
    },
    async completeExtensionUpload(accessToken, uploadId, _input) {
      const user = await context.ensureUser(accessToken);
      const uploadState = await store.read();
      const upload = uploadState.uploads.find((item) => item.id === uploadId && item.userId === user.id);
      if (!upload) {
        throw new DomainError("Upload not found.", "UPLOAD_NOT_FOUND", 404);
      }
      if (upload.completedAt) {
        const video = await context.getVideo(accessToken, upload.videoId);
        return { uploadId, completed: true, video };
      }

      const video = await context.getVideo(accessToken, upload.videoId);
      const absoluteVideoPath = store.absoluteVideoPath(video.storageKey);
      await mkdir(dirname(absoluteVideoPath), { recursive: true });

      const sortedParts = [...upload.partNumbers].sort((left, right) => left - right);
      const writer = createWriteStream(absoluteVideoPath);
      const writerClosed = new Promise<void>((resolveWriter, rejectWriter) => {
        writer.on("finish", () => resolveWriter());
        writer.on("error", rejectWriter);
      });
      for (const partNumber of sortedParts) {
        writer.write(await readFile(store.uploadPartPath(uploadId, partNumber)));
      }
      writer.end();
      await writerClosed;

      const normalizedVideo = await normalizeUploadedVideoToMp4({
        sourcePath: absoluteVideoPath,
        sourceMimeType: upload.mimeType || video.mimeType,
        sourceStorageKey: video.storageKey,
        sourceFilename: video.originalFilename,
        videosDir: store.videosDir
      });
      const finalStats = await stat(normalizedVideo.absolutePath);

      let thumbnailUrl: string | null = null;
      try {
        const thumbPath = normalizedVideo.absolutePath.replace(/\.mp4$/, ".thumb.jpg");
        await runCommand("ffmpeg", [
          "-y", "-i", normalizedVideo.absolutePath,
          "-ss", "1", "-vframes", "1",
          "-vf", "scale=640:-2",
          "-q:v", "4",
          thumbPath
        ]);
        thumbnailUrl = `/api/videos/${video.id}/thumbnail`;
      } catch {
        // Thumbnail generation is best-effort; continue without it.
      }

      const updatedVideo = await context.updateVideo(accessToken, video.id, {
        status: "ready"
      });
      await store.update((draft) => {
        const targetVideo = draft.videos.find((item) => item.id === video.id);
        if (targetVideo) {
          targetVideo.storageKey = normalizedVideo.storageKey;
          targetVideo.mimeType = normalizedVideo.mimeType;
          targetVideo.originalFilename = normalizedVideo.originalFilename;
          targetVideo.fileSizeBytes = finalStats.size;
          targetVideo.playbackUrl = `/api/videos/${video.id}/stream`;
          targetVideo.thumbnailUrl = thumbnailUrl;
          targetVideo.updatedAt = context.clock.now().toISOString();
        }

        const targetUpload = draft.uploads.find((item) => item.id === uploadId);
        if (targetUpload) {
          targetUpload.completedAt = context.clock.now().toISOString();
          targetUpload.uploadedBytes = finalStats.size;
        }
      });

      const transcriptProcessingTimestamp = context.clock.now().toISOString();
      await store.update((draft) => {
        const existingTranscript = draft.transcripts.find((item) => item.videoId === video.id);
        if (existingTranscript) {
          existingTranscript.status = "pending";
          existingTranscript.errorMessage = null;
          existingTranscript.updatedAt = transcriptProcessingTimestamp;
          existingTranscript.segments = [];
        } else {
          draft.transcripts.push({
            id: context.ids.id("transcript"),
            videoId: video.id,
            language: "ru",
            status: "pending",
            errorMessage: null,
            createdAt: transcriptProcessingTimestamp,
            updatedAt: transcriptProcessingTimestamp,
            segments: []
          });
        }

        draft.chapters = draft.chapters.filter((chapter) => chapter.videoId !== video.id);
      });

      await store.removeUploadWorkspace(uploadId);

      return {
        uploadId,
        completed: true,
        video: {
          ...updatedVideo,
          storageKey: normalizedVideo.storageKey,
          mimeType: normalizedVideo.mimeType,
          originalFilename: normalizedVideo.originalFilename,
          fileSizeBytes: finalStats.size,
          playbackUrl: `/api/videos/${video.id}/stream`
        }
      };
    },
    async removeVideo(accessToken, videoId) {
      const video = await context.getVideo(accessToken, videoId);
      const state = await store.read();
      const renderOutputs = state.renderJobs
        .filter((job) => job.videoId === videoId && job.outputStorageKey)
        .map((job) => job.outputStorageKey as string);
      await context.deleteVideo(accessToken, videoId);
      await store.removeVideoFile(video.storageKey);
      for (const renderStorageKey of renderOutputs) {
        await store.removeRenderFile(renderStorageKey);
      }
    },
    async resolveVideoFile(videoId, accessToken) {
      const video = await context.getVideo(accessToken, videoId);
      const absolutePath = store.absoluteVideoPath(video.storageKey);
      let fileInfo;
      try {
        fileInfo = await stat(absolutePath);
      } catch {
        throw new DomainError("Video file not found on disk.", "VIDEO_FILE_NOT_FOUND", 404);
      }
      return { video, absolutePath, size: fileInfo.size };
    },
    async getPublicVideo(videoId, accessToken = null) {
      const { video } = await ensureVideoVisibleForViewer(videoId, accessToken);

      return {
        video: {
          id: video.id,
          title: video.title,
          originalFilename: video.originalFilename,
          mimeType: video.mimeType,
          durationSeconds: video.durationSeconds,
          status: video.status,
          thumbnailUrl: video.thumbnailUrl,
          playbackUrl: `/api/public/videos/${video.id}/stream`,
          access: video.access,
          createdAt: video.createdAt
        }
      };
    },
    async getPublicTranscript(videoId, accessToken = null) {
      await ensureVideoVisibleForViewer(videoId, accessToken);

      const state = await store.read();
      const transcript = state.transcripts.find((item) => item.videoId === videoId) ?? null;
      return { transcript };
    },
    async listPublicChapters(videoId, accessToken = null) {
      await ensureVideoVisibleForViewer(videoId, accessToken);

      const state = await store.read();
      return state.chapters
        .filter((chapter) => chapter.videoId === videoId)
        .sort((left, right) => left.startTime - right.startTime);
    },
    async listPublicDocuments(videoId, accessToken = null) {
      await ensureVideoVisibleForViewer(videoId, accessToken);

      const state = await store.read();
      return state.documents
        .filter((document) => document.videoId === videoId && document.isPublic)
        .sort((left, right) => right.createdAt.localeCompare(left.createdAt));
    },
    async resolvePublicVideoFile(videoId, accessToken = null) {
      const { video } = await ensureVideoVisibleForViewer(videoId, accessToken);

      const absolutePath = store.absoluteVideoPath(video.storageKey);
      let fileInfo;
      try {
        fileInfo = await stat(absolutePath);
      } catch {
        throw new DomainError("Video file not found on disk.", "VIDEO_FILE_NOT_FOUND", 404);
      }

      return { video, absolutePath, size: fileInfo.size };
    },
    async recordView(accessToken, input) {
      const { video, session } = await ensureVideoVisibleForViewer(input.videoId, accessToken);
      const resolvedViewerId = session?.user.id ?? input.viewerId?.trim() ?? null;
      const resolvedAnonymousId = !resolvedViewerId ? input.anonymousId?.trim() ?? null : null;

      if (!resolvedViewerId && !resolvedAnonymousId) {
        throw new DomainError("viewerId or anonymousId is required.", "VIEWER_REQUIRED", 400);
      }

      if (resolvedViewerId === video.ownerUserId) {
        return { recorded: false, reason: "owner" };
      }

      const viewerKey = resolvedViewerId ? `user:${resolvedViewerId}` : `anon:${resolvedAnonymousId!}`;

      const recorded = await store.update((draft) => {
        const duplicate = draft.views.find((view) => view.videoId === input.videoId && view.viewerKey === viewerKey);
        if (duplicate) {
          return false;
        }

        draft.views.push({
          id: context.ids.id("view"),
          videoId: input.videoId,
          viewerKey,
          createdAt: context.clock.now().toISOString(),
          userAgent: input.userAgent ?? null
        });
        return true;
      });

      return recorded ? { recorded: true } : { recorded: false, reason: "duplicate" };
    },
    async getViewStats(accessToken, videoId) {
      const user = await context.ensureUser(accessToken);
      const video = await context.videos.findById(videoId);
      if (!video || video.status !== "ready") {
        throw new DomainError("Video not found.", "VIDEO_NOT_FOUND", 404);
      }
      if (video.ownerUserId !== user.id) {
        throw new DomainError("Only the owner can view stats.", "FORBIDDEN", 403);
      }

      const state = await store.read();
      const views = state.views.filter((view) => view.videoId === videoId);
      const uniqueViewers = new Set(views.map((view) => view.viewerKey)).size;
      const authenticatedViews = views.filter((view) => view.viewerKey.startsWith("user:")).length;
      const anonymousViews = views.filter((view) => view.viewerKey.startsWith("anon:")).length;

      return {
        totalViews: views.length,
        uniqueViewers,
        authenticatedViews,
        anonymousViews
      };
    },
    async listViewers(accessToken, videoId) {
      const user = await context.ensureUser(accessToken);
      const video = await context.videos.findById(videoId);
      if (!video || video.status !== "ready") {
        throw new DomainError("Video not found.", "VIDEO_NOT_FOUND", 404);
      }

      if (video.ownerUserId !== user.id) {
        throw new DomainError("Only the owner can view viewers.", "FORBIDDEN", 403);
      }

      const state = await store.read();
      const emailByUserId = new Map(state.users.map((record) => [record.id, record.email] as const));

      return state.views
        .filter((view) => view.videoId === videoId)
        .sort((left, right) => right.createdAt.localeCompare(left.createdAt))
        .map((view) => {
          if (view.viewerKey.startsWith("user:")) {
            const viewerId = view.viewerKey.slice("user:".length);
            return {
              id: viewerId,
              email: emailByUserId.get(viewerId) ?? null,
              type: "authenticated" as const,
              viewedAt: view.createdAt
            };
          }

          return {
            id: view.viewerKey.slice("anon:".length),
            email: null,
            type: "anonymous" as const,
            viewedAt: view.createdAt
          };
        });
    },
    async listComments(videoId, accessToken) {
      await ensureVideoVisibleForViewer(videoId, accessToken);

      const state = await store.read();
      const emailByUserId = new Map(state.users.map((record) => [record.id, record.email] as const));

      return state.comments
        .filter((comment) => comment.videoId === videoId)
        .sort((left, right) => right.createdAt.localeCompare(left.createdAt))
        .map((comment) => ({
          ...comment,
          userEmail: comment.userId ? (emailByUserId.get(comment.userId) ?? null) : null
        }));
    },
    async createComment(accessToken, videoId, input) {
      const { video, session } = await ensureVideoVisibleForViewer(videoId, accessToken);

      const content = normalizeName(input.content ?? "", 2000);
      if (!content) {
        throw new DomainError("Comment content is required.", "COMMENT_CONTENT_REQUIRED", 400);
      }

      const rawTimestamp = Number(input.timestamp);
      const durationSeconds = video.durationSeconds ?? 0;
      const timestamp = Number.isFinite(rawTimestamp)
        ? Math.max(0, durationSeconds > 0 ? Math.min(rawTimestamp, durationSeconds) : rawTimestamp)
        : 0;

      return store.update((draft) => {
        const now = context.clock.now().toISOString();
        const comment: CommentRecord = {
          id: context.ids.id("comment"),
          videoId,
          userId: session?.user.id ?? null,
          content,
          timestamp,
          createdAt: now,
          updatedAt: now
        };

        draft.comments.push(comment);

        return {
          ...comment,
          userEmail: session?.user.email ?? null
        };
      });
    },
    async getDashboardStats(accessToken, period) {
      const user = await context.ensureUser(accessToken);
      const state = await store.read();
      const periodDays = Number.isFinite(period) && period > 0 ? Math.min(Math.floor(period), 365) : 30;
      const periodStart = new Date(context.clock.now());
      periodStart.setDate(periodStart.getDate() - periodDays);

      const videos = state.videos.filter((video) => video.ownerUserId === user.id);
      const videoIds = new Set(videos.map((video) => video.id));
      const views = state.views.filter((view) => videoIds.has(view.videoId) && new Date(view.createdAt) >= periodStart);
      const comments = state.comments.filter((comment) => videoIds.has(comment.videoId) && new Date(comment.createdAt) >= periodStart);

      const totalVideos = videos.filter((video) => video.status === "ready").length;
      const totalViews = views.length;
      const uniqueViewers = new Set(views.map((view) => view.viewerKey)).size;
      const totalComments = comments.length;
      const totalStorageBytes = videos.reduce((sum, video) => sum + video.fileSizeBytes, 0);

      const recentActivity: DashboardActivityItem[] = [
        ...videos
          .filter((video) => new Date(video.createdAt) >= periodStart)
          .map((video) => ({
            id: `upload-${video.id}`,
            type: "upload" as const,
            videoTitle: video.title,
            videoId: video.id,
            timestamp: video.createdAt
          })),
        ...views.map((view) => {
          const video = videos.find((item) => item.id === view.videoId)!;
          return {
            id: view.id,
            type: "view" as const,
            videoTitle: video.title,
            videoId: video.id,
            timestamp: view.createdAt
          };
        }),
        ...comments.map((comment) => {
          const video = videos.find((item) => item.id === comment.videoId)!;
          return {
            id: comment.id,
            type: "comment" as const,
            videoTitle: video.title,
            videoId: video.id,
            timestamp: comment.createdAt
          };
        })
      ]
        .sort((left, right) => right.timestamp.localeCompare(left.timestamp))
        .slice(0, 10);

      const viewCountByVideo = new Map<string, number>();
      for (const view of views) {
        viewCountByVideo.set(view.videoId, (viewCountByVideo.get(view.videoId) ?? 0) + 1);
      }
      const commentCountByVideo = new Map<string, number>();
      for (const comment of comments) {
        commentCountByVideo.set(comment.videoId, (commentCountByVideo.get(comment.videoId) ?? 0) + 1);
      }

      const topVideos: DashboardTopVideo[] = videos
        .filter((video) => video.status === "ready")
        .map((video) => ({
          id: video.id,
          title: video.title,
          views: viewCountByVideo.get(video.id) ?? 0,
          comments: commentCountByVideo.get(video.id) ?? 0,
          thumbnailUrl: video.thumbnailUrl
        }))
        .sort((left, right) => right.views - left.views)
        .slice(0, 5);

      const chartDays = Math.min(periodDays, 30);
      const viewsByDay: DashboardViewsByDay[] = [];
      for (let index = chartDays - 1; index >= 0; index -= 1) {
        const date = new Date(context.clock.now());
        date.setDate(date.getDate() - index);
        const dateLabel = date.toISOString().split("T")[0];
        const dayViews = views.filter((view) => view.createdAt.startsWith(dateLabel)).length;
        viewsByDay.push({ date: dateLabel, views: dayViews });
      }

      return {
        totalVideos,
        totalViews,
        uniqueViewers,
        totalComments,
        totalStorageBytes,
        recentActivity,
        viewsByDay,
        topVideos,
        period: periodDays
      };
    },

    async getLlmSettings(accessToken: string) {
      await context.ensureUser(accessToken);
      const state = await store.read();
      const config = resolveLlmConfig(state.llmSettings, environment);
      return {
        provider: (state.llmSettings?.provider ?? "openrouter") as "openrouter" | "openai" | "custom",
        baseUrl: config.baseUrl,
        apiKey: maskApiKey(config.apiKey),
        chaptersModel: config.chaptersModel,
        documentsModel: config.documentsModel,
      };
    },

    async updateLlmSettings(accessToken: string, input: { provider: string; baseUrl: string; apiKey?: string; chaptersModel: string; documentsModel: string }) {
      await context.ensureUser(accessToken);
      if (!VALID_LLM_PROVIDERS.has(input.provider)) {
        throw new DomainError("Invalid LLM provider.", "INVALID_INPUT", 400);
      }
      if (!input.baseUrl?.trim()) {
        throw new DomainError("Base URL is required.", "INVALID_INPUT", 400);
      }
      if (!input.chaptersModel?.trim()) {
        throw new DomainError("Chapters model is required.", "INVALID_INPUT", 400);
      }
      if (!input.documentsModel?.trim()) {
        throw new DomainError("Documents model is required.", "INVALID_INPUT", 400);
      }

      return store.update((state) => {
        const existingKey = state.llmSettings?.apiKey || environment.llmApiKey;
        state.llmSettings = {
          provider: input.provider as "openrouter" | "openai" | "custom",
          baseUrl: input.baseUrl.trim().replace(/\/$/, ""),
          apiKey: input.apiKey?.trim() || existingKey,
          chaptersModel: input.chaptersModel.trim(),
          documentsModel: input.documentsModel.trim(),
        };
        return {
          provider: state.llmSettings.provider,
          baseUrl: state.llmSettings.baseUrl,
          apiKey: maskApiKey(state.llmSettings.apiKey),
          chaptersModel: state.llmSettings.chaptersModel,
          documentsModel: state.llmSettings.documentsModel,
        };
      });
    },

    async fetchLlmModels(accessToken: string) {
      await context.ensureUser(accessToken);
      const state = await store.read();
      const config = resolveLlmConfig(state.llmSettings, environment);
      const baseUrl = config.baseUrl.trim().replace(/\/$/, "");
      const apiKey = config.apiKey;

      if (!baseUrl || !apiKey || apiKey === "dev-key") {
        return { models: [] as Array<{id: string; name: string}>, error: "LLM not configured. Set API key first." };
      }

      try {
        const response = await fetch(`${baseUrl}/models`, {
          headers: { Authorization: `Bearer ${apiKey}` },
          signal: AbortSignal.timeout(10_000),
        });
        if (!response.ok) {
          return { models: [] as Array<{id: string; name: string}>, error: `Provider returned ${response.status}` };
        }
        const payload = (await response.json()) as { data?: Array<{ id: string; name?: string }> };
        const models = (payload.data ?? [])
          .filter((m: { id: string; name?: string }) => m.id)
          .map((m: { id: string; name?: string }) => ({ id: m.id, name: m.name || m.id }))
          .sort((a: { name: string }, b: { name: string }) => a.name.localeCompare(b.name));
        return { models };
      } catch (err) {
        const message = err instanceof Error ? err.message : "Unknown error";
        return { models: [] as Array<{id: string; name: string}>, error: `Failed to fetch models: ${message}` };
      }
    },

    async getUserRole(userId: string): Promise<"admin" | "user"> {
      const state = await store.read();
      const user = state.users.find((u) => u.id === userId);
      return user?.role === "admin" ? "admin" : "user";
    },

    async getPublicBranding() {
      const state = await store.read();
      const hasLogo = await existsFile(join(environment.dataDir, "branding", "logo.png"));
      return {
        productName: state.brandingSettings?.productName || "Qreata Box",
        hasLogo,
      };
    },

    async getBrandingSettings(accessToken: string) {
      await context.ensureUser(accessToken);
      return this.getPublicBranding();
    },

    async updateBrandingSettings(accessToken: string, input: { productName?: string }) {
      await context.ensureUser(accessToken);
      return store.update((state) => {
        state.brandingSettings = {
          productName: (input.productName?.trim() || state.brandingSettings?.productName || "Qreata Box"),
        };
        return { productName: state.brandingSettings.productName };
      });
    },

    async uploadBrandingLogo(accessToken: string, logoBuffer: Buffer) {
      await context.ensureUser(accessToken);
      const brandingDir = join(environment.dataDir, "branding");
      await mkdir(brandingDir, { recursive: true });
      await writeFile(join(brandingDir, "logo.png"), logoBuffer);
      return { success: true };
    },

    async getSmtpSettings(accessToken: string) {
      await requireAdmin(accessToken);
      const state = await store.read();
      const config = resolveSmtpConfig(state);
      return {
        enabled: config.enabled,
        host: config.host,
        port: config.port,
        secure: config.secure,
        user: config.user,
        pass: config.pass ? "****" : "",
        from: config.from,
      };
    },

    async updateSmtpSettings(accessToken: string, input: { enabled?: boolean; host?: string; port?: number; secure?: boolean; user?: string; pass?: string; from?: string }) {
      await requireAdmin(accessToken);
      return store.update((state) => {
        const existing = state.smtpSettings;
        state.smtpSettings = {
          enabled: input.enabled ?? false,
          host: (input.host || "").trim(),
          port: Number(input.port) || 587,
          secure: input.secure ?? false,
          user: (input.user || "").trim(),
          pass: input.pass?.trim() || existing?.pass || "",
          from: (input.from || "").trim() || "noreply@qreata.box",
        };
        return {
          enabled: state.smtpSettings.enabled,
          host: state.smtpSettings.host,
          port: state.smtpSettings.port,
          secure: state.smtpSettings.secure,
          user: state.smtpSettings.user,
          pass: state.smtpSettings.pass ? "****" : "",
          from: state.smtpSettings.from,
        };
      });
    },

    async testSmtp(accessToken: string) {
      await requireAdmin(accessToken);
      const state = await store.read();
      const config = resolveSmtpConfig(state);
      const { testSmtpConnection } = await import("./email.js");
      return testSmtpConnection(config);
    },

    async listEmployees(accessToken: string) {
      await requireAdmin(accessToken);
      const state = await store.read();
      return state.users.map((u) => ({
        id: u.id,
        email: u.email,
        displayName: u.displayName,
        role: (u.role || "user") as "admin" | "user",
        status: (u.isAnonymous ? "invited" : "active") as "active" | "invited",
        createdAt: u.createdAt,
      }));
    },

    async inviteEmployee(accessToken: string, input: { email: string; displayName?: string }) {
      await requireAdmin(accessToken);
      const email = input.email.trim().toLowerCase();
      if (!email || !email.includes("@")) {
        throw new DomainError("Valid email is required.", "INVALID_INPUT", 400);
      }

      const state = await store.read();
      const existing = state.users.find((u) => u.email === email);
      if (existing) {
        throw new DomainError("User with this email already exists.", "CONFLICT", 409);
      }

      const inviteToken = randomBytes(32).toString("hex");
      const now = context.clock.now().toISOString();
      const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString();

      const userId = context.ids.id("user");
      await store.update((draft) => {
        draft.users.push({
          id: userId,
          email,
          displayName: input.displayName?.trim() || email.split("@")[0],
          organizationId: DEFAULT_ORGANIZATION_ID,
          isAnonymous: true,
          createdAt: now,
          passwordHash: "",
          role: "user",
          inviteToken,
          inviteExpiresAt: expiresAt,
        });
      });

      // Send invite email
      const smtpConfig = resolveSmtpConfig(await store.read());
      const brandingName = (await store.read()).brandingSettings?.productName || "Qreata Box";
      const { sendInviteEmail } = await import("./email.js");
      await sendInviteEmail(smtpConfig, email, inviteToken, environment.appUrl, brandingName).catch((err) => {
        console.error("[email] Failed to send invite:", err);
      });

      return { id: userId, email, inviteToken };
    },

    async removeEmployee(accessToken: string, userId: string) {
      const admin = await requireAdmin(accessToken);
      if (admin.id === userId) {
        throw new DomainError("Cannot remove yourself.", "INVALID_INPUT", 400);
      }

      const state = await store.read();
      const target = state.users.find((u) => u.id === userId);
      if (!target) {
        throw new DomainError("User not found.", "NOT_FOUND", 404);
      }

      await store.update((draft) => {
        draft.users = draft.users.filter((u) => u.id !== userId);
        draft.sessions = draft.sessions.filter((s) => s.userId !== userId);
      });

      return { success: true };
    },

    async acceptInvite(input: { token: string; password: string; displayName?: string }) {
      if (!input.token?.trim()) throw new DomainError("Token is required.", "INVALID_INPUT", 400);
      if (!input.password || input.password.length < 8) {
        throw new DomainError("Password must be at least 8 characters.", "INVALID_INPUT", 400);
      }

      const state = await store.read();
      const user = state.users.find((u) => u.inviteToken === input.token.trim());
      if (!user) throw new DomainError("Invalid or expired invite.", "NOT_FOUND", 404);

      const expiresAt = user.inviteExpiresAt;
      if (expiresAt && new Date(expiresAt) < new Date()) {
        throw new DomainError("Invite has expired.", "EXPIRED", 410);
      }

      const passwordHash = passwords.hash(input.password);

      await store.update((draft) => {
        const target = draft.users.find((u) => u.id === user.id);
        if (target) {
          target.passwordHash = passwordHash;
          target.isAnonymous = false;
          if (input.displayName?.trim()) target.displayName = input.displayName.trim();
          delete target.inviteToken;
          delete target.inviteExpiresAt;
        }
      });

      // Auto-login: create session
      const session = await context.login({ email: user.email, password: input.password });
      return { session };
    },
  };
}

let singletonRuntime: ApiRuntime | null = null;

export function getApiRuntime(environment: BoxEnvironmentShape = resolveBoxEnvironment()): ApiRuntime {
  if (!singletonRuntime) {
    singletonRuntime = createApiRuntime(environment);
  }
  return singletonRuntime;
}

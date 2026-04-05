import { createReadStream, statSync } from "node:fs";
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { join } from "node:path";
import { resolveBoxEnvironment } from "@qreata-box/config";
import type {
  ChaptersResponse,
  CreateVideoCommentRequest,
  CreateCustomDocumentRequest,
  CreateFolderRequest,
  CreateScenarioRequest,
  CreateTagRequest,
  CreateVideoRequest,
  DashboardStats,
  DeleteVideoResponse,
  DocumentsResponse,
  ExtensionBridgeExchangeRequest,
  ExtensionBridgeSessionRequest,
  ExtensionUploadCompleteRequest,
  ExtensionUploadInitRequest,
  GenerateContentRequest,
  GenerateTranscriptResponse,
  ForgotPasswordRequest,
  PublicVideoResponse,
  RecordViewRequest,
  ResetPasswordRequest,
  ResetPasswordResponse,
  RenderJobResponse,
  RenderVideoRequest,
  LoginRequest,
  RegisterRequest,
  SaveVideoEditStateRequest,
  ScenariosResponse,
  SessionResponse,
  StreamChunkEvent,
  StreamDoneEvent,
  StreamErrorEvent,
  StreamStartEvent,
  TranscriptResponse,
  UpdateDocumentRequest,
  UpdateScenarioRequest,
  UpdateVideoRequest,
  VideoCommentsResponse,
  VideoEditStateResponse,
  VideoFoldersResponse,
  VideoListResponse,
  VideoResponse,
  VideoTagsResponse,
  VideoViewersResponse,
  ViewStatsResponse
} from "@qreata-box/contracts";
import {
  clearCookie,
  getAccessToken,
  handleError,
  readBuffer,
  readJson,
  setCookie,
  setCorsHeaders,
  writeJson
} from "./http.js";
import { getApiRuntime } from "./runtime.js";

const environment = resolveBoxEnvironment();
const runtime = getApiRuntime(environment);

function writeSse(response: ServerResponse, event: StreamStartEvent | StreamChunkEvent | StreamDoneEvent | StreamErrorEvent) {
  response.write(`data: ${JSON.stringify(event)}\n\n`);
}

function requireAccessToken(accessToken: string | null): string {
  if (!accessToken) {
    throw new Error("UNAUTHORIZED");
  }

  return accessToken;
}

async function streamVideo(
  request: IncomingMessage,
  response: ServerResponse,
  resolved: { video: { mimeType: string | null | undefined }; absolutePath: string; size: number }
) {
  const range = request.headers.range;

  response.setHeader("Content-Type", resolved.video.mimeType || "application/octet-stream");
  response.setHeader("Accept-Ranges", "bytes");
  response.setHeader("Cache-Control", "private, max-age=0");

  if (!range) {
    response.statusCode = 200;
    response.setHeader("Content-Length", resolved.size);
    if (request.method === "HEAD") {
      response.end();
      return;
    }
    createReadStream(resolved.absolutePath).pipe(response);
    return;
  }

  const [rawStart, rawEnd] = range.replace("bytes=", "").split("-");
  const start = Number(rawStart);
  const end = rawEnd ? Number(rawEnd) : resolved.size - 1;

  if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || end >= resolved.size || start > end) {
    response.statusCode = 416;
    response.setHeader("Content-Range", `bytes */${resolved.size}`);
    response.end();
    return;
  }

  response.statusCode = 206;
  response.setHeader("Content-Range", `bytes ${start}-${end}/${resolved.size}`);
  response.setHeader("Content-Length", end - start + 1);
  if (request.method === "HEAD") {
    response.end();
    return;
  }
  createReadStream(resolved.absolutePath, { start, end }).pipe(response);
}

async function handleRequest(request: IncomingMessage, response: ServerResponse) {
  setCorsHeaders(request, response, environment.corsAllowedOrigins);

  if (request.method === "OPTIONS") {
    response.statusCode = 204;
    response.end();
    return;
  }

  const url = new URL(request.url ?? "/", environment.apiUrl);
  const path = url.pathname;
  const method = request.method ?? "GET";
  const accessToken = getAccessToken(request, environment.sessionCookieName);

  try {
    if (method === "GET" && path === "/healthz") {
      writeJson(response, 200, { ok: true, service: "qreata-box-api" });
      return;
    }

    if (method === "GET" && path === "/api/extension/download") {
      const zipPath = "/app/extension/qreata-box-extension.zip";
      try {
        const stat = statSync(zipPath);
        response.statusCode = 200;
        response.setHeader("Content-Type", "application/zip");
        response.setHeader("Content-Disposition", "attachment; filename=\"qreata-box-extension.zip\"");
        response.setHeader("Content-Length", stat.size);
        createReadStream(zipPath).pipe(response);
      } catch {
        writeJson(response, 404, { error: "Extension ZIP not found. Rebuild the API container.", code: "NOT_FOUND" });
      }
      return;
    }

    if (method === "POST" && path === "/api/system/background/run") {
      const workerToken = request.headers["x-qreata-worker-token"];
      const normalizedToken = Array.isArray(workerToken) ? workerToken[0] : workerToken;
      if (!normalizedToken || normalizedToken !== environment.workerToken) {
        writeJson(response, 403, { error: "Worker token is invalid.", code: "FORBIDDEN" });
        return;
      }

      writeJson(response, 200, await runtime.runBackgroundCycle({ maxRenderJobs: 2, maxTranscriptJobs: 2, maxChapterJobs: 2 }));
      return;
    }

    if (method === "POST" && path === "/api/auth/register") {
      const session = await runtime.context.register(await readJson<RegisterRequest>(request));
      setCookie(response, {
        name: environment.sessionCookieName,
        value: session.accessToken,
        maxAgeSeconds: environment.accessTokenTtlSeconds,
        secure: environment.nodeEnv === "production"
      });
      writeJson(response, 201, { session });
      return;
    }

    if (method === "POST" && path === "/api/auth/login") {
      const session = await runtime.context.login(await readJson<LoginRequest>(request));
      setCookie(response, {
        name: environment.sessionCookieName,
        value: session.accessToken,
        maxAgeSeconds: environment.accessTokenTtlSeconds,
        secure: environment.nodeEnv === "production"
      });
      writeJson(response, 200, { session });
      return;
    }

    if (method === "POST" && path === "/api/auth/forgot-password") {
      const payload = await readJson<ForgotPasswordRequest>(request);
      if (!payload.email?.trim()) {
        writeJson(response, 400, { error: "Email is required.", code: "INVALID_INPUT" });
        return;
      }

      const body = await runtime.requestPasswordReset(payload);
      writeJson(response, 200, body);
      return;
    }

    if (method === "POST" && path === "/api/auth/reset-password") {
      const body: ResetPasswordResponse = await runtime.resetPassword(await readJson<ResetPasswordRequest>(request));
      writeJson(response, 200, body);
      return;
    }

    if (method === "GET" && path === "/api/auth/session") {
      const session = await runtime.getSessionFromAccessToken(accessToken);
      const role = session ? await runtime.getUserRole(session.user.id) : null;
      writeJson(response, 200, { authenticated: !!session, session, role });
      return;
    }

    if (method === "POST" && path === "/api/auth/logout") {
      if (accessToken) {
        await runtime.context.logout(accessToken);
      }
      clearCookie(response, environment.sessionCookieName);
      writeJson(response, 200, { success: true });
      return;
    }

    if (method === "POST" && path === "/api/extension/auth/session") {
      writeJson(response, 200, await runtime.context.createExtensionBridgeCode(await readJson<ExtensionBridgeSessionRequest>(request)));
      return;
    }

    if (method === "POST" && path === "/api/extension/auth/exchange") {
      const session = await runtime.context.exchangeExtensionBridgeCode((await readJson<ExtensionBridgeExchangeRequest>(request)).code);
      setCookie(response, {
        name: environment.sessionCookieName,
        value: session.accessToken,
        maxAgeSeconds: environment.accessTokenTtlSeconds,
        secure: environment.nodeEnv === "production"
      });
      writeJson(response, 200, { session });
      return;
    }

    if (method === "GET" && path === "/api/extension/config") {
      writeJson(response, 200, runtime.context.extensionConfig);
      return;
    }

    if (method === "GET" && path === "/api/extension/limits") {
      writeJson(response, 200, await runtime.context.getExtensionLimits(requireAccessToken(accessToken)));
      return;
    }

    if (method === "GET" && path === "/api/ai/scenarios") {
      const body: ScenariosResponse = { scenarios: await runtime.listScenarios(accessToken) };
      writeJson(response, 200, body);
      return;
    }

    if (method === "POST" && path === "/api/ai/scenarios") {
      writeJson(response, 201, { scenario: await runtime.createScenario(requireAccessToken(accessToken), await readJson<CreateScenarioRequest>(request)) });
      return;
    }

    if (method === "GET" && path === "/api/ai/documents") {
      const videoId = url.searchParams.get("videoId") ?? undefined;
      const body: DocumentsResponse = { documents: await runtime.listDocuments(requireAccessToken(accessToken), videoId) };
      writeJson(response, 200, body);
      return;
    }

    if (method === "POST" && path === "/api/ai/documents") {
      writeJson(
        response,
        201,
        { document: await runtime.createCustomDocument(requireAccessToken(accessToken), await readJson<CreateCustomDocumentRequest>(request)) }
      );
      return;
    }

    if (method === "POST" && path === "/api/ai/generate") {
      response.statusCode = 200;
      response.setHeader("Content-Type", "text/event-stream; charset=utf-8");
      response.setHeader("Cache-Control", "no-cache, no-transform");
      response.setHeader("Connection", "keep-alive");

      try {
        const token = requireAccessToken(accessToken);
        const input = await readJson<GenerateContentRequest>(request);
        const scenarios = await runtime.listScenarios(token);
        const selectedScenario = scenarios.find((item) => item.id === input.scenarioId);
        writeSse(response, { type: "start", scenarioName: selectedScenario?.name ?? "Генерация документа", model: selectedScenario?.modelId ?? "unknown" });

        const result = await runtime.streamGenerateDocument(token, input);
        for (const chunk of result.chunks) {
          writeSse(response, { type: "chunk", content: chunk });
        }
        writeSse(response, { type: "done", document: result.document });
      } catch (error) {
        const message = error instanceof Error ? error.message : "Generation failed";
        writeSse(response, { type: "error", error: message });
      }
      response.end();
      return;
    }

    if (method === "GET" && path === "/api/videos") {
      const items = await runtime.context.listVideos(requireAccessToken(accessToken));
      const body: VideoListResponse = { items, total: items.length };
      writeJson(response, 200, body);
      return;
    }

    if (method === "POST" && path === "/api/videos") {
      const video = await runtime.context.createVideo(requireAccessToken(accessToken), await readJson<CreateVideoRequest>(request));
      const body: VideoResponse = { video };
      writeJson(response, 201, body);
      return;
    }

    if (method === "GET" && path === "/api/video-folders") {
      const folders = await runtime.listFolders(requireAccessToken(accessToken));
      const body: VideoFoldersResponse = { folders };
      writeJson(response, 200, body);
      return;
    }

    if (method === "POST" && path === "/api/video-folders") {
      const folder = await runtime.createFolder(requireAccessToken(accessToken), await readJson<CreateFolderRequest>(request));
      writeJson(response, 201, { folder });
      return;
    }

    if (method === "GET" && path === "/api/video-tags") {
      const tags = await runtime.listTags(requireAccessToken(accessToken));
      const body: VideoTagsResponse = { tags };
      writeJson(response, 200, body);
      return;
    }

    if (method === "POST" && path === "/api/video-tags") {
      const tag = await runtime.createTag(requireAccessToken(accessToken), await readJson<CreateTagRequest>(request));
      writeJson(response, 201, { tag });
      return;
    }

    if (method === "GET" && path === "/api/extension/videos") {
      const items = await runtime.context.listVideos(requireAccessToken(accessToken));
      const body: VideoListResponse = { items, total: items.length };
      writeJson(response, 200, body);
      return;
    }

    if (method === "POST" && path === "/api/extension/uploads/init") {
      writeJson(
        response,
        201,
        await runtime.initExtensionUpload(requireAccessToken(accessToken), await readJson<ExtensionUploadInitRequest>(request))
      );
      return;
    }

    const uploadPartMatch = path.match(/^\/api\/extension\/uploads\/([^/]+)\/part$/);
    if (uploadPartMatch && method === "PUT") {
      const partNumber = Number(url.searchParams.get("partNumber"));
      writeJson(
        response,
        200,
        await runtime.putExtensionUploadPart(
          requireAccessToken(accessToken),
          decodeURIComponent(uploadPartMatch[1]),
          partNumber,
          await readBuffer(request)
        )
      );
      return;
    }

    const uploadCompleteMatch = path.match(/^\/api\/extension\/uploads\/([^/]+)\/complete$/);
    if (uploadCompleteMatch && method === "POST") {
      writeJson(
        response,
        200,
        await runtime.completeExtensionUpload(
          requireAccessToken(accessToken),
          decodeURIComponent(uploadCompleteMatch[1]),
          await readJson<ExtensionUploadCompleteRequest>(request)
        )
      );
      return;
    }

    const videoThumbnailMatch = path.match(/^\/api\/videos\/([^/]+)\/thumbnail$/);
    if (videoThumbnailMatch && (method === "GET" || method === "HEAD")) {
      try {
        const resolved = await runtime.resolveVideoFile(decodeURIComponent(videoThumbnailMatch[1]), requireAccessToken(accessToken));
        const thumbPath = resolved.absolutePath.replace(/\.mp4$/, ".thumb.jpg");
        const thumbStat = statSync(thumbPath);
        response.statusCode = 200;
        response.setHeader("Content-Type", "image/jpeg");
        response.setHeader("Content-Length", thumbStat.size);
        response.setHeader("Cache-Control", "public, max-age=86400");
        if (method === "HEAD") { response.end(); return; }
        createReadStream(thumbPath).pipe(response);
      } catch {
        writeJson(response, 404, { error: "Thumbnail not found.", code: "NOT_FOUND" });
      }
      return;
    }

    const videoMatch = path.match(/^\/api\/videos\/([^/]+)$/);
    const videoEditStateMatch = path.match(/^\/api\/videos\/([^/]+)\/edit-state$/);
    const videoTranscriptMatch = path.match(/^\/api\/videos\/([^/]+)\/transcript$/);
    const videoChaptersMatch = path.match(/^\/api\/videos\/([^/]+)\/chapters$/);
    const videoStreamMatch = path.match(/^\/api\/videos\/([^/]+)\/stream$/);
    const extensionVideoMatch = path.match(/^\/api\/extension\/videos\/([^/]+)$/);
    const renderJobMatch = path.match(/^\/api\/videos\/render\/([^/]+)$/);
    const renderJobStreamMatch = path.match(/^\/api\/videos\/render\/([^/]+)\/stream$/);
    const scenarioMatch = path.match(/^\/api\/ai\/scenarios\/([^/]+)$/);
    const documentMatch = path.match(/^\/api\/ai\/documents\/([^/]+)$/);
    const videoCommentsMatch = path.match(/^\/api\/videos\/([^/]+)\/comments$/);

    if (path === "/api/videos/render" && method === "POST") {
      writeJson(response, 201, await runtime.createRenderJob(requireAccessToken(accessToken), await readJson<RenderVideoRequest>(request)));
      return;
    }

    if (renderJobMatch && method === "GET") {
      writeJson(response, 200, await runtime.getRenderJob(requireAccessToken(accessToken), decodeURIComponent(renderJobMatch[1])));
      return;
    }

    if (renderJobStreamMatch && (method === "GET" || method === "HEAD")) {
      const resolved = await runtime.resolveRenderOutput(decodeURIComponent(renderJobStreamMatch[1]), requireAccessToken(accessToken));
      await streamVideo(request, response, {
        video: { mimeType: resolved.mimeType },
        absolutePath: resolved.absolutePath,
        size: resolved.size
      });
      return;
    }

    if (videoStreamMatch && (method === "GET" || method === "HEAD")) {
      const resolved = await runtime.resolveVideoFile(decodeURIComponent(videoStreamMatch[1]), requireAccessToken(accessToken));
      await streamVideo(request, response, resolved);
      return;
    }

    const publicVideoMatch = path.match(/^\/api\/public\/videos\/([^/]+)$/);
    const publicVideoStreamMatch = path.match(/^\/api\/public\/videos\/([^/]+)\/stream$/);
    const publicVideoTranscriptMatch = path.match(/^\/api\/public\/videos\/([^/]+)\/transcript$/);
    const publicVideoChaptersMatch = path.match(/^\/api\/public\/videos\/([^/]+)\/chapters$/);
    const publicVideoDocumentsMatch = path.match(/^\/api\/public\/videos\/([^/]+)\/documents$/);

    if (publicVideoStreamMatch && (method === "GET" || method === "HEAD")) {
      const resolved = await runtime.resolvePublicVideoFile(decodeURIComponent(publicVideoStreamMatch[1]), accessToken);
      await streamVideo(request, response, resolved);
      return;
    }

    if (publicVideoMatch && method === "GET") {
      writeJson(response, 200, await runtime.getPublicVideo(decodeURIComponent(publicVideoMatch[1]), accessToken));
      return;
    }

    if (publicVideoTranscriptMatch && method === "GET") {
      const body: TranscriptResponse = await runtime.getPublicTranscript(decodeURIComponent(publicVideoTranscriptMatch[1]), accessToken);
      writeJson(response, 200, body);
      return;
    }

    if (publicVideoChaptersMatch && method === "GET") {
      const body: ChaptersResponse = { chapters: await runtime.listPublicChapters(decodeURIComponent(publicVideoChaptersMatch[1]), accessToken) };
      writeJson(response, 200, body);
      return;
    }

    if (publicVideoDocumentsMatch && method === "GET") {
      const body: DocumentsResponse = { documents: await runtime.listPublicDocuments(decodeURIComponent(publicVideoDocumentsMatch[1]), accessToken) };
      writeJson(response, 200, body);
      return;
    }

    if (path === "/api/views/record" && method === "POST") {
      writeJson(response, 200, await runtime.recordView(accessToken, await readJson<RecordViewRequest>(request)));
      return;
    }

    if (path === "/api/views/stats" && method === "GET") {
      const videoId = url.searchParams.get("videoId");
      if (!videoId) {
        writeJson(response, 400, { error: "videoId is required" });
        return;
      }

      const body: ViewStatsResponse = await runtime.getViewStats(requireAccessToken(accessToken), videoId);
      writeJson(response, 200, body);
      return;
    }

    if (path === "/api/views/viewers" && method === "GET") {
      const videoId = url.searchParams.get("videoId");
      if (!videoId) {
        writeJson(response, 400, { error: "videoId is required" });
        return;
      }

      const body: VideoViewersResponse = { viewers: await runtime.listViewers(requireAccessToken(accessToken), videoId) };
      writeJson(response, 200, body);
      return;
    }

    if (path === "/api/dashboard/stats" && method === "GET") {
      const period = Number(url.searchParams.get("period") ?? "30");
      writeJson(response, 200, await runtime.getDashboardStats(requireAccessToken(accessToken), period));
      return;
    }

    const entityVideoId = videoMatch?.[1] ?? extensionVideoMatch?.[1];
    if (entityVideoId && method === "GET") {
      writeJson(response, 200, { video: await runtime.context.getVideo(requireAccessToken(accessToken), decodeURIComponent(entityVideoId)) });
      return;
    }

    if (videoTranscriptMatch && method === "GET") {
      const body: TranscriptResponse = await runtime.getTranscript(requireAccessToken(accessToken), decodeURIComponent(videoTranscriptMatch[1]));
      writeJson(response, 200, body);
      return;
    }

    if (videoTranscriptMatch && method === "POST") {
      const body: GenerateTranscriptResponse = await runtime.generateTranscript(requireAccessToken(accessToken), decodeURIComponent(videoTranscriptMatch[1]));
      writeJson(response, 200, body);
      return;
    }

    if (videoChaptersMatch && method === "GET") {
      const body: ChaptersResponse = { chapters: await runtime.listChapters(requireAccessToken(accessToken), decodeURIComponent(videoChaptersMatch[1])) };
      writeJson(response, 200, body);
      return;
    }

    if (videoChaptersMatch && method === "POST") {
      writeJson(response, 200, await runtime.generateChapters(requireAccessToken(accessToken), decodeURIComponent(videoChaptersMatch[1])));
      return;
    }

    if (videoCommentsMatch && method === "GET") {
      const body: VideoCommentsResponse = { comments: await runtime.listComments(decodeURIComponent(videoCommentsMatch[1]), accessToken) };
      writeJson(response, 200, body);
      return;
    }

    if (videoCommentsMatch && method === "POST") {
      const comment = await runtime.createComment(
        accessToken,
        decodeURIComponent(videoCommentsMatch[1]),
        await readJson<CreateVideoCommentRequest>(request)
      );
      writeJson(response, 201, { comment });
      return;
    }

    if (videoMatch && method === "PATCH") {
      writeJson(
        response,
        200,
        { video: await runtime.context.updateVideo(requireAccessToken(accessToken), decodeURIComponent(videoMatch[1]), await readJson<UpdateVideoRequest>(request)) }
      );
      return;
    }

    if (videoMatch && method === "DELETE") {
      const id = decodeURIComponent(videoMatch[1]);
      await runtime.removeVideo(requireAccessToken(accessToken), id);
      const body: DeleteVideoResponse = { deleted: true, id };
      writeJson(response, 200, body);
      return;
    }

    if (scenarioMatch && method === "PUT") {
      writeJson(
        response,
        200,
        { scenario: await runtime.updateScenario(requireAccessToken(accessToken), decodeURIComponent(scenarioMatch[1]), await readJson<UpdateScenarioRequest>(request)) }
      );
      return;
    }

    if (scenarioMatch && method === "DELETE") {
      await runtime.deleteScenario(requireAccessToken(accessToken), decodeURIComponent(scenarioMatch[1]));
      writeJson(response, 200, { deleted: true, id: decodeURIComponent(scenarioMatch[1]) });
      return;
    }

    if (documentMatch && method === "PATCH") {
      writeJson(
        response,
        200,
        { document: await runtime.updateDocument(requireAccessToken(accessToken), decodeURIComponent(documentMatch[1]), await readJson<UpdateDocumentRequest>(request)) }
      );
      return;
    }

    if (documentMatch && method === "DELETE") {
      const id = decodeURIComponent(documentMatch[1]);
      await runtime.deleteDocument(requireAccessToken(accessToken), id);
      writeJson(response, 200, { deleted: true, id });
      return;
    }

    if (videoEditStateMatch && method === "GET") {
      const body: VideoEditStateResponse = {
        editState: await runtime.getEditState(requireAccessToken(accessToken), decodeURIComponent(videoEditStateMatch[1]))
      };
      writeJson(response, 200, body);
      return;
    }

    if (videoEditStateMatch && method === "PUT") {
      writeJson(
        response,
        200,
        {
          success: true,
          editState: await runtime.saveEditState(
            requireAccessToken(accessToken),
            decodeURIComponent(videoEditStateMatch[1]),
            await readJson<SaveVideoEditStateRequest>(request)
          )
        }
      );
      return;
    }

    if (videoEditStateMatch && method === "DELETE") {
      await runtime.clearEditState(requireAccessToken(accessToken), decodeURIComponent(videoEditStateMatch[1]));
      writeJson(response, 200, { success: true });
      return;
    }

    if (method === "GET" && path === "/api/settings/llm") {
      writeJson(response, 200, { settings: await runtime.getLlmSettings(requireAccessToken(accessToken)) });
      return;
    }

    if (method === "PUT" && path === "/api/settings/llm") {
      writeJson(response, 200, { settings: await runtime.updateLlmSettings(requireAccessToken(accessToken), await readJson(request)) });
      return;
    }

    if (method === "GET" && path === "/api/settings/llm/models") {
      writeJson(response, 200, await runtime.fetchLlmModels(requireAccessToken(accessToken)));
      return;
    }

    if (method === "GET" && path === "/api/settings/branding") {
      writeJson(response, 200, { settings: await runtime.getBrandingSettings(requireAccessToken(accessToken)) });
      return;
    }

    if (method === "PUT" && path === "/api/settings/branding") {
      writeJson(response, 200, { settings: await runtime.updateBrandingSettings(requireAccessToken(accessToken), await readJson(request)) });
      return;
    }

    if (method === "POST" && path === "/api/settings/branding/logo") {
      const buffer = await readBuffer(request);
      writeJson(response, 200, await runtime.uploadBrandingLogo(requireAccessToken(accessToken), buffer));
      return;
    }

    if (method === "GET" && path === "/api/branding") {
      writeJson(response, 200, await runtime.getPublicBranding());
      return;
    }

    if (method === "GET" && path === "/api/branding/logo") {
      try {
        const logoPath = join(environment.dataDir, "branding", "logo.png");
        const logoStat = statSync(logoPath);
        response.statusCode = 200;
        response.setHeader("Content-Type", "image/png");
        response.setHeader("Content-Length", logoStat.size);
        response.setHeader("Cache-Control", "public, max-age=3600");
        createReadStream(logoPath).pipe(response);
      } catch {
        writeJson(response, 404, { error: "Logo not found." });
      }
      return;
    }

    if (method === "GET" && path === "/api/settings/smtp") {
      writeJson(response, 200, { settings: await runtime.getSmtpSettings(requireAccessToken(accessToken)) });
      return;
    }

    if (method === "PUT" && path === "/api/settings/smtp") {
      writeJson(response, 200, { settings: await runtime.updateSmtpSettings(requireAccessToken(accessToken), await readJson(request)) });
      return;
    }

    if (method === "POST" && path === "/api/settings/smtp/test") {
      writeJson(response, 200, await runtime.testSmtp(requireAccessToken(accessToken)));
      return;
    }

    if (method === "GET" && path === "/api/employees") {
      writeJson(response, 200, { employees: await runtime.listEmployees(requireAccessToken(accessToken)) });
      return;
    }

    if (method === "POST" && path === "/api/employees/invite") {
      writeJson(response, 200, await runtime.inviteEmployee(requireAccessToken(accessToken), await readJson(request)));
      return;
    }

    const removeEmployeeMatch = path.match(/^\/api\/employees\/([^/]+)$/);
    if (removeEmployeeMatch && method === "DELETE") {
      writeJson(response, 200, await runtime.removeEmployee(requireAccessToken(accessToken), decodeURIComponent(removeEmployeeMatch[1])));
      return;
    }

    if (method === "POST" && path === "/api/auth/accept-invite") {
      const input = await readJson(request) as { token: string; password: string; displayName?: string };
      const result = await runtime.acceptInvite(input);
      setCookie(response, {
        name: environment.sessionCookieName,
        value: result.session.accessToken,
        maxAgeSeconds: environment.accessTokenTtlSeconds,
        secure: environment.nodeEnv === "production"
      });
      writeJson(response, 200, { session: result.session });
      return;
    }

    writeJson(response, 404, { error: `Route ${method} ${path} is not implemented yet.`, code: "NOT_FOUND" });
  } catch (error) {
    if (error instanceof Error && error.message === "UNAUTHORIZED") {
      writeJson(response, 401, { error: "Authentication required.", code: "UNAUTHORIZED" });
      return;
    }

    handleError(response, error);
  }
}

export function startApiServer() {
  const server = createServer((request, response) => {
    void handleRequest(request, response);
  });

  server.listen(environment.apiPort, () => {
    console.log(
      JSON.stringify(
        {
          service: "qreata-box-api",
          apiUrl: environment.apiUrl,
          port: environment.apiPort,
          dataDir: environment.dataDir
        },
        null,
        2
      )
    );
  });

  return server;
}

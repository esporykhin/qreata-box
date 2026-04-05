import type {
  AuthSession,
  AuthUser,
  CreateVideoRequest,
  SessionScope,
  UpdateVideoRequest,
  VideoListItem
} from "@qreata-box/contracts";
import { DomainError } from "./errors.js";
import { createMemoryFoundation } from "./memory.js";
import type { UserRecord } from "./entities.js";
import type { BoxContext, BoxFoundation } from "./ports.js";

const DEFAULT_ORGANIZATION_ID = "org_default";

function toPublicUser(user: Pick<UserRecord, "id" | "email" | "displayName" | "organizationId" | "isAnonymous" | "createdAt">): AuthUser {
  return {
    id: user.id,
    email: user.email,
    displayName: user.displayName,
    organizationId: user.organizationId,
    isAnonymous: user.isAnonymous,
    createdAt: user.createdAt
  };
}

function buildSessionView(user: AuthUser, session: {
  accessToken: string;
  refreshToken: string;
  expiresAt: string;
  refreshExpiresAt: string;
  scope: SessionScope;
}): AuthSession {
  return {
    accessToken: session.accessToken,
    refreshToken: session.refreshToken,
    expiresAt: session.expiresAt,
    refreshExpiresAt: session.refreshExpiresAt,
    scope: session.scope,
    user: toPublicUser(user)
  };
}

function ensurePasswordStrength(password: string) {
  if (password.trim().length < 8) {
    throw new DomainError("Password must contain at least 8 characters.", "WEAK_PASSWORD", 400);
  }
}

function sanitizeDisplayName(email: string, displayName?: string): string {
  if (displayName && displayName.trim()) {
    return displayName.trim();
  }

  return email.split("@")[0] || "Qreata User";
}

function ensureVideoReadable(video: VideoListItem, user: AuthUser) {
  if (video.organizationId !== user.organizationId) {
    throw new DomainError("Video not found.", "VIDEO_NOT_FOUND", 404);
  }
}

function ensureVideoOwnership(video: VideoListItem, user: AuthUser) {
  ensureVideoReadable(video, user);
  if (video.ownerUserId !== user.id) {
    throw new DomainError("Only the owner can modify this video.", "FORBIDDEN", 403);
  }
}

export function createBoxContextFromFoundation(
  foundation: BoxFoundation,
  input: { extensionConfig: BoxContext["extensionConfig"] }
): BoxContext {
  async function issueSession(user: AuthUser, scope: SessionScope): Promise<AuthSession> {
    const createdAt = foundation.clock.now();
    const expiresAt = new Date(createdAt.getTime() + 1000 * 60 * 60 * 8).toISOString();
    const refreshExpiresAt = new Date(createdAt.getTime() + 1000 * 60 * 60 * 24 * 30).toISOString();

    const session = await foundation.sessions.create({
      id: foundation.ids.id("session"),
      userId: user.id,
      scope,
      accessToken: foundation.ids.token("atk"),
      refreshToken: foundation.ids.token("rtk"),
      createdAt: createdAt.toISOString(),
      expiresAt,
      refreshExpiresAt,
      revokedAt: null
    });

    return buildSessionView(user, session);
  }

  async function resolveSession(accessToken: string): Promise<AuthSession | null> {
    const session = await foundation.sessions.findByAccessToken(accessToken);
    if (!session || session.revokedAt) {
      return null;
    }

    if (new Date(session.expiresAt) <= foundation.clock.now()) {
      return null;
    }

    const user = await foundation.users.findById(session.userId);
    if (!user) {
      return null;
    }

    return buildSessionView(user, session);
  }

  async function ensureUser(accessToken: string): Promise<AuthUser> {
    const session = await resolveSession(accessToken);
    if (!session) {
      throw new DomainError("Authentication required.", "UNAUTHORIZED", 401);
    }

    return session.user;
  }

  return {
    ...foundation,
    extensionConfig: input.extensionConfig,
    issueSession,
    resolveSession,
    ensureUser,
    async register(input) {
      const normalizedEmail = input.email.trim().toLowerCase();
      ensurePasswordStrength(input.password);

      const existing = await foundation.users.findByEmail(normalizedEmail);
      if (existing) {
        throw new DomainError("User with this email already exists.", "EMAIL_TAKEN", 409);
      }

      const user: UserRecord = {
        id: foundation.ids.id("user"),
        email: normalizedEmail,
        displayName: sanitizeDisplayName(normalizedEmail, input.displayName),
        organizationId: DEFAULT_ORGANIZATION_ID,
        isAnonymous: false,
        createdAt: foundation.clock.now().toISOString(),
        passwordHash: foundation.passwords.hash(input.password)
      };

      await foundation.users.create(user);
      return issueSession(user, input.scope ?? "web");
    },
    async login(input) {
      const normalizedEmail = input.email.trim().toLowerCase();
      const user = await foundation.users.findByEmail(normalizedEmail);

      if (!user || !foundation.passwords.verify(input.password, user.passwordHash)) {
        throw new DomainError("Invalid email or password.", "INVALID_CREDENTIALS", 401);
      }

      return issueSession(user, input.scope ?? "web");
    },
    async logout(accessToken) {
      await foundation.sessions.revoke(accessToken);
    },
    async createExtensionBridgeCode(input) {
      const session = await resolveSession(input.accessToken);
      if (!session || session.refreshToken !== input.refreshToken) {
        throw new DomainError("Extension session is invalid.", "INVALID_EXTENSION_SESSION", 401);
      }

      const expiresAt = new Date(
        foundation.clock.now().getTime() + 1000 * 60 * 5
      ).toISOString();
      const code = foundation.ids.token("extcode");

      await foundation.extensionCodes.save({
        code,
        accessToken: input.accessToken,
        refreshToken: input.refreshToken,
        expiresAt,
        consumedAt: null
      });

      return { code, expiresAt };
    },
    async exchangeExtensionBridgeCode(code) {
      const record = await foundation.extensionCodes.consume(code);
      if (!record) {
        throw new DomainError("Code is invalid or already used.", "INVALID_CODE", 401);
      }

      if (new Date(record.expiresAt) <= foundation.clock.now()) {
        throw new DomainError("Code has expired.", "CODE_EXPIRED", 401);
      }

      const session = await resolveSession(record.accessToken);
      if (!session || session.refreshToken !== record.refreshToken) {
        throw new DomainError("Session behind the code is no longer valid.", "INVALID_CODE_SESSION", 401);
      }

      return session;
    },
    async listVideos(accessToken) {
      const user = await ensureUser(accessToken);
      return foundation.videos.listByOwner(user.id);
    },
    async getVideo(accessToken, id) {
      const user = await ensureUser(accessToken);
      const video = await foundation.videos.findById(id);
      if (!video) {
        throw new DomainError("Video not found.", "VIDEO_NOT_FOUND", 404);
      }

      ensureVideoReadable(video, user);
      return video;
    },
    async createVideo(accessToken, input: CreateVideoRequest) {
      const user = await ensureUser(accessToken);
      const now = foundation.clock.now().toISOString();
      const title = input.title.trim();

      if (!title) {
        throw new DomainError("Video title is required.", "VIDEO_TITLE_REQUIRED", 400);
      }

      const created = await foundation.videos.create({
        id: foundation.ids.id("video"),
        title,
        originalFilename: input.originalFilename.trim() || input.storageKey,
        storageKey: input.storageKey.trim(),
        mimeType: input.mimeType.trim() || "video/webm",
        fileSizeBytes: Math.max(0, input.fileSizeBytes),
        durationSeconds: input.durationSeconds ?? null,
        status: "processing",
        source: input.source ?? "web",
        ownerUserId: user.id,
        organizationId: user.organizationId,
        folderId: null,
        folderName: null,
        tags: [],
        access: "authenticated",
        thumbnailUrl: null,
        playbackUrl: null,
        createdAt: now,
        updatedAt: now
      });

      return created;
    },
    async updateVideo(accessToken, id, patch: UpdateVideoRequest) {
      const user = await ensureUser(accessToken);
      const existing = await this.getVideo(accessToken, id);
      ensureVideoOwnership(existing, user);
      const updated = await foundation.videos.update(id, {
        ...patch,
        title: patch.title?.trim() || existing.title,
        updatedAt: foundation.clock.now().toISOString()
      });

      if (!updated) {
        throw new DomainError("Video not found.", "VIDEO_NOT_FOUND", 404);
      }

      return updated;
    },
    async deleteVideo(accessToken, id) {
      const user = await ensureUser(accessToken);
      const video = await this.getVideo(accessToken, id);
      ensureVideoOwnership(video, user);
      const deleted = await foundation.videos.delete(id);
      if (!deleted) {
        throw new DomainError("Video not found.", "VIDEO_NOT_FOUND", 404);
      }
    },
    async getExtensionLimits(accessToken) {
      const user = await ensureUser(accessToken);
      const videos = await foundation.videos.listByOwner(user.id);
      return foundation.limits.forUser(user, videos);
    }
  };
}

export function createBoxContext(extensionConfig: BoxContext["extensionConfig"]): BoxContext {
  const foundation = createMemoryFoundation(extensionConfig);
  return createBoxContextFromFoundation(foundation, { extensionConfig });
}

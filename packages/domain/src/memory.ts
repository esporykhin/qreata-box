import { randomBytes, randomUUID, scryptSync, timingSafeEqual } from "node:crypto";
import type { ExtensionConfigResponse, ExtensionLimitsResponse, VideoListItem } from "@qreata-box/contracts";
import type { ExtensionCodeRecord, SessionRecord, UserRecord, VideoRecord } from "./entities.js";
import type {
  Clock,
  ExtensionCodeRepository,
  IdGenerator,
  LimitsPolicy,
  PasswordHasher,
  SessionRepository,
  UserRepository,
  VideoRepository
} from "./ports.js";

class MemoryUserRepository implements UserRepository {
  private readonly users = new Map<string, UserRecord>();

  constructor(seed: UserRecord[] = []) {
    for (const user of seed) {
      this.users.set(user.id, user);
    }
  }

  async create(input: UserRecord): Promise<UserRecord> {
    this.users.set(input.id, input);
    return input;
  }

  async findById(id: string): Promise<UserRecord | null> {
    return this.users.get(id) ?? null;
  }

  async findByEmail(email: string): Promise<UserRecord | null> {
    const normalizedEmail = email.trim().toLowerCase();

    for (const user of this.users.values()) {
      if (user.email.toLowerCase() === normalizedEmail) {
        return user;
      }
    }

    return null;
  }
}

class MemorySessionRepository implements SessionRepository {
  private readonly sessions = new Map<string, SessionRecord>();

  constructor(seed: SessionRecord[] = []) {
    for (const session of seed) {
      this.sessions.set(session.accessToken, session);
    }
  }

  async create(input: SessionRecord): Promise<SessionRecord> {
    this.sessions.set(input.accessToken, input);
    return input;
  }

  async findByAccessToken(accessToken: string): Promise<SessionRecord | null> {
    return this.sessions.get(accessToken) ?? null;
  }

  async findByRefreshToken(refreshToken: string): Promise<SessionRecord | null> {
    for (const session of this.sessions.values()) {
      if (session.refreshToken === refreshToken) {
        return session;
      }
    }

    return null;
  }

  async revoke(accessToken: string): Promise<void> {
    const session = this.sessions.get(accessToken);
    if (!session) {
      return;
    }

    session.revokedAt = new Date().toISOString();
    this.sessions.set(accessToken, session);
  }
}

class MemoryExtensionCodeRepository implements ExtensionCodeRepository {
  private readonly codes = new Map<string, ExtensionCodeRecord>();

  async save(input: ExtensionCodeRecord): Promise<ExtensionCodeRecord> {
    this.codes.set(input.code, input);
    return input;
  }

  async consume(code: string): Promise<ExtensionCodeRecord | null> {
    const record = this.codes.get(code) ?? null;
    if (!record || record.consumedAt) {
      return null;
    }

    record.consumedAt = new Date().toISOString();
    this.codes.set(code, record);
    return record;
  }
}

class MemoryVideoRepository implements VideoRepository {
  private readonly videos = new Map<string, VideoRecord>();

  constructor(seed: VideoRecord[] = []) {
    for (const video of seed) {
      this.videos.set(video.id, video);
    }
  }

  async listByOwner(ownerUserId: string): Promise<VideoRecord[]> {
    return Array.from(this.videos.values())
      .filter((video) => video.ownerUserId === ownerUserId)
      .sort((left, right) => right.createdAt.localeCompare(left.createdAt));
  }

  async findById(id: string): Promise<VideoRecord | null> {
    return this.videos.get(id) ?? null;
  }

  async create(input: VideoRecord): Promise<VideoRecord> {
    this.videos.set(input.id, input);
    return input;
  }

  async update(id: string, patch: Partial<VideoRecord>): Promise<VideoRecord | null> {
    const current = this.videos.get(id);
    if (!current) {
      return null;
    }

    const next = {
      ...current,
      ...patch,
      tags: patch.tags ?? current.tags
    };

    this.videos.set(id, next);
    return next;
  }

  async delete(id: string): Promise<boolean> {
    return this.videos.delete(id);
  }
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

    const candidate = scryptSync(password, salt, 64);
    const expectedBuffer = Buffer.from(expected, "hex");
    return candidate.length === expectedBuffer.length && timingSafeEqual(candidate, expectedBuffer);
  }
}

class DefaultLimitsPolicy implements LimitsPolicy {
  forUser(user: { id: string; email: string; displayName: string }, videos: VideoListItem[]): ExtensionLimitsResponse {
    const storageUsedBytes = videos.reduce((sum, video) => sum + video.fileSizeBytes, 0);

    return {
      allowed: true,
      plan: {
        id: "self-hosted",
        name: "Self-hosted"
      },
      limits: {
        maxVideos: null,
        maxDurationSeconds: null,
        maxStorageBytes: null,
        maxQuality: "4k"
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

function createSeedUser(passwords: PasswordHasher): UserRecord {
  const createdAt = "2026-03-19T09:00:00.000Z";
  return {
    id: "user_demo",
    email: "demo@qreata.box",
    displayName: "Qreata Demo",
    organizationId: "org_demo",
    isAnonymous: false,
    createdAt,
    passwordHash: passwords.hash("demo12345")
  };
}

function createSeedVideos(user: UserRecord): VideoRecord[] {
  return [
    {
      id: "video_demo_1",
      title: "Обзор продукта",
      originalFilename: "product-walkthrough.webm",
      storageKey: `${user.id}/product-walkthrough.webm`,
      mimeType: "video/webm",
      fileSizeBytes: 18_200_321,
      durationSeconds: 186,
      status: "ready",
      source: "extension",
      ownerUserId: user.id,
      organizationId: user.organizationId,
      folderId: null,
      folderName: null,
      tags: ["демо", "онбординг"],
      thumbnailUrl: null,
      playbackUrl: `${user.id}/product-walkthrough.webm`,
      createdAt: "2026-03-18T13:00:00.000Z",
      updatedAt: "2026-03-18T13:10:00.000Z"
    },
    {
      id: "video_demo_2",
      title: "Квартальный синк",
      originalFilename: "quarterly-sync.mp4",
      storageKey: `${user.id}/quarterly-sync.mp4`,
      mimeType: "video/mp4",
      fileSizeBytes: 42_400_000,
      durationSeconds: 542,
      status: "processing",
      source: "web",
      ownerUserId: user.id,
      organizationId: user.organizationId,
      folderId: null,
      folderName: null,
      tags: ["команда"],
      thumbnailUrl: null,
      playbackUrl: null,
      createdAt: "2026-03-17T11:15:00.000Z",
      updatedAt: "2026-03-17T11:16:00.000Z"
    }
  ];
}

export function createMemoryFoundation(extensionConfig: ExtensionConfigResponse) {
  const clock = new SystemClock();
  const ids = new RandomIdGenerator();
  const passwords = new ScryptPasswordHasher();
  const seedUser = createSeedUser(passwords);

  return {
    users: new MemoryUserRepository([seedUser]),
    sessions: new MemorySessionRepository(),
    extensionCodes: new MemoryExtensionCodeRepository(),
    videos: new MemoryVideoRepository(createSeedVideos(seedUser)),
    clock,
    ids,
    passwords,
    limits: new DefaultLimitsPolicy()
  };
}

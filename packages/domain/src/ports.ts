import type {
  AuthSession,
  AuthUser,
  CreateVideoRequest,
  ExtensionConfigResponse,
  ExtensionLimitsResponse,
  SessionScope,
  UpdateVideoRequest,
  VideoListItem
} from "@qreata-box/contracts";
import type { ExtensionCodeRecord, SessionRecord, UserRecord, VideoRecord } from "./entities.js";

export interface UserRepository {
  create(input: UserRecord): Promise<UserRecord>;
  findById(id: string): Promise<UserRecord | null>;
  findByEmail(email: string): Promise<UserRecord | null>;
}

export interface SessionRepository {
  create(input: SessionRecord): Promise<SessionRecord>;
  findByAccessToken(accessToken: string): Promise<SessionRecord | null>;
  findByRefreshToken(refreshToken: string): Promise<SessionRecord | null>;
  revoke(accessToken: string): Promise<void>;
}

export interface ExtensionCodeRepository {
  save(input: ExtensionCodeRecord): Promise<ExtensionCodeRecord>;
  consume(code: string): Promise<ExtensionCodeRecord | null>;
}

export interface VideoRepository {
  listByOwner(ownerUserId: string): Promise<VideoRecord[]>;
  findById(id: string): Promise<VideoRecord | null>;
  create(input: VideoRecord): Promise<VideoRecord>;
  update(id: string, patch: UpdateVideoRequest & Partial<VideoRecord>): Promise<VideoRecord | null>;
  delete(id: string): Promise<boolean>;
}

export interface Clock {
  now(): Date;
}

export interface IdGenerator {
  id(prefix: string): string;
  token(prefix: string): string;
}

export interface PasswordHasher {
  hash(password: string): string;
  verify(password: string, hash: string): boolean;
}

export interface LimitsPolicy {
  forUser(user: AuthUser, videos: VideoListItem[]): ExtensionLimitsResponse;
}

export interface BoxFoundation {
  users: UserRepository;
  sessions: SessionRepository;
  extensionCodes: ExtensionCodeRepository;
  videos: VideoRepository;
  clock: Clock;
  ids: IdGenerator;
  passwords: PasswordHasher;
  limits: LimitsPolicy;
}

export interface BoxContext extends BoxFoundation {
  extensionConfig: ExtensionConfigResponse;
  issueSession(user: AuthUser, scope: SessionScope): Promise<AuthSession>;
  resolveSession(accessToken: string): Promise<AuthSession | null>;
  ensureUser(accessToken: string): Promise<AuthUser>;
  register(input: {
    email: string;
    password: string;
    displayName?: string;
    scope?: SessionScope;
  }): Promise<AuthSession>;
  login(input: {
    email: string;
    password: string;
    scope?: SessionScope;
  }): Promise<AuthSession>;
  logout(accessToken: string): Promise<void>;
  createExtensionBridgeCode(input: {
    accessToken: string;
    refreshToken: string;
  }): Promise<{ code: string; expiresAt: string }>;
  exchangeExtensionBridgeCode(code: string): Promise<AuthSession>;
  listVideos(accessToken: string): Promise<VideoListItem[]>;
  getVideo(accessToken: string, id: string): Promise<VideoListItem>;
  createVideo(accessToken: string, input: CreateVideoRequest): Promise<VideoListItem>;
  updateVideo(accessToken: string, id: string, patch: UpdateVideoRequest): Promise<VideoListItem>;
  deleteVideo(accessToken: string, id: string): Promise<void>;
  getExtensionLimits(accessToken: string): Promise<ExtensionLimitsResponse>;
}

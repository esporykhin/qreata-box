import type { AuthUser, SessionScope, VideoListItem } from "@qreata-box/contracts";

export interface UserRecord extends AuthUser {
  passwordHash: string;
  role?: "admin" | "user";
  inviteToken?: string;
  inviteExpiresAt?: string;
}

export interface SessionRecord {
  id: string;
  userId: string;
  scope: SessionScope;
  accessToken: string;
  refreshToken: string;
  createdAt: string;
  expiresAt: string;
  refreshExpiresAt: string;
  revokedAt: string | null;
}

export interface ExtensionCodeRecord {
  code: string;
  accessToken: string;
  refreshToken: string;
  expiresAt: string;
  consumedAt: string | null;
}

export interface VideoRecord extends VideoListItem {}

import type { AuthSession, AuthUser } from "./auth.js";
import type { VideoListResponse, VideoResponse } from "./video.js";

export interface ExtensionBridgeSessionRequest {
  accessToken: string;
  refreshToken: string;
}

export interface ExtensionBridgeSessionResponse {
  code: string;
  expiresAt: string;
}

export interface ExtensionBridgeExchangeRequest {
  code: string;
}

export interface ExtensionBridgeExchangeResponse {
  session: AuthSession;
}

export interface ExtensionConfigResponse {
  productName: string;
  apiBaseUrl: string;
  webBaseUrl: string;
  extensionLoginPath: string;
  auth: {
    supportsPasswordAuth: boolean;
    supportsAnonymousAuth: boolean;
    handoffPath: string;
  };
  uploads: {
    strategy: "multipart-s3-compatible";
    maxPartSizeBytes: number;
  };
  compatibility: {
    minimumExtensionVersion: string;
    currentApiVersion: string;
  };
}

export interface ExtensionLimitsResponse {
  allowed: boolean;
  reason?: string;
  plan: {
    id: string;
    name: string;
  };
  limits: {
    maxVideos: number | null;
    maxDurationSeconds: number | null;
    maxStorageBytes: number | null;
    maxQuality: "720p" | "1080p" | "4k";
  };
  usage: {
    videosCount: number;
    storageUsedBytes: number;
    videosRemaining: number | null;
    storageRemainingBytes: number | null;
  };
  actor: Pick<AuthUser, "id" | "email" | "displayName">;
}

export interface ExtensionVideoListResponse extends VideoListResponse {}

export interface ExtensionVideoResponse extends VideoResponse {}

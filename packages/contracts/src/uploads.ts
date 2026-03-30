import type { VideoListItem } from "./video.js";

export interface ExtensionUploadInitRequest {
  title?: string;
  originalFilename: string;
  mimeType: string;
  fileSizeBytes: number;
  durationSeconds?: number | null;
  source?: "extension";
}

export interface ExtensionUploadInitResponse {
  uploadId: string;
  partSizeBytes: number;
  expiresAt: string;
  video: VideoListItem;
}

export interface ExtensionUploadPartResponse {
  uploadId: string;
  partNumber: number;
  receivedBytes: number;
  totalUploadedBytes: number;
}

export interface ExtensionUploadCompleteRequest {
  expectedPartCount?: number;
}

export interface ExtensionUploadCompleteResponse {
  uploadId: string;
  completed: true;
  video: VideoListItem;
}

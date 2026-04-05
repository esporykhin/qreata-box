export type VideoStatus = "uploading" | "processing" | "ready" | "failed";
export type VideoSource = "web" | "extension";
export type VideoAccess = "authenticated" | "public";

export interface VideoListItem {
  id: string;
  title: string;
  originalFilename: string;
  storageKey: string;
  mimeType: string;
  fileSizeBytes: number;
  durationSeconds: number | null;
  status: VideoStatus;
  source: VideoSource;
  ownerUserId: string;
  organizationId: string;
  folderId: string | null;
  folderName: string | null;
  tags: string[];
  access: VideoAccess;
  thumbnailUrl: string | null;
  playbackUrl: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface CreateVideoRequest {
  title: string;
  originalFilename: string;
  storageKey: string;
  mimeType: string;
  fileSizeBytes: number;
  durationSeconds?: number | null;
  source?: VideoSource;
}

export interface UpdateVideoRequest {
  title?: string;
  status?: VideoStatus;
  folderId?: string | null;
  folderName?: string | null;
  tags?: string[];
  access?: VideoAccess;
}

export interface VideoListResponse {
  items: VideoListItem[];
  total: number;
}

export interface VideoResponse {
  video: VideoListItem;
}

export interface DeleteVideoResponse {
  deleted: true;
  id: string;
}

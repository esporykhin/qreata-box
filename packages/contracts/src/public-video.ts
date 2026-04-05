import type { VideoListItem } from "./video.js";

export interface PublicVideoResponse {
  video: Pick<
    VideoListItem,
    | "id"
    | "title"
    | "originalFilename"
    | "mimeType"
    | "durationSeconds"
    | "status"
    | "thumbnailUrl"
    | "playbackUrl"
    | "access"
    | "createdAt"
  >;
}

export interface RecordViewRequest {
  videoId: string;
  viewerId?: string;
  anonymousId?: string;
  userAgent?: string;
}

export interface RecordViewResponse {
  recorded: boolean;
  reason?: "duplicate" | "owner";
}

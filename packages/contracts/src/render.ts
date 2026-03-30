import type { VideoBackgroundState, VideoEditSegment, VideoZoomRegion } from "./video-library.js";

export type RenderJobStatus = "pending" | "processing" | "completed" | "failed";

export interface RenderJob {
  id: string;
  videoId: string;
  userId: string;
  status: RenderJobStatus;
  progress: number;
  error: string | null;
  outputPlaybackUrl: string | null;
  createdAt: string;
  updatedAt: string;
  completedAt: string | null;
  config: {
    segments: VideoEditSegment[];
    zoomRegions: VideoZoomRegion[];
    background: VideoBackgroundState;
    videoPadding: number;
    videoBorderRadius: number;
  };
}

export interface RenderVideoRequest {
  videoId: string;
  segments: VideoEditSegment[];
  zoomRegions: VideoZoomRegion[];
  background: VideoBackgroundState;
  videoPadding: number;
  videoBorderRadius: number;
}

export interface RenderVideoResponse {
  success: boolean;
  jobId: string;
}

export interface RenderJobResponse {
  job: RenderJob;
}

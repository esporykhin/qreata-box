export interface ViewStats {
  totalViews: number;
  uniqueViewers: number;
  authenticatedViews: number;
  anonymousViews: number;
}

export interface ViewStatsResponse extends ViewStats {}

export interface VideoViewer {
  id: string;
  email: string | null;
  type: "authenticated" | "anonymous";
  viewedAt: string;
}

export interface VideoViewersResponse {
  viewers: VideoViewer[];
}

export interface VideoComment {
  id: string;
  videoId: string;
  userId: string | null;
  content: string;
  timestamp: number;
  createdAt: string;
  updatedAt: string;
  userEmail: string | null;
}

export interface VideoCommentsResponse {
  comments: VideoComment[];
}

export interface CreateVideoCommentRequest {
  content: string;
  timestamp: number;
}

export interface VideoFolder {
  id: string;
  name: string;
  parentId: string | null;
  createdAt: string;
}

export interface VideoTag {
  id: string;
  name: string;
  createdAt: string;
}

export interface VideoFoldersResponse {
  folders: VideoFolder[];
}

export interface VideoTagsResponse {
  tags: VideoTag[];
}

export interface CreateFolderRequest {
  name: string;
  parentId?: string | null;
}

export interface CreateTagRequest {
  name: string;
}

export interface VideoEditSegment {
  id: string;
  start: number;
  end: number;
}

export interface VideoZoomRegion {
  id: string;
  startTime: number;
  endTime: number;
  zoom: number;
  x: number;
  y: number;
  easeIn: number;
  easeOut: number;
}

export interface VideoBackgroundState {
  type: "solid" | "gradient" | "blur" | "image";
  color?: string;
  gradientFrom?: string;
  gradientTo?: string;
  gradientAngle?: number;
  blurAmount?: number;
  imageUrl?: string;
}

export interface VideoEditState {
  version?: number;
  segments: VideoEditSegment[];
  zoomRegions: VideoZoomRegion[];
  background: VideoBackgroundState;
  videoPadding: number;
  videoBorderRadius: number;
  updatedAt: string;
}

export interface VideoEditStateResponse {
  editState: VideoEditState | null;
}

export interface SaveVideoEditStateRequest {
  version?: number;
  segments?: VideoEditSegment[];
  zoomRegions?: VideoZoomRegion[];
  background?: VideoBackgroundState;
  videoPadding?: number;
  videoBorderRadius?: number;
}

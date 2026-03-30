export type TranscriptStatus = "pending" | "processing" | "completed" | "error";

export interface TranscriptSegment {
  id: string;
  transcriptId: string;
  index: number;
  startTime: number;
  endTime: number;
  text: string;
  createdAt: string;
}

export interface Transcript {
  id: string;
  videoId: string;
  language: string;
  status: TranscriptStatus;
  errorMessage: string | null;
  createdAt: string;
  updatedAt: string;
  segments: TranscriptSegment[];
}

export interface TranscriptResponse {
  transcript: Transcript | null;
}

export interface GenerateTranscriptResponse {
  success: boolean;
  transcript: Transcript;
}

export interface VideoChapter {
  id: string;
  videoId: string;
  title: string;
  startTime: number;
  endTime: number;
  summary: string | null;
  index: number;
  createdAt: string;
  updatedAt: string;
}

export interface ChaptersResponse {
  chapters: VideoChapter[];
}

export interface GenerateChaptersResponse {
  success: boolean;
  chapters: VideoChapter[];
}

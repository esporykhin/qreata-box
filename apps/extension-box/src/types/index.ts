// Типы источников захвата
export type CaptureSource = 'tab' | 'window' | 'screen';

// Состояние записи
export type RecordingState = 'idle' | 'recording' | 'paused' | 'stopped';

// Настройки записи
export interface RecordingSettings {
  source: CaptureSource;
  enableMicrophone: boolean;
  enableCamera: boolean;
  cameraPosition: CameraPosition;
  audioQuality: 'low' | 'medium' | 'high';
  videoQuality: 'low' | 'medium' | 'high';
}

// Позиция камеры на экране
export type CameraPosition = 
  | 'bottom-left' 
  | 'bottom-right' 
  | 'top-left' 
  | 'top-right';

// Сообщения между компонентами расширения
export type MessageType = 
  | 'START_RECORDING'
  | 'STOP_RECORDING'
  | 'PAUSE_RECORDING'
  | 'RESUME_RECORDING'
  | 'GET_STATE'
  | 'STATE_UPDATE'
  | 'RECORDING_COMPLETE'
  | 'ERROR'
  | 'REQUEST_PERMISSIONS'
  | 'PERMISSIONS_GRANTED';

export interface ExtensionMessage {
  type: MessageType;
  payload?: unknown;
}

export interface StartRecordingPayload {
  settings: RecordingSettings;
  streamId?: string;
}

export interface StateUpdatePayload {
  state: RecordingState;
  duration?: number;
  settings?: RecordingSettings;
}

export interface RecordingCompletePayload {
  blob: Blob;
  duration: number;
  filename: string;
}

export interface ErrorPayload {
  code: string;
  message: string;
}

// Качество видео
export const VIDEO_QUALITY_MAP = {
  low: { width: 1280, height: 720, frameRate: 15 },
  medium: { width: 1920, height: 1080, frameRate: 30 },
  high: { width: 2560, height: 1440, frameRate: 60 }
} as const;

// Качество аудио
export const AUDIO_QUALITY_MAP = {
  low: { sampleRate: 22050, channelCount: 1 },
  medium: { sampleRate: 44100, channelCount: 2 },
  high: { sampleRate: 48000, channelCount: 2 }
} as const;

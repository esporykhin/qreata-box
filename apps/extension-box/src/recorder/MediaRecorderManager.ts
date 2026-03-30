import type { RecordingSettings } from '../types/index.js';
import { VIDEO_QUALITY_MAP, AUDIO_QUALITY_MAP } from '../types/index.js';

export class MediaRecorderManager {
  private mediaRecorder: MediaRecorder | null = null;
  private recordedChunks: Blob[] = [];
  private screenStream: MediaStream | null = null;
  private cameraStream: MediaStream | null = null;
  private microphoneStream: MediaStream | null = null;
  private combinedStream: MediaStream | null = null;
  private startTime: number = 0;
  private pausedTime: number = 0;

  async startRecording(
    streamId: string,
    settings: RecordingSettings
  ): Promise<void> {
    this.recordedChunks = [];
    
    // Получаем поток экрана/окна/вкладки
    this.screenStream = await this.getDisplayStream(streamId, settings);
    
    // Получаем поток с камеры если включено
    if (settings.enableCamera) {
      this.cameraStream = await this.requestCameraStream(settings);
    }
    
    // Получаем поток с микрофона если включено
    if (settings.enableMicrophone) {
      this.microphoneStream = await this.getMicrophoneStream(settings);
    }
    
    // Комбинируем потоки
    this.combinedStream = this.combineStreams(settings);
    
    // Создаём MediaRecorder
    const mimeType = this.getSupportedMimeType();
    this.mediaRecorder = new MediaRecorder(this.combinedStream, {
      mimeType,
      videoBitsPerSecond: this.getVideoBitrate(settings.videoQuality)
    });
    
    this.mediaRecorder.ondataavailable = (event) => {
      if (event.data.size > 0) {
        this.recordedChunks.push(event.data);
      }
    };
    
    this.startTime = Date.now();
    this.mediaRecorder.start(1000); // Записываем чанками по 1 секунде
  }

  private async getDisplayStream(
    streamId: string,
    settings: RecordingSettings
  ): Promise<MediaStream> {
    const quality = VIDEO_QUALITY_MAP[settings.videoQuality];
    
    return navigator.mediaDevices.getUserMedia({
      video: {
        // @ts-ignore - chromeMediaSourceId is Chrome-specific
        mandatory: {
          chromeMediaSource: 'desktop',
          chromeMediaSourceId: streamId,
          maxWidth: quality.width,
          maxHeight: quality.height,
          maxFrameRate: quality.frameRate
        }
      },
      audio: {
        // @ts-ignore
        mandatory: {
          chromeMediaSource: 'desktop',
          chromeMediaSourceId: streamId
        }
      }
    });
  }

  private async requestCameraStream(settings: RecordingSettings): Promise<MediaStream> {
    const quality = VIDEO_QUALITY_MAP[settings.videoQuality];
    
    return navigator.mediaDevices.getUserMedia({
      video: {
        width: { ideal: 320 },
        height: { ideal: 240 },
        frameRate: { ideal: quality.frameRate }
      },
      audio: false
    });
  }

  private async getMicrophoneStream(settings: RecordingSettings): Promise<MediaStream> {
    const audioQuality = AUDIO_QUALITY_MAP[settings.audioQuality];
    
    return navigator.mediaDevices.getUserMedia({
      audio: {
        sampleRate: audioQuality.sampleRate,
        channelCount: audioQuality.channelCount,
        echoCancellation: true,
        noiseSuppression: true
      },
      video: false
    });
  }


  private combineStreams(settings: RecordingSettings): MediaStream {
    const tracks: MediaStreamTrack[] = [];
    
    // Добавляем видео с экрана
    if (this.screenStream) {
      const videoTrack = this.screenStream.getVideoTracks()[0];
      if (videoTrack) tracks.push(videoTrack);
    }
    
    // Добавляем аудио с экрана
    if (this.screenStream) {
      const audioTrack = this.screenStream.getAudioTracks()[0];
      if (audioTrack) tracks.push(audioTrack);
    }
    
    // Добавляем аудио с микрофона
    if (this.microphoneStream && settings.enableMicrophone) {
      const micTrack = this.microphoneStream.getAudioTracks()[0];
      if (micTrack) tracks.push(micTrack);
    }
    
    return new MediaStream(tracks);
  }

  private getSupportedMimeType(): string {
    const types = [
      'video/webm;codecs=vp9,opus',
      'video/webm;codecs=vp8,opus',
      'video/webm',
      'video/mp4'
    ];
    
    for (const type of types) {
      if (MediaRecorder.isTypeSupported(type)) {
        return type;
      }
    }
    
    return 'video/webm';
  }

  private getVideoBitrate(quality: 'low' | 'medium' | 'high'): number {
    const bitrateMap = {
      low: 1_000_000,    // 1 Mbps
      medium: 2_500_000, // 2.5 Mbps
      high: 5_000_000    // 5 Mbps
    };
    return bitrateMap[quality];
  }

  pause(): void {
    if (this.mediaRecorder?.state === 'recording') {
      this.mediaRecorder.pause();
      this.pausedTime = Date.now();
    }
  }

  resume(): void {
    if (this.mediaRecorder?.state === 'paused') {
      this.mediaRecorder.resume();
      this.startTime += Date.now() - this.pausedTime;
    }
  }

  async stop(): Promise<{ blob: Blob; duration: number }> {
    return new Promise((resolve, reject) => {
      if (!this.mediaRecorder) {
        reject(new Error('No active recording'));
        return;
      }

      this.mediaRecorder.onstop = () => {
        const duration = Date.now() - this.startTime;
        const blob = new Blob(this.recordedChunks, { 
          type: this.mediaRecorder?.mimeType || 'video/webm' 
        });
        
        this.cleanup();
        resolve({ blob, duration });
      };

      this.mediaRecorder.stop();
    });
  }

  private cleanup(): void {
    // Останавливаем все треки
    this.screenStream?.getTracks().forEach(track => track.stop());
    this.cameraStream?.getTracks().forEach(track => track.stop());
    this.microphoneStream?.getTracks().forEach(track => track.stop());
    this.combinedStream?.getTracks().forEach(track => track.stop());
    
    this.screenStream = null;
    this.cameraStream = null;
    this.microphoneStream = null;
    this.combinedStream = null;
    this.mediaRecorder = null;
    this.recordedChunks = [];
  }

  getActiveCameraStream(): MediaStream | null {
    return this.cameraStream;
  }

  isRecording(): boolean {
    return this.mediaRecorder?.state === 'recording';
  }

  isPaused(): boolean {
    return this.mediaRecorder?.state === 'paused';
  }

  getDuration(): number {
    if (!this.startTime) return 0;
    return Date.now() - this.startTime;
  }
}

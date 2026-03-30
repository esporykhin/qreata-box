import { MediaRecorderManager } from './recorder/MediaRecorderManager.js';
import type { StartRecordingPayload, RecordingSettings } from './types/index.js';

const recorder = new MediaRecorderManager();

// Обработка сообщений от background script
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  // Проверяем что сообщение для offscreen
  if (message.target !== 'offscreen') {
    return false;
  }

  handleMessage(message)
    .then(sendResponse)
    .catch((error) => {
      sendResponse({ error: error.message });
      // Отправляем ошибку в background
      chrome.runtime.sendMessage({
        type: 'ERROR',
        payload: { code: 'RECORDING_ERROR', message: error.message }
      });
    });

  return true; // Асинхронный ответ
});

async function handleMessage(message: { type: string; payload?: unknown }): Promise<unknown> {
  switch (message.type) {
    case 'START_RECORDING': {
      const payload = message.payload as StartRecordingPayload;
      await recorder.startRecording(payload.streamId!, payload.settings);
      return { success: true };
    }

    case 'STOP_RECORDING': {
      const result = await recorder.stop();
      
      // Создаём URL для скачивания
      const url = URL.createObjectURL(result.blob);
      const filename = `recording-${Date.now()}.webm`;
      
      // Скачиваем файл
      const a = document.createElement('a');
      a.href = url;
      a.download = filename;
      a.click();
      
      // Очищаем URL
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      
      // Уведомляем background о завершении
      chrome.runtime.sendMessage({
        type: 'RECORDING_COMPLETE',
        payload: { duration: result.duration, filename }
      });
      
      return { success: true, duration: result.duration };
    }

    case 'PAUSE_RECORDING': {
      recorder.pause();
      return { success: true };
    }

    case 'RESUME_RECORDING': {
      recorder.resume();
      return { success: true };
    }

    case 'GET_CAMERA_STREAM': {
      return { stream: recorder.getActiveCameraStream() };
    }

    default:
      return { error: 'Unknown message type' };
  }
}

console.log('Offscreen document ready');

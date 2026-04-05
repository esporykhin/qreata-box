// Страница захвата - запрашивает разрешение и ведёт запись
// Разрешение сохраняется для chrome-extension:// origin

console.log('[Capture] Script loaded');

const params = new URLSearchParams(window.location.search);
const sourceTabId = parseInt(params.get('tabId')) || 0;
const DEFAULT_SETTINGS = {
  source: 'screen',
  quality: '1080',
  enableMic: true,
  enableCamera: false,
  startDelay: 0
};

let parsedSettings = {};
try {
  parsedSettings = JSON.parse(params.get('settings') || '{}');
} catch (err) {
  console.error('[Capture] Failed to parse settings from URL:', err);
}

const settings = { ...DEFAULT_SETTINGS, ...parsedSettings };

console.log('[Capture] Settings:', settings);
console.log('[Capture] Source tab ID:', sourceTabId);

let mediaRecorder = null;
let recordedChunks = [];
let startTime = 0;
let screenStream = null;
let micStream = null;
let cameraStream = null;
let combinedStream = null;
let audioContext = null;
let timerInterval = null;
let cancelledRecording = false; // Флаг отмены записи
let captureReady = false; // Флаг что захват готов к записи

const MAX_UPLOAD_ATTEMPTS = 4;
const UPLOAD_TIMEOUT_MS = 120000;
const UPLOAD_CHUNK_SIZE = 6 * 1024 * 1024;
const TUS_VERSION = '1.0.0';
const TUS_UPLOAD_KEY_PREFIX = 'sr_tus_upload_url:';

function sleep(ms) {
  return new Promise(resolve => setTimeout(resolve, ms));
}

function cleanupCaptureResources() {
  [screenStream, micStream, cameraStream, combinedStream].forEach(stream => {
    if (stream) {
      stream.getTracks().forEach(track => track.stop());
    }
  });

  screenStream = null;
  micStream = null;
  cameraStream = null;
  combinedStream = null;

  if (audioContext) {
    audioContext.close().catch(() => {});
    audioContext = null;
  }
}

function notifyPauseState(isPausedNow) {
  chrome.runtime.sendMessage(
    { type: 'CAPTURE_PAUSE_STATE', isPaused: isPausedNow },
    () => void chrome.runtime.lastError
  );
}

function createHttpError(message, status, code) {
  const err = new Error(message);
  if (status !== undefined && status !== null) {
    err.status = status;
  }
  if (code) {
    err.code = code;
  }
  return err;
}

function markErrorCode(err, code) {
  if (err && typeof err === 'object') {
    if (!err.code) {
      err.code = code;
    }
    return err;
  }
  return createHttpError(String(err || 'Unknown error'), undefined, code);
}

async function fetchWithTimeout(url, options, timeoutMs) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), timeoutMs);

  try {
    return await fetch(url, {
      ...options,
      signal: controller.signal
    });
  } finally {
    clearTimeout(timeout);
  }
}

function isRetryableUploadStatus(status) {
  return status === 401 || status === 408 || status === 409 || status === 425 || status === 429 || status >= 500;
}

function isRetryableUploadError(err) {
  if (!err) return false;
  if (err.name === 'AbortError') return true;
  if (isRetryableUploadStatus(err.status)) return true;
  if (err.code === 'auth_data') return true;
  const message = String(err.message || '').toLowerCase();
  return message.includes('failed to fetch') || message.includes('network') || message.includes('timeout');
}

function shouldResetTusSession(err) {
  if (err?.code !== 'tus_head' && err?.code !== 'tus_patch') {
    return false;
  }
  return err.status === 404 || err.status === 409 || err.status === 410 || err.status === 412;
}

function shouldFallbackToSingleRequest(err) {
  if (err?.code === 'tus_create') {
    return err.status === 404 || err.status === 405 || err.status === 501;
  }

  if (err?.code === 'tus_head' || err?.code === 'tus_patch') {
    const message = String(err.message || '').toLowerCase();
    return (
      err.name === 'AbortError' ||
      message.includes('failed to fetch') ||
      message.includes('network') ||
      message.includes('connection')
    );
  }

  return false;
}

function buildTusUploadKey(filePath) {
  return `${TUS_UPLOAD_KEY_PREFIX}${filePath}`;
}

function encodeMetadataValue(value) {
  const bytes = new TextEncoder().encode(String(value));
  let binary = '';
  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary);
}

function buildTusMetadata(filePath, contentType) {
  return [
    `bucketName ${encodeMetadataValue('videos')}`,
    `objectName ${encodeMetadataValue(filePath)}`,
    `contentType ${encodeMetadataValue(contentType || 'video/webm')}`,
    `cacheControl ${encodeMetadataValue('3600')}`
  ].join(',');
}

async function readStoredTusUploadUrl(uploadKey) {
  const stored = await chrome.storage.local.get(uploadKey);
  return stored[uploadKey] || null;
}

async function storeTusUploadUrl(uploadKey, uploadUrl) {
  await chrome.storage.local.set({ [uploadKey]: uploadUrl });
}

async function clearTusUploadUrl(uploadKey) {
  await chrome.storage.local.remove(uploadKey);
}

function parseUploadOffset(headers) {
  const offsetHeader = headers.get('upload-offset');
  const parsedOffset = offsetHeader ? Number(offsetHeader) : NaN;
  if (!Number.isFinite(parsedOffset) || parsedOffset < 0) {
    throw new Error('Invalid upload offset response');
  }
  return parsedOffset;
}

function normalizeTusUploadUrl(uploadUrl, supabaseUrl) {
  try {
    const parsedUploadUrl = new URL(uploadUrl);
    const parsedBaseUrl = new URL(supabaseUrl);

    // Supabase иногда возвращает location с internal port (:8000).
    // Перепривязываем origin к публичному API origin.
    if (
      parsedUploadUrl.hostname === parsedBaseUrl.hostname &&
      parsedUploadUrl.origin !== parsedBaseUrl.origin
    ) {
      parsedUploadUrl.protocol = parsedBaseUrl.protocol;
      parsedUploadUrl.port = parsedBaseUrl.port;
      return parsedUploadUrl.toString();
    }

    return parsedUploadUrl.toString();
  } catch (err) {
    return uploadUrl;
  }
}

async function createTusUpload(authData, filePath, blob) {
  const endpoint = `${authData.supabaseUrl}/storage/v1/upload/resumable`;
  let response;
  try {
    response = await fetchWithTimeout(endpoint, {
      method: 'POST',
      headers: {
        'apikey': authData.anonKey,
        'Authorization': `Bearer ${authData.accessToken}`,
        'Tus-Resumable': TUS_VERSION,
        'Upload-Length': String(blob.size),
        'Upload-Metadata': buildTusMetadata(filePath, blob.type),
        'x-upsert': 'true'
      }
    }, UPLOAD_TIMEOUT_MS);
  } catch (err) {
    throw markErrorCode(err, 'tus_create');
  }

  if (!response.ok) {
    throw createHttpError(`TUS create failed: HTTP ${response.status}`, response.status, 'tus_create');
  }

  const location = response.headers.get('location');
  if (!location) {
    throw new Error('TUS endpoint did not return upload location');
  }

  return normalizeTusUploadUrl(new URL(location, endpoint).toString(), authData.supabaseUrl);
}

async function headTusUpload(authData, uploadUrl) {
  let response;
  try {
    response = await fetchWithTimeout(uploadUrl, {
      method: 'HEAD',
      headers: {
        'apikey': authData.anonKey,
        'Authorization': `Bearer ${authData.accessToken}`,
        'Tus-Resumable': TUS_VERSION
      }
    }, UPLOAD_TIMEOUT_MS);
  } catch (err) {
    throw markErrorCode(err, 'tus_head');
  }

  if (!response.ok) {
    throw createHttpError(`TUS HEAD failed: HTTP ${response.status}`, response.status, 'tus_head');
  }

  return parseUploadOffset(response.headers);
}

async function patchTusChunk(authData, uploadUrl, chunk, offset) {
  let response;
  try {
    response = await fetchWithTimeout(uploadUrl, {
      method: 'PATCH',
      headers: {
        'apikey': authData.anonKey,
        'Authorization': `Bearer ${authData.accessToken}`,
        'Tus-Resumable': TUS_VERSION,
        'Content-Type': 'application/offset+octet-stream',
        'Upload-Offset': String(offset)
      },
      body: chunk
    }, UPLOAD_TIMEOUT_MS);
  } catch (err) {
    throw markErrorCode(err, 'tus_patch');
  }

  if (!response.ok) {
    throw createHttpError(`TUS PATCH failed: HTTP ${response.status}`, response.status, 'tus_patch');
  }

  return parseUploadOffset(response.headers);
}

async function uploadBlobTus(authData, filePath, blob, uploadKey) {
  let uploadUrl = await readStoredTusUploadUrl(uploadKey);
  if (!uploadUrl) {
    uploadUrl = await createTusUpload(authData, filePath, blob);
    await storeTusUploadUrl(uploadKey, uploadUrl);
  } else {
    const normalizedUploadUrl = normalizeTusUploadUrl(uploadUrl, authData.supabaseUrl);
    if (normalizedUploadUrl !== uploadUrl) {
      uploadUrl = normalizedUploadUrl;
      await storeTusUploadUrl(uploadKey, uploadUrl);
    }
  }

  let offset = await headTusUpload(authData, uploadUrl);
  while (offset < blob.size) {
    const chunk = blob.slice(offset, offset + UPLOAD_CHUNK_SIZE);
    offset = await patchTusChunk(authData, uploadUrl, chunk, offset);
  }

  await clearTusUploadUrl(uploadKey);
}

async function uploadBlobSingleRequest(authData, filePath, blob) {
  const uploadUrl = `${authData.supabaseUrl}/storage/v1/object/videos/${filePath}`;
  const uploadResponse = await fetchWithTimeout(uploadUrl, {
    method: 'POST',
    headers: {
      'apikey': authData.anonKey,
      'Authorization': `Bearer ${authData.accessToken}`,
      'Content-Type': blob.type || 'video/webm'
    },
    body: blob
  }, UPLOAD_TIMEOUT_MS);

  if (!uploadResponse.ok) {
    throw createHttpError(`Upload failed: HTTP ${uploadResponse.status}`, uploadResponse.status, 'single_upload');
  }
}

async function readBoxJson(response, code) {
  const payload = await response.json().catch(() => ({}));

  if (!response.ok) {
    const message = typeof payload?.error === 'string'
      ? payload.error
      : typeof payload?.message === 'string'
        ? payload.message
        : `HTTP ${response.status}`;
    throw createHttpError(message, response.status, code);
  }

  return payload;
}

async function getBoxAuthData() {
  const authData = await chrome.runtime.sendMessage({
    type: 'GET_UPLOAD_AUTH',
    forceRefresh: true
  });

  if (!authData?.success || !authData?.accessToken || !authData?.apiBaseUrl) {
    throw createHttpError(authData?.error || 'Не удалось получить авторизацию box', 401, 'box_auth');
  }

  return authData;
}

async function uploadVideoToBox(blob, originalFilename, durationSeconds) {
  const authData = await getBoxAuthData();
  const initResponse = await fetchWithTimeout(`${authData.apiBaseUrl}/api/extension/uploads/init`, {
    method: 'POST',
    headers: {
      'Authorization': `Bearer ${authData.accessToken}`,
      'Content-Type': 'application/json'
    },
    body: JSON.stringify({
      title: originalFilename.replace(/\.[^/.]+$/, ''),
      originalFilename,
      mimeType: blob.type || 'video/webm',
      fileSizeBytes: blob.size,
      durationSeconds: durationSeconds ?? null,
      source: 'extension'
    })
  }, UPLOAD_TIMEOUT_MS);

  const uploadSession = await readBoxJson(initResponse, 'box_upload_init');
  const totalParts = Math.max(1, Math.ceil(blob.size / uploadSession.partSizeBytes));

  for (let index = 0; index < totalParts; index += 1) {
    const partNumber = index + 1;
    const chunk = blob.slice(index * uploadSession.partSizeBytes, Math.min(blob.size, (index + 1) * uploadSession.partSizeBytes));
    const partResponse = await fetchWithTimeout(
      `${authData.apiBaseUrl}/api/extension/uploads/${uploadSession.uploadId}/part?partNumber=${partNumber}`,
      {
        method: 'PUT',
        headers: {
          'Authorization': `Bearer ${authData.accessToken}`,
          'Content-Type': 'application/octet-stream'
        },
        body: chunk
      },
      UPLOAD_TIMEOUT_MS
    );

    await readBoxJson(partResponse, 'box_upload_part');
  }

  const completeResponse = await fetchWithTimeout(
    `${authData.apiBaseUrl}/api/extension/uploads/${uploadSession.uploadId}/complete`,
    {
      method: 'POST',
      headers: {
        'Authorization': `Bearer ${authData.accessToken}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ expectedPartCount: totalParts })
    },
    UPLOAD_TIMEOUT_MS
  );

  return readBoxJson(completeResponse, 'box_upload_complete');
}

async function uploadBlobWithRetry(video, blob) {
  let lastError = null;
  let filePath = null;
  let shouldUseTus = true;
  let attempt = 1;

  while (attempt <= MAX_UPLOAD_ATTEMPTS) {
    try {
      const authData = await chrome.runtime.sendMessage({
        type: 'GET_UPLOAD_AUTH',
        forceRefresh: true
      });

      if (!authData.success) {
        throw createHttpError(authData.error || 'Не удалось получить данные авторизации', 401, 'auth_data');
      }

      if (!filePath) {
        filePath = `${authData.userId}/${video.filename}`;
      }

      const uploadKey = buildTusUploadKey(filePath);

      if (shouldUseTus) {
        await uploadBlobTus(authData, filePath, blob, uploadKey);
      } else {
        await uploadBlobSingleRequest(authData, filePath, blob);
      }

      return;
    } catch (err) {
      lastError = err;

      if (shouldUseTus && shouldFallbackToSingleRequest(err)) {
        console.warn('[Capture] Falling back from TUS to single upload:', err?.message || err);
        shouldUseTus = false;
        if (filePath) {
          await clearTusUploadUrl(buildTusUploadKey(filePath));
        }
        continue;
      }

      if (shouldUseTus && filePath && shouldResetTusSession(err)) {
        await clearTusUploadUrl(buildTusUploadKey(filePath));
        if (attempt < MAX_UPLOAD_ATTEMPTS) {
          attempt += 1;
          continue;
        }
      }

      if (attempt < MAX_UPLOAD_ATTEMPTS && isRetryableUploadError(err)) {
        const delayMs = Math.min(2000 * (2 ** (attempt - 1)), 10000);
        await sleep(delayMs);
        attempt += 1;
        continue;
      }

      throw err;
    }
  }

  throw lastError || new Error('Upload failed');
}

async function requestCapture() {
  console.log('[Capture] requestCapture called');
  captureReady = false;
  
  try {
    // Ограничиваем DPR для стабильности на длинной записи
    const dpr = Math.min(Math.max(window.devicePixelRatio || 1, 1), 2);
    const nativeWidth = Math.round(window.screen.width * dpr);
    const nativeHeight = Math.round(window.screen.height * dpr);
    
    const qualitySettings = {
      '720': { width: 1280, height: 720 },
      '1080': { width: 1920, height: 1080 },
      '4k': { width: 3840, height: 2160 },
      'native': { width: nativeWidth, height: nativeHeight }
    };
    
    const quality = qualitySettings[settings.quality] || qualitySettings['1080'];

    console.log('[Capture] Requesting capture with quality:', quality, 'DPR:', dpr, 'native:', nativeWidth, 'x', nativeHeight);

    // Запрашиваем экран с максимальными настройками для HiDPI
    // Для захвата системного аудио используем audio: true
    // Chrome сам предложит галочку "Share system audio" при выборе экрана/окна
    console.log('[Capture] Calling getDisplayMedia with audio: true');
    screenStream = await navigator.mediaDevices.getDisplayMedia({
      video: {
        width: { ideal: quality.width, max: quality.width },
        height: { ideal: quality.height, max: quality.height },
        frameRate: { ideal: 30, max: 30 }
      },
      audio: true
    });
    
    console.log('[Capture] getDisplayMedia returned, screenStream:', !!screenStream);
    
    // Проверяем что получили видео трек
    const videoTracks = screenStream.getVideoTracks();
    if (!videoTracks || videoTracks.length === 0) {
      throw new Error('No video track received from screen capture');
    }
    
    // Логируем реальное разрешение захвата
    const videoTrack = videoTracks[0];
    const trackSettings = videoTrack.getSettings();
    console.log('[Capture] Actual capture resolution:', trackSettings.width, 'x', trackSettings.height);
    
    // Логируем аудио треки от экрана
    const audioTracks = screenStream.getAudioTracks();
    console.log('[Capture] Screen audio tracks from getDisplayMedia:', audioTracks.length);
    if (audioTracks.length > 0) {
      console.log('[Capture] Audio track settings:', audioTracks[0].getSettings());
    } else {
      console.warn('[Capture] WARNING: No audio tracks from screen capture! User may not have enabled "Share tab audio"');
    }

    // Микрофон
    console.log('[Capture] enableMic setting:', settings.enableMic);
    if (settings.enableMic) {
      try {
        console.log('[Capture] Requesting microphone...');
        micStream = await navigator.mediaDevices.getUserMedia({ 
          audio: {
            echoCancellation: true,
            noiseSuppression: true,
            autoGainControl: true
          }
        });
        console.log('[Capture] Mic stream obtained, tracks:', micStream.getAudioTracks().length);
      } catch (e) {
        console.warn('[Capture] Mic error:', e);
      }
    } else {
      console.log('[Capture] Microphone disabled in settings');
    }

    // Камера запрашивается в iframe оверлея, не здесь
    
    // Захват готов
    captureReady = true;
    console.log('Capture ready, screenStream:', !!screenStream);

    // Возвращаемся на исходную вкладку
    if (sourceTabId) {
      await chrome.tabs.update(sourceTabId, { active: true });
    }

    // Уведомляем background что нужно показать таймер на странице
    await chrome.runtime.sendMessage({ 
      type: 'SHOW_COUNTDOWN',
      sourceTabId: sourceTabId,
      delay: settings.startDelay || 0,
      hasCamera: settings.enableCamera
    });

    // Обновляем UI этой страницы (она останется в фоне)
    updatePageUI('waiting');

  } catch (err) {
    console.error('Capture error:', err);
    captureReady = false;
    cleanupCaptureResources();
    updatePageUI('error', err);
    chrome.runtime.sendMessage({ type: 'CAPTURE_CANCELLED' });
  }
}

async function startRecording() {
  console.log('[Capture] startRecording called');
  
  // Проверяем что захват готов
  if (!captureReady) {
    console.error('[Capture] Capture not ready, cannot start recording');
    chrome.runtime.sendMessage({ type: 'CAPTURE_CANCELLED' });
    return;
  }
  
  // Проверяем что screenStream существует и имеет видео трек
  if (!screenStream) {
    console.error('No screen stream available');
    chrome.runtime.sendMessage({ type: 'CAPTURE_CANCELLED' });
    return;
  }
  
  const videoTracks = screenStream.getVideoTracks();
  if (!videoTracks || videoTracks.length === 0) {
    console.error('No video tracks in screen stream');
    chrome.runtime.sendMessage({ type: 'CAPTURE_CANCELLED' });
    return;
  }
  
  console.log('Starting recording...');
  console.log('Settings:', settings);
  console.log('enableMic:', settings.enableMic);
  
  // Собираем видео трек
  const videoTrack = videoTracks[0];
  
  // Собираем аудио треки
  const audioTracks = [];
  
  // Системный звук от экрана
  const screenAudioTracks = screenStream.getAudioTracks();
  console.log('Screen audio tracks count:', screenAudioTracks.length);
  if (screenAudioTracks.length > 0) {
    console.log('Adding screen audio tracks');
    audioTracks.push(...screenAudioTracks);
  } else {
    console.warn('No screen audio tracks available - user may not have shared tab audio');
  }
  
  // Микрофон
  if (micStream) {
    const micAudioTracks = micStream.getAudioTracks();
    console.log('Mic audio tracks count:', micAudioTracks.length);
    audioTracks.push(...micAudioTracks);
  } else {
    console.log('No mic stream (enableMic:', settings.enableMic, ')');
  }
  
  console.log('Total audio tracks:', audioTracks.length);
  
  // Если есть несколько аудио треков - микшируем через AudioContext
  if (audioTracks.length > 1) {
    console.log('Mixing', audioTracks.length, 'audio tracks');
    if (audioContext) {
      await audioContext.close().catch(() => {});
    }
    audioContext = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' });
    if (audioContext.state === 'suspended') {
      await audioContext.resume().catch(() => {});
    }
    const destination = audioContext.createMediaStreamDestination();
    
    audioTracks.forEach(track => {
      const source = audioContext.createMediaStreamSource(new MediaStream([track]));
      source.connect(destination);
    });
    
    combinedStream = new MediaStream([
      videoTrack,
      ...destination.stream.getAudioTracks()
    ]);
  } else if (audioTracks.length === 1) {
    console.log('Single audio track');
    combinedStream = new MediaStream([videoTrack, audioTracks[0]]);
  } else {
    console.log('No audio tracks');
    combinedStream = new MediaStream([videoTrack]);
  }

  // Пробуем VP9 для лучшего качества
  let mimeType = 'video/webm';
  if (MediaRecorder.isTypeSupported('video/webm;codecs=vp9')) {
    mimeType = 'video/webm;codecs=vp9';
  }

  // Битрейт видео в зависимости от качества
  const bitrateSettings = {
    '720': 4000000,    // 4 Mbps
    '1080': 8000000,   // 8 Mbps  
    '4k': 16000000     // 16 Mbps
  };
  const videoBitrate = bitrateSettings[settings.quality] || 8000000;

  console.log('Recording with codec:', mimeType, 'video bitrate:', videoBitrate / 1000000, 'Mbps');

  mediaRecorder = new MediaRecorder(combinedStream, { 
    mimeType,
    videoBitsPerSecond: videoBitrate,
    audioBitsPerSecond: 128000
  });
  
  recordedChunks = [];

  mediaRecorder.ondataavailable = (e) => {
    if (e.data.size > 0) recordedChunks.push(e.data);
  };

  mediaRecorder.onstop = handleStop;
  mediaRecorder.onpause = () => {
    notifyPauseState(true);
  };
  mediaRecorder.onresume = () => {
    notifyPauseState(false);
  };
  mediaRecorder.onerror = (event) => {
    console.error('[Capture] MediaRecorder error:', event?.error || event);
    if (mediaRecorder && mediaRecorder.state !== 'inactive') {
      try {
        mediaRecorder.stop();
      } catch (err) {
        console.error('[Capture] Failed to stop recorder after error:', err);
      }
    }
  };

  screenStream.getVideoTracks()[0].onended = () => {
    if (mediaRecorder && mediaRecorder.state !== 'inactive') {
      stopRecording();
    }
  };

  mediaRecorder.start(1000);
  startTime = Date.now();
  notifyPauseState(false);
  
  // Очищаем предыдущий таймер если был
  if (timerInterval) {
    clearInterval(timerInterval);
  }
  
  // Таймер
  timerInterval = setInterval(() => {
    if (mediaRecorder && mediaRecorder.state === 'recording') {
      const elapsed = Date.now() - startTime;
      const time = formatTime(elapsed);
      chrome.runtime.sendMessage({ type: 'TIMER_UPDATE', time });
    }
  }, 1000);
}

function stopRecording() {
  if (mediaRecorder && mediaRecorder.state !== 'inactive') {
    if (mediaRecorder.state === 'recording') {
      try {
        mediaRecorder.requestData();
      } catch (err) {
        console.warn('[Capture] requestData failed before stop:', err);
      }
    }
    mediaRecorder.stop();
  }
}

function togglePause() {
  if (!mediaRecorder) return false;
  
  // Проверяем состояние MediaRecorder перед операцией
  if (mediaRecorder.state === 'inactive') {
    console.warn('Cannot pause/resume: MediaRecorder is inactive');
    return false;
  }
  
  try {
    if (mediaRecorder.state === 'paused') {
      mediaRecorder.resume();
      notifyPauseState(false);
      return false;
    }

    if (mediaRecorder.state === 'recording') {
      mediaRecorder.pause();
      notifyPauseState(true);
      return true;
    }
  } catch (e) {
    console.error('Pause/resume error:', e);
  }
  
  return mediaRecorder.state === 'paused';
}

async function handleStop() {
  // Останавливаем таймер
  if (timerInterval) {
    clearInterval(timerInterval);
    timerInterval = null;
  }
  
  cleanupCaptureResources();

  // Если запись была отменена - не сохраняем
  if (cancelledRecording) {
    console.log('Recording was cancelled, not saving');
    cancelledRecording = false;
    recordedChunks = [];
    chrome.runtime.sendMessage({ type: 'RECORDING_STOPPED' });
    updatePageUI('stopped');
    return;
  }

  const blob = new Blob(recordedChunks, { type: 'video/webm' });
  recordedChunks = [];
  const duration = Math.floor((Date.now() - startTime) / 1000); // в секундах

  chrome.runtime.sendMessage({ type: 'RECORDING_STOPPED' });
  updatePageUI('uploading');

  try {
    const authData = await getBoxAuthData();
    const filename = `recording_${Date.now()}.webm`;

    // 1. Create video record immediately
    const initResponse = await fetchWithTimeout(`${authData.apiBaseUrl}/api/extension/uploads/init`, {
      method: 'POST',
      headers: {
        'Authorization': `Bearer ${authData.accessToken}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        title: filename.replace(/\.[^/.]+$/, ''),
        originalFilename: filename,
        mimeType: blob.type || 'video/webm',
        fileSizeBytes: blob.size,
        durationSeconds: duration ?? null,
        source: 'extension'
      })
    }, UPLOAD_TIMEOUT_MS);

    const uploadSession = await readBoxJson(initResponse, 'box_upload_init');

    if (!uploadSession?.video?.id) {
      throw new Error('Failed to create video record');
    }

    // 2. Redirect immediately
    chrome.runtime.sendMessage({ type: 'OPEN_QREATA_PAGE', path: `/share/${uploadSession.video.id}` });
    updatePageUI('uploaded');

    // 3. Upload chunks in background (don't block)
    const totalParts = Math.max(1, Math.ceil(blob.size / uploadSession.partSizeBytes));
    for (let index = 0; index < totalParts; index += 1) {
      const partNumber = index + 1;
      const chunk = blob.slice(index * uploadSession.partSizeBytes, Math.min(blob.size, (index + 1) * uploadSession.partSizeBytes));
      const partResponse = await fetchWithTimeout(
        `${authData.apiBaseUrl}/api/extension/uploads/${uploadSession.uploadId}/part?partNumber=${partNumber}`,
        {
          method: 'PUT',
          headers: { 'Authorization': `Bearer ${authData.accessToken}`, 'Content-Type': 'application/octet-stream' },
          body: chunk
        },
        UPLOAD_TIMEOUT_MS
      );
      await readBoxJson(partResponse, 'box_upload_part');
    }

    // 4. Complete upload
    await fetchWithTimeout(
      `${authData.apiBaseUrl}/api/extension/uploads/${uploadSession.uploadId}/complete`,
      {
        method: 'POST',
        headers: { 'Authorization': `Bearer ${authData.accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ expectedPartCount: totalParts })
      },
      UPLOAD_TIMEOUT_MS
    );

    await chrome.runtime.sendMessage({ type: 'INVALIDATE_LIMITS_CACHE' });

  } catch (err) {
    console.error('Upload error:', err);
    updatePageUI('error', err);
  }
}

function formatTime(ms) {
  const s = Math.floor(ms / 1000);
  const m = Math.floor(s / 60);
  return `${m.toString().padStart(2, '0')}:${(s % 60).toString().padStart(2, '0')}`;
}

function updatePageUI(state, error) {
  const spinner = document.getElementById('spinner');
  const title = document.getElementById('title');
  const subtitle = document.getElementById('subtitle');
  const errorEl = document.getElementById('error');
  const retryBtn = document.getElementById('retry-btn');

  spinner.style.display = 'none';
  errorEl.classList.remove('active');
  errorEl.textContent = '';
  retryBtn.classList.remove('active');

  switch (state) {
    case 'waiting':
      title.textContent = 'Ожидание начала записи';
      subtitle.textContent = 'Запись начнётся через несколько секунд...';
      break;
    case 'recording':
      title.textContent = 'Запись идёт';
      subtitle.textContent = 'Эта вкладка ведёт запись в фоне. Не закрывайте её.';
      break;
    case 'uploading':
      spinner.style.display = 'block';
      title.textContent = 'Загрузка видео...';
      subtitle.textContent = 'Видео загружается в Qreata Box. Не закрывайте вкладку.';
      break;
    case 'uploaded':
      title.textContent = 'Видео загружено';
      subtitle.textContent = 'Страница с видео открыта в новой вкладке.';
      break;
    case 'stopped':
      title.textContent = 'Запись сохранена';
      subtitle.textContent = 'Запись остановлена. Можете закрыть эту вкладку.';
      break;
    case 'error':
      title.textContent = 'Запись отменена';
      subtitle.textContent = '';
      if (error && error.name !== 'NotAllowedError') {
        errorEl.textContent = error.message || String(error);
        errorEl.classList.add('active');
      }
      retryBtn.classList.add('active');
      break;
  }
}

// Слушаем команды
chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  switch (message.type) {
    case 'START_RECORDING_NOW':
      // Команда от background после завершения таймера
      if (!captureReady || !screenStream) {
        console.error('Cannot start recording: capture not ready');
        sendResponse({ success: false, error: 'Capture not ready' });
        chrome.runtime.sendMessage({ type: 'CAPTURE_CANCELLED' });
        return true;
      }
      startRecording();
      chrome.runtime.sendMessage({ 
        type: 'RECORDING_STARTED',
        sourceTabId: sourceTabId,
        hasCamera: settings.enableCamera
      });
      updatePageUI('recording');
      sendResponse({ success: true });
      break;
    case 'STOP_FROM_POPUP':
      stopRecording();
      sendResponse({ success: true });
      break;
    case 'CANCEL_RECORDING':
      // Отменяем запись без сохранения
      cancelledRecording = true; // Флаг что запись отменена
      captureReady = false;
      
      // Останавливаем потоки СНАЧАЛА - это уберёт системную панель
      cleanupCaptureResources();
      
      // Останавливаем рекордер
      if (mediaRecorder && mediaRecorder.state !== 'inactive') {
        mediaRecorder.stop();
      }
      
      // Очищаем данные
      recordedChunks = [];
      
      // Останавливаем таймер
      if (timerInterval) {
        clearInterval(timerInterval);
        timerInterval = null;
      }
      sendResponse({ success: true });
      break;
    case 'PAUSE_FROM_POPUP':
      const paused = togglePause();
      sendResponse({ success: true, isPaused: paused });
      break;
    case 'GET_CAMERA_STREAM':
      // Нельзя передать stream, но можем сказать есть ли камера
      sendResponse({ hasCamera: !!cameraStream });
      break;
    case 'GET_CAPTURE_STATUS':
      // Для отладки - возвращаем статус захвата
      sendResponse({ 
        captureReady, 
        hasScreenStream: !!screenStream,
        hasMicStream: !!micStream
      });
      break;
  }
  return true;
});

document.getElementById('retry-btn')?.addEventListener('click', () => {
  const retryBtn = document.getElementById('retry-btn');
  const spinner = document.getElementById('spinner');
  const errorEl = document.getElementById('error');
  
  cleanupCaptureResources();

  // Сбрасываем состояние
  mediaRecorder = null;
  recordedChunks = [];
  startTime = 0;
  
  retryBtn.classList.remove('active');
  spinner.style.display = 'block';
  errorEl.classList.remove('active');
  requestCapture();
});

// Старт
requestCapture();

// Background Service Worker
import { CONFIG } from './config.js';
import { signIn, signUp, signOut, getCurrentUser, isConfigured, getStoredSession } from './auth/supabase.js';
import { 
  uploadVideo, 
  getUserVideos, 
  getVideoById, 
  getVideoUrl,
  isAuthenticated,
  createVideoRecord,
  uploadVideoFile,
  updateVideoStatus,
  getUploadAuth
} from './video/videoService.js';
import { checkLimits, invalidateLimitsCache, formatLimitsInfo, getReasonText } from './limits/limitsService.js';

interface AppState {
  isRecording: boolean;
  isPaused: boolean;
  currentTime: string;
  captureTabId: number | null;
  cameraStudioTabId: number | null;
  sourceTabId: number | null;
  hasCamera: boolean;
  recordingMode: 'capture' | 'camera' | null;
  injectedTabs: Set<number>;
  recordingSettings: any; // Сохранённые настройки записи
}

const STATE_KEY = 'sr_app_state';

const DEFAULT_STATE: AppState = {
  isRecording: false,
  isPaused: false,
  currentTime: '00:00',
  captureTabId: null,
  cameraStudioTabId: null,
  sourceTabId: null,
  hasCamera: false,
  recordingMode: null,
  injectedTabs: new Set(),
  recordingSettings: {}
};

let state: AppState = { ...DEFAULT_STATE, injectedTabs: new Set(DEFAULT_STATE.injectedTabs) };
let stateInitPromise: Promise<void> | null = null;

function serializeState(current: AppState) {
  return {
    ...current,
    injectedTabs: Array.from(current.injectedTabs)
  };
}

function deserializeState(raw: any): AppState {
  if (!raw || typeof raw !== 'object') {
    return { ...DEFAULT_STATE, injectedTabs: new Set() };
  }

  return {
    isRecording: !!raw.isRecording,
    isPaused: !!raw.isPaused,
    currentTime: typeof raw.currentTime === 'string' ? raw.currentTime : '00:00',
    captureTabId: typeof raw.captureTabId === 'number' ? raw.captureTabId : null,
    cameraStudioTabId: typeof raw.cameraStudioTabId === 'number' ? raw.cameraStudioTabId : null,
    sourceTabId: typeof raw.sourceTabId === 'number' ? raw.sourceTabId : null,
    hasCamera: !!raw.hasCamera,
    recordingMode: raw.recordingMode === 'capture' || raw.recordingMode === 'camera' ? raw.recordingMode : null,
    injectedTabs: new Set(Array.isArray(raw.injectedTabs) ? raw.injectedTabs.filter((tabId: unknown) => typeof tabId === 'number') : []),
    recordingSettings: raw.recordingSettings && typeof raw.recordingSettings === 'object' ? raw.recordingSettings : {}
  };
}

async function saveState(): Promise<void> {
  await chrome.storage.session.set({ [STATE_KEY]: serializeState(state) });
}

async function ensureStateInitialized(): Promise<void> {
  if (!stateInitPromise) {
    stateInitPromise = (async () => {
      const result = await chrome.storage.session.get(STATE_KEY);
      state = deserializeState(result[STATE_KEY]);
      updateBadge(state.isRecording);
    })();
  }
  await stateInitPromise;
}

void ensureStateInitialized();

// Обработка сообщений
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  handleMessage(message, sender)
    .then(sendResponse)
    .catch((err: any) => {
      console.error('[Background] Message handler error:', err);
      sendResponse({ success: false, error: err?.message || 'Internal error' });
    });
  return true;
});

async function handleMessage(message: any, sender: chrome.runtime.MessageSender) {
  await ensureStateInitialized();

  switch (message.type) {
    case 'GET_STATE':
      return {
        isRecording: state.isRecording,
        isPaused: state.isPaused,
        time: state.currentTime,
        hasCamera: state.hasCamera
      };

    case 'START_RECORDING':
      return await startRecording(message.settings);

    case 'OPEN_CAMERA_STUDIO':
      return await openCameraStudio(message.settings);

    case 'STOP_RECORDING':
      return await stopRecording();
    
    case 'CANCEL_RECORDING':
      return await cancelRecording();

    case 'PAUSE_RECORDING':
      return await togglePause();

    case 'RECORDING_STARTED':
      state.isRecording = true;
      state.isPaused = false;
      state.recordingMode = 'capture';
      state.sourceTabId = message.sourceTabId;
      state.hasCamera = message.hasCamera;
      state.captureTabId = sender.tab?.id || state.captureTabId;
      state.cameraStudioTabId = null;
      state.currentTime = '00:00';
      await saveState();
      updateBadge(true);
      // Виджет уже переключён в режим записи в showCountdownOnPage
      return { success: true };

    case 'CAMERA_RECORDING_STARTED':
      state.isRecording = true;
      state.isPaused = false;
      state.recordingMode = 'camera';
      state.hasCamera = true;
      state.cameraStudioTabId = sender.tab?.id || state.cameraStudioTabId;
      state.captureTabId = null;
      state.currentTime = '00:00';
      await saveState();
      updateBadge(true);
      return { success: true };

    case 'RECORDING_STOPPED':
      // Убираем оверлеи со всех вкладок
      await resetState();
      return { success: true };

    case 'CAPTURE_CANCELLED':
      await resetState();
      return { success: true };

    case 'CAMERA_RECORDING_STOPPED':
      await resetState();
      return { success: true };

    case 'RESET_STATE':
      // Принудительный сброс состояния (для отладки и восстановления)
      await resetState();
      return { success: true };

    case 'TIMER_UPDATE':
      state.currentTime = message.time;
      // Обновляем время на всех оверлеях
      await broadcastToOverlays({ type: 'UPDATE_TIME', time: message.time });
      return { success: true };

    case 'CAPTURE_PAUSE_STATE':
      state.isPaused = !!message.isPaused;
      await saveState();
      await broadcastToOverlays({ type: 'UPDATE_PAUSE', isPaused: state.isPaused });
      return { success: true };

    case 'OVERLAY_STOP':
      return await stopRecording();

    case 'OVERLAY_PAUSE':
      return await togglePause();

    // Auth handlers
    case 'AUTH_GET_USER':
      return await handleGetUser();

    case 'AUTH_SIGN_IN':
      return await handleSignIn(message.email, message.password);

    case 'AUTH_SIGN_UP':
      return await handleSignUp(message.email, message.password);

    case 'AUTH_SIGN_OUT':
      return await handleSignOut();

    case 'AUTH_GET_SESSION':
      return await handleGetSession();

    case 'OPEN_QREATA_PAGE':
      return await handleOpenQreataPage(message.path);

    case 'AUTH_IS_CONFIGURED':
      return { configured: isConfigured() };

    // Video handlers
    case 'VIDEO_CREATE':
      return await handleVideoCreate(message.filename, message.fileSize, message.duration);

    case 'VIDEO_UPDATE_STATUS':
      return await handleVideoUpdateStatus(message.videoId, message.status, message.errorMessage);

    case 'GET_UPLOAD_AUTH':
      return await handleGetUploadAuth(message.forceRefresh);

    case 'VIDEO_UPLOAD_FILE':
      return await handleVideoUploadFile(message.videoId, message.filename, message.blob);

    case 'VIDEO_UPLOAD':
      return await handleVideoUpload(message.blob, message.filename, message.duration);

    case 'VIDEO_GET_LIST':
      return await handleGetVideos();

    case 'VIDEO_GET_BY_ID':
      return await handleGetVideoById(message.videoId);

    case 'VIDEO_GET_URL':
      return handleGetVideoUrl(message.filename, message.userId);

    case 'VIDEO_IS_AUTHENTICATED':
      return { authenticated: await isAuthenticated() };

    // Limits handlers
    case 'CHECK_LIMITS':
      return await handleCheckLimits(message.forceRefresh);

    case 'INVALIDATE_LIMITS_CACHE':
      invalidateLimitsCache();
      return { success: true };

    case 'SHOW_OVERLAY':
      return await showOverlay(message.settings);

    case 'HIDE_OVERLAY':
      return await hideOverlay();

    case 'SHOW_COUNTDOWN':
      return await showCountdownOnPage(message.sourceTabId, message.delay, message.hasCamera);

    default:
      return { error: 'Unknown message type' };
  }
}

// Limits handler
async function handleCheckLimits(forceRefresh = false) {
  try {
    const limits = await checkLimits(forceRefresh);
    return { 
      success: true, 
      limits,
      formattedInfo: formatLimitsInfo(limits)
    };
  } catch (err: any) {
    if (err.message === 'NOT_AUTHORIZED') {
      return { success: false, error: 'NOT_AUTHORIZED' };
    }
    return { success: false, error: err.message };
  }
}

// Video handlers
async function handleVideoCreate(filename: string, fileSize: number, duration?: number) {
  try {
    const result = await createVideoRecord({
      filename,
      original_filename: filename,
      file_size: fileSize,
      mime_type: 'video/webm',
      duration
    });
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function handleVideoUpdateStatus(videoId: string, status: 'processing' | 'completed' | 'error', errorMessage?: string) {
  try {
    const result = await updateVideoStatus(videoId, status, errorMessage);
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function handleGetUploadAuth(forceRefresh = false) {
  try {
    const authData = await getUploadAuth(forceRefresh);
    return authData;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function handleVideoUploadFile(videoId: string, filename: string, blobData: ArrayBuffer) {
  try {
    const blob = new Blob([coerceBinaryPayload(blobData)], { type: 'video/webm' });
    const result = await uploadVideoFile(blob, filename);
    
    if (result.success) {
      await updateVideoStatus(videoId, 'completed');
    } else {
      await updateVideoStatus(videoId, 'error', result.error);
    }
    
    return result;
  } catch (err: any) {
    await updateVideoStatus(videoId, 'error', err.message);
    return { success: false, error: err.message };
  }
}

async function handleVideoUpload(blobData: ArrayBuffer, filename: string, duration?: number) {
  try {
    const blob = new Blob([coerceBinaryPayload(blobData)], { type: 'video/webm' });
    const result = await uploadVideo(blob, filename, duration);
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

function coerceBinaryPayload(blobData: unknown): ArrayBuffer {
  if (blobData instanceof ArrayBuffer) {
    return blobData;
  }

  if (ArrayBuffer.isView(blobData)) {
    return blobData.buffer.slice(blobData.byteOffset, blobData.byteOffset + blobData.byteLength) as ArrayBuffer;
  }

  if (Array.isArray(blobData)) {
    return Uint8Array.from(blobData).buffer;
  }

  if (blobData && typeof blobData === 'object') {
    const values = Object.entries(blobData as Record<string, unknown>)
      .filter(([key, value]) => /^\d+$/.test(key) && typeof value === 'number')
      .sort((left, right) => Number(left[0]) - Number(right[0]))
      .map(([, value]) => Number(value));

    if (values.length > 0) {
      return Uint8Array.from(values).buffer;
    }
  }

  throw new Error('Не удалось прочитать бинарные данные записи');
}

async function handleGetVideos() {
  try {
    const result = await getUserVideos();
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function handleGetVideoById(videoId: string) {
  try {
    const result = await getVideoById(videoId);
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

function handleGetVideoUrl(filename: string, userId: string) {
  return { url: getVideoUrl(filename, userId) };
}

const QREATA_URL = CONFIG.BOX_APP_URL;

// Opens a qreata.ru page with automatic auth (one-time code flow).
// Falls back to opening without auth if anything fails.
async function handleOpenQreataPage(path: string) {
  const targetUrl = `${QREATA_URL}${path}`;

  try {
    const user = await getCurrentUser();
    if (!user) {
      await chrome.tabs.create({ url: targetUrl });
      return { success: true };
    }

    const session = await getStoredSession();
    if (!session?.access_token || !session?.refresh_token) {
      await chrome.tabs.create({ url: targetUrl });
      return { success: true };
    }

    const response = await fetch(`${CONFIG.BOX_API_URL}/api/extension/auth/session`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        accessToken: session.access_token,
        refreshToken: session.refresh_token,
      }),
    });

    if (!response.ok) {
      await chrome.tabs.create({ url: targetUrl });
      return { success: true };
    }

    const { code } = await response.json();
    const loginUrl = `${QREATA_URL}/auth/extension-login?code=${code}&next=${encodeURIComponent(path)}`;
    await chrome.tabs.create({ url: loginUrl });
    return { success: true };
  } catch (err: any) {
    console.error('Open Qreata page error:', err);
    await chrome.tabs.create({ url: targetUrl });
    return { success: true };
  }
}

// Auth handlers
async function handleGetSession() {
  try {
    // Refresh session if needed before returning tokens
    const user = await getCurrentUser();
    if (!user) {
      return { success: false, error: 'No active session' };
    }

    const session = await getStoredSession();
    if (!session?.access_token || !session?.refresh_token) {
      return { success: false, error: 'No active session' };
    }

    return {
      success: true,
      access_token: session.access_token,
      refresh_token: session.refresh_token,
    };
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function handleGetUser() {
  try {
    const user = await getCurrentUser();
    return { success: true, user };
  } catch (err: any) {
    return { success: false, error: err.message, user: null };
  }
}

async function handleSignIn(email: string, password: string) {
  try {
    const result = await signIn(email, password);
    if (result.success) {
      invalidateLimitsCache();
    }
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function handleSignUp(email: string, password: string) {
  try {
    const result = await signUp(email, password);
    if (result.success) {
      invalidateLimitsCache();
    }
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function handleSignOut() {
  try {
    const result = await signOut();
    invalidateLimitsCache();
    return result;
  } catch (err: any) {
    return { success: false, error: err.message };
  }
}

async function startRecording(settings: any) {
  try {
    // В box-версии запись доступна только после обычного входа.
    let user = await getCurrentUser();
    if (!user) {
      return { success: false, error: 'Сначала войдите в Qreata Box, затем начните запись.' };
    }

    const [currentTab] = await chrome.tabs.query({ active: true, currentWindow: true });
    
    // Сохраняем ID исходной вкладки
    state.sourceTabId = currentTab?.id || null;
    
    // Закрываем старую вкладку capture если есть
    if (state.captureTabId) {
      try {
        await chrome.tabs.remove(state.captureTabId);
      } catch (e) {
        // Вкладка могла быть уже закрыта
      }
      state.captureTabId = null;
    }
    
    // Также закрываем любые другие вкладки capture (на всякий случай)
    const allTabs = await chrome.tabs.query({});
    for (const tab of allTabs) {
      if (tab.url?.includes('capture/capture.html') && tab.id) {
        try {
          await chrome.tabs.remove(tab.id);
        } catch (e) {}
      }
    }
    
    // Используем переданные настройки или сохранённые (если запись из оверлея)
    const recordingSettings = settings && Object.keys(settings).length > 0 
      ? settings 
      : state.recordingSettings;
    
    console.log('Starting recording with settings:', recordingSettings);
    
    // Сохраняем настройки в state
    state.recordingSettings = recordingSettings;
    state.hasCamera = recordingSettings.enableCamera;
    state.isPaused = false;
    state.recordingMode = 'capture';
    state.cameraStudioTabId = null;
    state.currentTime = '00:00';
    
    // Открываем страницу захвата
    const captureUrl = chrome.runtime.getURL('capture/capture.html') + 
      `?tabId=${currentTab?.id || 0}&settings=${encodeURIComponent(JSON.stringify(recordingSettings))}`;
    
    const captureTab = await chrome.tabs.create({ url: captureUrl });
    state.captureTabId = captureTab.id || null;
    await saveState();

    return { success: true };

  } catch (err: any) {
    console.error('Start recording error:', err);
    return { success: false, error: err.message };
  }
}

async function openCameraStudio(settings: any) {
  try {
    const studioSettings = {
      quality: settings?.quality || state.recordingSettings?.quality || '1080',
      enableMic: typeof settings?.enableMic === 'boolean'
        ? settings.enableMic
        : (typeof state.recordingSettings?.enableMic === 'boolean' ? state.recordingSettings.enableMic : true),
      startDelay: Number.isFinite(settings?.startDelay)
        ? settings.startDelay
        : (Number.isFinite(state.recordingSettings?.startDelay) ? state.recordingSettings.startDelay : 0)
    };

    state.recordingSettings = { ...state.recordingSettings, ...studioSettings };
    state.hasCamera = true;
    await saveState();

    const studioBaseUrl = chrome.runtime.getURL('camera-studio/camera-studio.html');
    const studioUrl = `${studioBaseUrl}?settings=${encodeURIComponent(JSON.stringify(studioSettings))}`;

    const existingTabId = await resolveCameraStudioTabId();
    if (existingTabId) {
      await chrome.tabs.update(existingTabId, { url: studioUrl, active: true });
      state.cameraStudioTabId = existingTabId;
      await saveState();
      return { success: true };
    }

    const studioTab = await chrome.tabs.create({ url: studioUrl });
    state.cameraStudioTabId = studioTab.id || null;
    await saveState();
    return { success: true };
  } catch (err: any) {
    console.error('Open camera studio error:', err);
    return { success: false, error: err.message || 'Failed to open camera studio' };
  }
}

async function stopRecording() {
  if (state.recordingMode === 'camera') {
    try {
      await sendMessageToCameraStudioTab({ type: 'STOP_FROM_POPUP' });
    } catch (e) {
      // Вкладка могла быть закрыта или перезагружена
    }
    return { success: true };
  }

  try {
    await sendMessageToCaptureTab({ type: 'STOP_FROM_POPUP' });
  } catch (e) {
    // Вкладка могла быть закрыта или перезагружена
  }
  return { success: true };
}

async function cancelRecording() {
  if (state.recordingMode === 'camera') {
    const studioTabId = await resolveCameraStudioTabId();
    if (studioTabId) {
      try {
        await chrome.tabs.sendMessage(studioTabId, { type: 'CANCEL_RECORDING' });
        await chrome.tabs.remove(studioTabId);
      } catch (e) {
        console.error('Cancel camera recording error:', e);
      }
    }

    await resetState();
    return { success: true };
  }

  const captureTabId = await resolveCaptureTabId();
  if (captureTabId) {
    try {
      // Отправляем команду отмены (не сохранять видео)
      await chrome.tabs.sendMessage(captureTabId, { type: 'CANCEL_RECORDING' });
      // Закрываем вкладку capture
      await chrome.tabs.remove(captureTabId);
    } catch (e) {
      console.error('Cancel recording error:', e);
    }
  }
  
  await resetState();
  
  return { success: true };
}

// Функция полного сброса состояния
async function resetState() {
  // Убираем оверлеи со всех вкладок
  await removeAllOverlays();
  
  // Сбрасываем всё состояние
  state = {
    ...DEFAULT_STATE,
    injectedTabs: new Set()
  };
  await saveState();
  
  updateBadge(false);
  
  console.log('State reset complete');
}

async function togglePause() {
  if (state.recordingMode === 'camera') {
    return { success: false, error: 'Pause is not supported in camera-only mode' };
  }

  try {
    const response = await sendMessageToCaptureTab({ type: 'PAUSE_FROM_POPUP' });
    if (!response || typeof response.isPaused !== 'boolean') {
      return { success: false };
    }
    state.isPaused = response.isPaused;
    await saveState();
    // Обновляем состояние на оверлеях
    await broadcastToOverlays({ type: 'UPDATE_PAUSE', isPaused: state.isPaused });
    return { success: true, isPaused: state.isPaused };
  } catch (e) {
  return { success: false };
  }
}

async function resolveCameraStudioTabId(): Promise<number | null> {
  if (state.cameraStudioTabId) {
    try {
      await chrome.tabs.get(state.cameraStudioTabId);
      return state.cameraStudioTabId;
    } catch (e) {
      state.cameraStudioTabId = null;
      await saveState();
    }
  }

  const studioTabUrl = chrome.runtime.getURL('camera-studio/camera-studio.html');
  const tabs = await chrome.tabs.query({});
  const studioTab = tabs.find(tab => tab.id && tab.url?.startsWith(studioTabUrl));

  if (studioTab?.id) {
    state.cameraStudioTabId = studioTab.id;
    await saveState();
    return studioTab.id;
  }

  return null;
}

async function resolveCaptureTabId(): Promise<number | null> {
  if (state.captureTabId) {
    try {
      await chrome.tabs.get(state.captureTabId);
      return state.captureTabId;
    } catch (e) {
      state.captureTabId = null;
      await saveState();
    }
  }

  const captureTabUrl = chrome.runtime.getURL('capture/capture.html');
  const tabs = await chrome.tabs.query({});
  const captureTab = tabs.find(tab => tab.id && tab.url?.startsWith(captureTabUrl));

  if (captureTab?.id) {
    state.captureTabId = captureTab.id;
    await saveState();
    return captureTab.id;
  }

  return null;
}

async function sendMessageToCameraStudioTab(message: any): Promise<any> {
  let studioTabId = await resolveCameraStudioTabId();
  if (!studioTabId) {
    return null;
  }

  try {
    return await chrome.tabs.sendMessage(studioTabId, message);
  } catch (err) {
    if (state.cameraStudioTabId === studioTabId) {
      state.cameraStudioTabId = null;
      await saveState();
    }

    studioTabId = await resolveCameraStudioTabId();
    if (!studioTabId) {
      throw err;
    }

    return await chrome.tabs.sendMessage(studioTabId, message);
  }
}

async function sendMessageToCaptureTab(message: any): Promise<any> {
  let captureTabId = await resolveCaptureTabId();
  if (!captureTabId) {
    return null;
  }

  try {
    return await chrome.tabs.sendMessage(captureTabId, message);
  } catch (err) {
    if (state.captureTabId === captureTabId) {
      state.captureTabId = null;
      await saveState();
    }

    captureTabId = await resolveCaptureTabId();
    if (!captureTabId) {
      throw err;
    }

    return await chrome.tabs.sendMessage(captureTabId, message);
  }
}

function isRestrictedUrl(url: string | undefined): boolean {
  if (!url) return true;
  return url.startsWith('chrome://') || 
         url.startsWith('chrome-error://') ||
         url.startsWith('chrome-extension://') || 
         url.startsWith('about:') ||
         url.startsWith('edge://') ||
         url.startsWith('edge-error://') ||
         url.startsWith('brave://') ||
         url.startsWith('chrome.google.com/webstore') ||
         url.includes('chromewebstore.google.com');
}

function isInjectableTabError(err: unknown): boolean {
  const message = String((err as Error)?.message || err || '').toLowerCase();
  return message.includes('showing error page') ||
         message.includes('cannot access a chrome') ||
         message.includes('cannot access contents of the page') ||
         message.includes('cannot be scripted');
}

async function injectOverlay(tabId: number) {
  try {
    // Проверяем что это не системная страница
    const tab = await chrome.tabs.get(tabId);
    if (isRestrictedUrl(tab.url)) {
      console.log('Skipping restricted page:', tab.url);
      return { success: false, error: 'restricted_page' };
    }

    console.log('Injecting overlay to tab:', tabId);

    // Инжектим CSS
    await chrome.scripting.insertCSS({
      target: { tabId },
      files: ['content/overlay.css']
    });

    // Инжектим JS - сначала blur-tool, потом overlay
    await chrome.scripting.executeScript({
      target: { tabId },
      files: ['content/blur-tool.js', 'content/overlay.js']
    });

    state.injectedTabs.add(tabId);
    await saveState();
    console.log('Overlay injected, sending INIT_OVERLAY');

    // Даём больше времени на загрузку скрипта
    await new Promise(r => setTimeout(r, 500));
    const success = await sendOverlayInit(tabId, {
      time: state.currentTime,
      isPaused: state.isPaused,
      hasCamera: state.hasCamera,
      isRecording: state.isRecording,
      settings: state.recordingSettings
    }, 10);

    if (!success) {
      state.injectedTabs.delete(tabId);
      await saveState();
    }
    
    return { success };

  } catch (err) {
    if (isInjectableTabError(err)) {
      console.log('Skipping non-injectable tab for overlay:', (err as Error)?.message || err);
      return { success: false, error: 'non_injectable_tab' };
    }
    console.error('Inject overlay error:', err);
    return { success: false, error: (err as Error).message };
  }
}

async function sendOverlayInit(
  tabId: number,
  payload: {
    time: string;
    isPaused: boolean;
    hasCamera: boolean;
    isRecording: boolean;
    settings: any;
  },
  maxAttempts = 5
): Promise<boolean> {
  for (let attempt = 0; attempt <= maxAttempts; attempt += 1) {
    try {
      await chrome.tabs.sendMessage(tabId, {
        type: 'INIT_OVERLAY',
        ...payload
      });
      return true;
    } catch (err) {
      if (attempt >= maxAttempts) {
        return false;
      }
      console.log('Send INIT_OVERLAY failed, retrying...', attempt);
      await new Promise((resolve) => setTimeout(resolve, 300));
    }
  }
  return false;
}

async function removeAllOverlays() {
  for (const tabId of state.injectedTabs) {
    try {
      await chrome.tabs.sendMessage(tabId, { type: 'REMOVE_OVERLAY' });
    } catch (e) {}
  }
}

async function broadcastToOverlays(message: any) {
  let needsPersist = false;
  for (const tabId of state.injectedTabs) {
    try {
      await chrome.tabs.sendMessage(tabId, message);
    } catch (e) {
      // Вкладка могла быть закрыта
      state.injectedTabs.delete(tabId);
      needsPersist = true;
    }
  }
  if (needsPersist) {
    await saveState();
  }
}

function updateBadge(isRecording: boolean) {
  if (isRecording) {
    chrome.action.setBadgeText({ text: 'REC' });
    chrome.action.setBadgeBackgroundColor({ color: '#ef4444' });
  } else {
    chrome.action.setBadgeText({ text: '' });
  }
}

// Слушаем переключение вкладок — инжектим оверлей на новую активную вкладку
chrome.tabs.onActivated.addListener(async (activeInfo) => {
  await ensureStateInitialized();
  if (!state.isRecording || state.recordingMode !== 'capture') return;
  
  // Если на этой вкладке ещё нет оверлея — инжектим
  if (!state.injectedTabs.has(activeInfo.tabId)) {
    await injectOverlay(activeInfo.tabId);
  }
});

// При обновлении вкладки — переинжектим оверлей
chrome.tabs.onUpdated.addListener(async (tabId, changeInfo, tab) => {
  await ensureStateInitialized();
  if (!state.isRecording || state.recordingMode !== 'capture') return;
  if (changeInfo.status !== 'complete') return;
  
  // Если это активная вкладка и запись идёт
  const [activeTab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (activeTab?.id === tabId) {
    state.injectedTabs.delete(tabId); // Удаляем старый, т.к. страница перезагрузилась
    await saveState();
    await injectOverlay(tabId);
  }
});

chrome.tabs.onRemoved.addListener(async (tabId) => {
  await ensureStateInitialized();
  if (!state.isRecording) return;

  if (state.recordingMode === 'camera' && state.cameraStudioTabId === tabId) {
    await resetState();
    return;
  }

  if (state.recordingMode === 'capture' && state.captureTabId === tabId) {
    await resetState();
  }
});

chrome.runtime.onInstalled.addListener(() => {
  console.log('Qreata Box installed');
});

// Overlay functions
async function showOverlay(settings: any) {
  try {
    const [currentTab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (!currentTab?.id) return { success: false, error: 'Не найдена активная вкладка' };

    const tabId = currentTab.id;
    
    // Проверяем что это не системная страница
    if (isRestrictedUrl(currentTab.url)) {
      return { success: false, error: 'На системных страницах запись недоступна' };
    }

    // Сохраняем настройки в state для использования при инжекте и записи
    state.hasCamera = settings.enableCamera;
    state.recordingSettings = settings;
    await saveState();

    // Инжектим оверлей если ещё не инжектили
    if (!state.injectedTabs.has(tabId)) {
      try {
        const result = await injectOverlay(tabId);
        if (!result.success) {
          return { success: false, error: result.error || 'Не удалось включить виджет на этой странице' };
        }
        // Даём дополнительное время на инициализацию скриптов
        await new Promise(r => setTimeout(r, 300));
      } catch (injectErr: any) {
        console.error('Failed to inject overlay:', injectErr);
        return { success: false, error: 'Эта страница блокирует виджет по политике безопасности' };
      }
    }

    const initPayload = {
      time: '00:00',
      isPaused: false,
      hasCamera: settings.enableCamera,
      isRecording: false,
      settings
    };

    // Если вкладка была помечена как injected, но контент-скрипт уже выгрузился —
    // переинжектим и повторяем отправку INIT.
    let messageSent = await sendOverlayInit(tabId, initPayload, 5);
    if (!messageSent) {
      state.injectedTabs.delete(tabId);
      await saveState();
      const reinjectResult = await injectOverlay(tabId);
      if (reinjectResult.success) {
        messageSent = await sendOverlayInit(tabId, initPayload, 5);
      }
    }

    if (!messageSent) {
      console.error('Failed to send message to overlay after retries');
      return { success: false, error: 'Failed to communicate with overlay' };
    }

    return { success: true };
  } catch (err: any) {
    console.error('Show overlay error:', err);
    return { success: false, error: err.message };
  }
}

async function hideOverlay() {
  try {
    const [currentTab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (!currentTab?.id) return { success: false };

    await chrome.tabs.sendMessage(currentTab.id, { type: 'REMOVE_OVERLAY' });
    
    return { success: true };
  } catch (err) {
    return { success: false };
  }
}

async function showCountdownOnPage(tabId: number, delay: number, hasCamera: boolean) {
  try {
    // Инжектим оверлей если ещё не инжектили
    if (!state.injectedTabs.has(tabId)) {
      await injectOverlay(tabId);
    }

    // СНАЧАЛА переключаем виджет в режим записи
    try {
      await chrome.tabs.sendMessage(tabId, {
        type: 'START_RECORDING_UI'
      });
    } catch (e) {
      console.log('Failed to update widget to recording mode:', e);
    }

    // ПОТОМ показываем таймер обратного отсчёта (если есть задержка)
    if (delay > 0) {
      await chrome.tabs.sendMessage(tabId, {
        type: 'SHOW_COUNTDOWN',
        delay: delay
      });

      // Ждём завершения таймера
      await new Promise(resolve => setTimeout(resolve, delay * 1000));
    }

    // Получаем ID вкладки capture - используем сохранённый ID
    if (state.captureTabId) {
      // Отправляем команду начать запись
      await chrome.tabs.sendMessage(state.captureTabId, { type: 'START_RECORDING_NOW' });
    } else {
      // Fallback - ищем вкладку capture
      const tabs = await chrome.tabs.query({});
      const captureTab = tabs.find(t => t.url?.includes('capture/capture.html'));
      
      if (captureTab?.id) {
        state.captureTabId = captureTab.id;
        await saveState();
        await chrome.tabs.sendMessage(captureTab.id, { type: 'START_RECORDING_NOW' });
      }
    }

    return { success: true };
  } catch (err: any) {
    console.error('Show countdown error:', err);
    return { success: false, error: err.message };
  }
}

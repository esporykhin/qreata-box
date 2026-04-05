console.log('[Camera Studio] Script loaded');

const params = new URLSearchParams(window.location.search);
const DEFAULT_RECORDING_SETTINGS = {
  quality: '1080',
  enableMic: true,
  startDelay: 0
};

let parsedSettings = {};
try {
  parsedSettings = JSON.parse(params.get('settings') || '{}');
} catch (err) {
  console.error('[Camera Studio] Failed to parse settings:', err);
}

const runtimeSettings = {
  quality: normalizeQuality(parsedSettings.quality || DEFAULT_RECORDING_SETTINGS.quality),
  enableMic: typeof parsedSettings.enableMic === 'boolean' ? parsedSettings.enableMic : DEFAULT_RECORDING_SETTINGS.enableMic,
  startDelay: sanitizeDelay(parsedSettings.startDelay)
};

const CameraEffectsApi = window.SRCameraEffects || null;
const CAMERA_EFFECTS = { OFF: 'off' };

const STUDIO_SETTINGS_KEY = 'sr_camera_studio_settings';
const DEFAULT_STUDIO_SETTINGS = {
  activeScene: 'quick',
  background: 'warm-sunset',
  cameraLayout: 'bubble',
  cameraShape: 'rounded',
  cameraSize: 'L',
  cameraPosition: 'top',
  framePadding: 'M',
  cameraEffect: CAMERA_EFFECTS.OFF
};

const SCENE_PRESETS = {
  quick: {
    label: 'Быстро',
    background: 'warm-sunset',
    cameraLayout: 'bubble',
    cameraShape: 'rounded',
    cameraSize: 'L',
    cameraPosition: 'top',
    framePadding: 'M'
  },
  presenter: {
    label: 'Презентер',
    background: 'midnight',
    cameraLayout: 'fullwidth',
    cameraShape: 'rounded',
    cameraSize: 'M',
    cameraPosition: 'top',
    framePadding: 'M'
  },
  clean: {
    label: 'Чисто',
    background: 'paper',
    cameraLayout: 'fullwidth',
    cameraShape: 'square',
    cameraSize: 'M',
    cameraPosition: 'top',
    framePadding: 'L'
  },
  bold: {
    label: 'Акцент',
    background: 'ember',
    cameraLayout: 'bubble',
    cameraShape: 'circle',
    cameraSize: 'L',
    cameraPosition: 'left',
    framePadding: 'S'
  }
};

const BACKGROUND_PRESETS = {
  'warm-sunset': {
    label: 'Закат',
    preview: 'linear-gradient(135deg,#fb7185 0%,#fb923c 100%)',
    type: 'gradient',
    colors: ['#fb7185', '#fb923c']
  },
  'midnight': {
    label: 'Ночь',
    preview: 'linear-gradient(135deg,#0f172a 0%,#1e293b 100%)',
    type: 'gradient',
    colors: ['#0f172a', '#1e293b']
  },
  'paper': {
    label: 'Светлый',
    preview: 'linear-gradient(135deg,#f8fafc 0%,#e2e8f0 100%)',
    type: 'gradient',
    colors: ['#f8fafc', '#e2e8f0']
  },
  'ocean': {
    label: 'Океан',
    preview: 'linear-gradient(135deg,#2563eb 0%,#22d3ee 100%)',
    type: 'gradient',
    colors: ['#2563eb', '#22d3ee']
  },
  'mint': {
    label: 'Мята',
    preview: 'linear-gradient(135deg,#14b8a6 0%,#84cc16 100%)',
    type: 'gradient',
    colors: ['#14b8a6', '#84cc16']
  },
  'ember': {
    label: 'Пламя',
    preview: 'linear-gradient(135deg,#b91c1c 0%,#f97316 100%)',
    type: 'gradient',
    colors: ['#b91c1c', '#f97316']
  }
};

const QUALITY_CONFIG = {
  '720': { width: 1280, height: 720, bitrate: 9000000 },
  '1080': { width: 1920, height: 1080, bitrate: 18000000 },
  '4k': { width: 3840, height: 2160, bitrate: 34000000 }
};

const SIZE_RATIO = {
  S: 0.34,
  M: 0.44,
  L: 0.56
};

const FRAME_PADDING_RATIO = {
  NONE: 0,
  S: 0.04,
  M: 0.07,
  L: 0.1
};

const MAX_UPLOAD_ATTEMPTS = 4;
const UPLOAD_TIMEOUT_MS = 120000;
const UPLOAD_CHUNK_SIZE = 6 * 1024 * 1024;
const TUS_VERSION = '1.0.0';
const TUS_UPLOAD_KEY_PREFIX = 'sr_tus_upload_url:';

const statusChip = document.getElementById('status-chip');
const qualityChip = document.getElementById('quality-chip');
const cameraChip = document.getElementById('camera-chip');
const delayChip = document.getElementById('delay-chip');
const timerChip = document.getElementById('timer-chip');
const sceneStrip = document.getElementById('scene-strip');
const backgroundGrid = document.getElementById('background-grid');
const warningToast = document.getElementById('warning-toast');
const errorToast = document.getElementById('error-toast');
const drawer = document.getElementById('drawer');
const cameraMissing = document.getElementById('camera-missing');
const countdownOverlay = document.getElementById('countdown-overlay');
const previewCanvas = document.getElementById('preview-canvas');
const stageWrap = document.querySelector('.stage-wrap');
const dock = document.querySelector('.dock');
const cameraVideo = document.getElementById('camera-video');
const recordBtn = document.getElementById('record-btn');
const micBtn = document.getElementById('mic-btn');
const sceneBtn = document.getElementById('scene-btn');
const settingsBtn = document.getElementById('settings-btn');
const drawerToggle = document.getElementById('drawer-toggle');
const drawerClose = document.getElementById('drawer-close');
const drawerSections = Array.from(document.querySelectorAll('[data-drawer-panel]'));
const drawerTabs = Array.from(document.querySelectorAll('[data-open-panel]'));
const backBtn = document.getElementById('back-btn');
const refreshBtn = document.getElementById('refresh-btn');
const retryBtn = document.getElementById('retry-btn');
const qualityGrid = document.getElementById('quality-grid');
const delayGrid = document.getElementById('delay-grid');
const sizeGrid = document.getElementById('size-grid');
const positionGrid = document.getElementById('position-grid');
const sessionMicToggle = document.getElementById('session-mic-toggle');
const metaQuality = document.getElementById('meta-quality');
const metaCamera = document.getElementById('meta-camera');
const metaDelay = document.getElementById('meta-delay');
const metaMic = document.getElementById('meta-mic');

const previewCtx = previewCanvas.getContext('2d');
const recordingCanvas = document.createElement('canvas');
const recordingCtx = recordingCanvas.getContext('2d', { alpha: false });

let studioSettings = { ...DEFAULT_STUDIO_SETTINGS };

let mediaRecorder = null;
let recordedChunks = [];
let cameraStream = null;
let micStream = null;
let composedStream = null;
let startTime = 0;
let drawFrameId = null;
let lastDrawTs = 0;
let timerInterval = null;

let isRecording = false;
let isStarting = false;
let isUploading = false;
let startAbortRequested = false;
let cancelledRecording = false;
let cameraResolutionLabel = '-';
let activeDrawerPanel = 'session';
let cameraEffectSupport = {
  nativeBlur: {
    supported: false,
    controllable: false,
    hasCapability: false,
    current: false
  }
};
let removeCameraEffectObserver = null;

function getIconMarkup(name, extraClass = '') {
  const className = extraClass ? `dock-icon ${extraClass}` : 'dock-icon';
  const icons = {
    micOn: '<svg viewBox="0 0 24 24"><rect x="9" y="3" width="6" height="11" rx="3"></rect><path d="M6 11a6 6 0 0 0 12 0"></path><path d="M12 17v4"></path><path d="M9 21h6"></path></svg>',
    micOff: '<svg viewBox="0 0 24 24"><rect x="9" y="3" width="6" height="11" rx="3"></rect><path d="M6 11a6 6 0 0 0 8.2 5.7"></path><path d="M12 17v4"></path><path d="M9 21h6"></path><path d="M4 4l16 16"></path></svg>',
    session: '<svg viewBox="0 0 24 24"><path d="M4 6h16"></path><circle cx="9" cy="6" r="1.7"></circle><path d="M4 12h16"></path><circle cx="15" cy="12" r="1.7"></circle><path d="M4 18h16"></path><circle cx="11" cy="18" r="1.7"></circle></svg>',
    settings: '<svg viewBox="0 0 24 24"><path d="M12 8.8a3.2 3.2 0 1 1 0 6.4 3.2 3.2 0 0 1 0-6.4z"></path><path d="M19.2 12a7.9 7.9 0 0 0-.1-1.2l2-1.5-2-3.4-2.4 1a7.8 7.8 0 0 0-2-.9l-.3-2.6H10l-.3 2.6a7.8 7.8 0 0 0-2 .9l-2.4-1-2 3.4 2 1.5A7.9 7.9 0 0 0 5.2 12c0 .4 0 .8.1 1.2l-2 1.5 2 3.4 2.4-1a7.8 7.8 0 0 0 2 .9l.3 2.6h4l.3-2.6a7.8 7.8 0 0 0 2-.9l2.4 1 2-3.4-2-1.5c.1-.4.1-.8.1-1.2z"></path></svg>',
    record: '<svg class="fill-shape" viewBox="0 0 24 24"><circle cx="12" cy="12" r="7"></circle></svg>',
    stop: '<svg class="fill-shape" viewBox="0 0 24 24"><rect x="7.5" y="7.5" width="9" height="9" rx="1.8"></rect></svg>',
    loading: '<svg class="spin" viewBox="0 0 24 24"><circle cx="12" cy="12" r="8"></circle><path d="M20 12a8 8 0 0 0-8-8"></path></svg>',
    clock: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="8"></circle><path d="M12 8v4l3 2"></path></svg>'
  };

  return `<span class="${className}" aria-hidden="true">${icons[name] || icons.session}</span>`;
}

function renderIconButton(button, iconName, label, title) {
  if (!button) return;
  button.innerHTML = getIconMarkup(iconName);
  if (label) button.setAttribute('aria-label', label);
  if (title) button.setAttribute('title', title);
}

function renderSceneTimer(value) {
  const timerValue = value || '00:00';
  sceneBtn.innerHTML = `${getIconMarkup('clock')}<span class="dock-timer">${timerValue}</span>`;
  sceneBtn.setAttribute('aria-label', `Таймер ${timerValue}`);
  sceneBtn.setAttribute('title', `Запись: ${timerValue}`);
}

init().catch((err) => {
  console.error('[Camera Studio] Init failed:', err);
  setStatus('error', 'Не удалось запустить студию');
  showToast('error', err?.message || 'Ошибка инициализации');
});

async function init() {
  await loadStudioSettings();
  renderSceneStrip();
  renderBackgroundControls();
  bindControls();
  applyControlState();
  updateSessionMeta();
  setDrawerPanel('session');
  syncRecordingResolution();

  qualityChip.textContent = `${runtimeSettings.quality}p`;
  delayChip.textContent = `Таймер: ${runtimeSettings.startDelay} сек`;

  syncPreviewResolution();
  window.addEventListener('resize', syncPreviewResolution);

  await startCameraPreview(true);
  startDrawLoop();
}

function normalizeQuality(value) {
  if (value === '720' || value === '1080' || value === '4k') {
    return value;
  }
  return '1080';
}

function sanitizeDelay(value) {
  const num = Number(value);
  if (!Number.isFinite(num)) return 0;
  if (num <= 0) return 0;
  if (num <= 3) return 3;
  if (num <= 5) return 5;
  return 10;
}

function normalizeCameraEffect(value) {
  void value;
  return CAMERA_EFFECTS.OFF;
}

async function loadStudioSettings() {
  try {
    const stored = await chrome.storage.local.get(STUDIO_SETTINGS_KEY);
    if (stored[STUDIO_SETTINGS_KEY] && typeof stored[STUDIO_SETTINGS_KEY] === 'object') {
      studioSettings = { ...DEFAULT_STUDIO_SETTINGS, ...stored[STUDIO_SETTINGS_KEY] };
    }
  } catch (err) {
    console.warn('[Camera Studio] Failed to load studio settings:', err);
    studioSettings = { ...DEFAULT_STUDIO_SETTINGS };
  }

  if (!BACKGROUND_PRESETS[studioSettings.background]) {
    studioSettings.background = DEFAULT_STUDIO_SETTINGS.background;
  }

  if (!SIZE_RATIO[studioSettings.cameraSize]) {
    studioSettings.cameraSize = DEFAULT_STUDIO_SETTINGS.cameraSize;
  }

  if (!['bubble', 'fullwidth'].includes(studioSettings.cameraLayout)) {
    studioSettings.cameraLayout = DEFAULT_STUDIO_SETTINGS.cameraLayout;
  }

  if (!['circle', 'rounded', 'square'].includes(studioSettings.cameraShape)) {
    studioSettings.cameraShape = DEFAULT_STUDIO_SETTINGS.cameraShape;
  }

  if (!['top', 'left', 'right'].includes(studioSettings.cameraPosition)) {
    studioSettings.cameraPosition = DEFAULT_STUDIO_SETTINGS.cameraPosition;
  }

  if (FRAME_PADDING_RATIO[studioSettings.framePadding] === undefined) {
    studioSettings.framePadding = DEFAULT_STUDIO_SETTINGS.framePadding;
  }

  studioSettings.cameraEffect = normalizeCameraEffect(studioSettings.cameraEffect);

  if (studioSettings.activeScene !== 'custom' && !SCENE_PRESETS[studioSettings.activeScene]) {
    studioSettings.activeScene = 'quick';
  }
}

async function saveStudioSettings() {
  try {
    await chrome.storage.local.set({ [STUDIO_SETTINGS_KEY]: studioSettings });
  } catch (err) {
    console.warn('[Camera Studio] Failed to save studio settings:', err);
  }
}

function bindControls() {
  backBtn.addEventListener('click', closeCurrentTab);
  refreshBtn.addEventListener('click', () => void startCameraPreview(true));
  retryBtn.addEventListener('click', () => void startCameraPreview(true));

  drawerToggle.addEventListener('click', () => {
    if (drawer.classList.contains('open')) {
      closeDrawer();
    } else {
      openDrawer('session');
    }
  });

  drawerClose.addEventListener('click', closeDrawer);
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && drawer.classList.contains('open')) {
      closeDrawer();
    }
  });

  settingsBtn.addEventListener('click', () => {
    if (isRecording || isStarting || isUploading) return;
    if (drawer.classList.contains('open')) {
      closeDrawer();
      return;
    }
    openDrawer(activeDrawerPanel || 'session');
  });

  drawerTabs.forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      setDrawerPanel(btn.dataset.openPanel || 'session');
      applyControlState();
    });
  });

  micBtn.addEventListener('click', toggleMic);
  if (sessionMicToggle) {
    sessionMicToggle.addEventListener('click', toggleMic);
  }
  recordBtn.addEventListener('click', () => void onRecordButtonClick());

  document.querySelectorAll('[data-shape]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      studioSettings.cameraShape = btn.dataset.shape;
      markSceneCustom();
      applyControlState();
      void saveStudioSettings();
    });
  });

  document.querySelectorAll('[data-size]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      studioSettings.cameraSize = btn.dataset.size;
      markSceneCustom();
      applyControlState();
      void saveStudioSettings();
    });
  });

  document.querySelectorAll('[data-position]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      studioSettings.cameraPosition = btn.dataset.position;
      markSceneCustom();
      applyControlState();
      void saveStudioSettings();
    });
  });

  document.querySelectorAll('[data-camera-layout]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      studioSettings.cameraLayout = btn.dataset.cameraLayout;
      markSceneCustom();
      applyControlState();
      void saveStudioSettings();
    });
  });

  document.querySelectorAll('[data-frame-padding]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      studioSettings.framePadding = btn.dataset.framePadding;
      markSceneCustom();
      applyControlState();
      void saveStudioSettings();
    });
  });

  document.querySelectorAll('[data-quality]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      const quality = normalizeQuality(btn.dataset.quality);
      if (quality === runtimeSettings.quality) return;
      runtimeSettings.quality = quality;
      syncRecordingResolution();
      applyControlState();
      void startCameraPreview(true);
    });
  });

  document.querySelectorAll('[data-delay]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (isRecording || isStarting || isUploading) return;
      runtimeSettings.startDelay = sanitizeDelay(btn.dataset.delay);
      applyControlState();
    });
  });

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (message.type === 'STOP_FROM_POPUP') {
      void stopRecordingFlow();
      sendResponse({ success: true });
      return true;
    }

    if (message.type === 'CANCEL_RECORDING') {
      void stopRecordingFlow({ cancelled: true });
      sendResponse({ success: true });
      return true;
    }

    return false;
  });

  window.addEventListener('beforeunload', () => {
    clearCameraEffectObserver();
    cleanupMedia({ keepCamera: false });
    if (drawFrameId) {
      cancelAnimationFrame(drawFrameId);
      drawFrameId = null;
    }
    window.removeEventListener('resize', syncPreviewResolution);
  });
}

function syncPreviewResolution() {
  if (!previewCanvas || !stageWrap) return;

  const rect = stageWrap.getBoundingClientRect();
  if (!rect.width || !rect.height) return;

  const dpr = window.devicePixelRatio || 1;
  const maxWidth = 2560;
  const maxHeight = 1440;

  const targetWidth = Math.max(640, Math.min(maxWidth, Math.round(rect.width * dpr)));
  const targetHeight = Math.max(360, Math.min(maxHeight, Math.round(rect.height * dpr)));

  if (previewCanvas.width !== targetWidth || previewCanvas.height !== targetHeight) {
    previewCanvas.width = targetWidth;
    previewCanvas.height = targetHeight;
  }
}

function syncRecordingResolution() {
  const config = QUALITY_CONFIG[runtimeSettings.quality] || QUALITY_CONFIG['1080'];
  if (recordingCanvas.width !== config.width || recordingCanvas.height !== config.height) {
    recordingCanvas.width = config.width;
    recordingCanvas.height = config.height;
  }
}

function closeCurrentTab() {
  chrome.tabs.getCurrent((tab) => {
    if (tab?.id) {
      chrome.tabs.remove(tab.id);
      return;
    }
    window.close();
  });
}

function setDrawerPanel(panel) {
  activeDrawerPanel = panel || 'session';
  drawerSections.forEach((section) => {
    const shouldShow = section.dataset.drawerPanel === activeDrawerPanel;
    section.hidden = !shouldShow;
  });
  drawerTabs.forEach((btn) => {
    const active = btn.dataset.openPanel === activeDrawerPanel;
    btn.classList.toggle('active', active);
    btn.setAttribute('aria-pressed', String(active));
  });
}

function openDrawer(panel) {
  setDrawerPanel(panel || activeDrawerPanel || 'session');
  drawer.classList.add('open');
  drawer.setAttribute('aria-hidden', 'false');
  drawerToggle.setAttribute('aria-expanded', 'true');
  settingsBtn.classList.add('active');
  settingsBtn.setAttribute('aria-pressed', 'true');
}

function closeDrawer() {
  drawer.classList.remove('open');
  drawer.setAttribute('aria-hidden', 'true');
  drawerToggle.setAttribute('aria-expanded', 'false');
  settingsBtn.classList.remove('active');
  settingsBtn.setAttribute('aria-pressed', 'false');
}

function renderSceneStrip() {
  const entries = Object.entries(SCENE_PRESETS);
  sceneStrip.innerHTML = entries.map(([key, preset]) => {
    const swatch = BACKGROUND_PRESETS[preset.background]?.preview || '#0f172a';
    return `
      <button class="scene-chip" data-scene="${key}" aria-pressed="false">
        <span class="scene-swatch" style="background:${swatch}"></span>
        <span>${preset.label}</span>
      </button>
    `;
  }).join('');

  sceneStrip.querySelectorAll('[data-scene]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const sceneKey = btn.dataset.scene;
      const preset = SCENE_PRESETS[sceneKey];
      if (!preset) return;

      studioSettings = {
        ...studioSettings,
        activeScene: sceneKey,
        background: preset.background,
        cameraLayout: preset.cameraLayout,
        cameraShape: preset.cameraShape,
        cameraSize: preset.cameraSize,
        cameraPosition: preset.cameraPosition,
        framePadding: preset.framePadding
      };

      applyControlState();
      void saveStudioSettings();
    });
  });
}

function renderBackgroundControls() {
  const html = Object.entries(BACKGROUND_PRESETS).map(([key, preset]) => {
    return `<button class="bg-btn" data-background="${key}" style="background:${preset.preview}" title="${preset.label}" aria-label="${preset.label}" aria-pressed="false"></button>`;
  }).join('');

  backgroundGrid.innerHTML = html;

  backgroundGrid.querySelectorAll('[data-background]').forEach((btn) => {
    btn.addEventListener('click', () => {
      studioSettings.background = btn.dataset.background;
      markSceneCustom();
      applyControlState();
      void saveStudioSettings();
    });
  });
}

function markSceneCustom() {
  studioSettings.activeScene = 'custom';
}

function applyControlState() {
  const controlsLocked = isRecording || isStarting || isUploading;
  const fullWidthMode = studioSettings.cameraLayout === 'fullwidth';

  sceneStrip.querySelectorAll('[data-scene]').forEach((btn) => {
    const isActive = btn.dataset.scene === studioSettings.activeScene;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked;
  });

  backgroundGrid.querySelectorAll('[data-background]').forEach((btn) => {
    const isActive = btn.dataset.background === studioSettings.background;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked;
  });

  document.querySelectorAll('[data-shape]').forEach((btn) => {
    const isActive = btn.dataset.shape === studioSettings.cameraShape;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked;
  });

  document.querySelectorAll('[data-size]').forEach((btn) => {
    const isActive = btn.dataset.size === studioSettings.cameraSize;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked || fullWidthMode;
  });

  document.querySelectorAll('[data-position]').forEach((btn) => {
    const isActive = btn.dataset.position === studioSettings.cameraPosition;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked || fullWidthMode;
  });

  document.querySelectorAll('[data-camera-layout]').forEach((btn) => {
    const isActive = btn.dataset.cameraLayout === studioSettings.cameraLayout;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked;
  });

  document.querySelectorAll('[data-frame-padding]').forEach((btn) => {
    const isActive = btn.dataset.framePadding === studioSettings.framePadding;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked;
  });

  document.querySelectorAll('[data-quality]').forEach((btn) => {
    const isActive = normalizeQuality(btn.dataset.quality) === runtimeSettings.quality;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked;
  });

  document.querySelectorAll('[data-delay]').forEach((btn) => {
    const isActive = sanitizeDelay(btn.dataset.delay) === runtimeSettings.startDelay;
    btn.classList.toggle('active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
    btn.disabled = controlsLocked;
  });

  renderIconButton(settingsBtn, 'settings', 'Настройки', 'Настройки');

  micBtn.classList.toggle('active', runtimeSettings.enableMic);
  renderIconButton(
    micBtn,
    runtimeSettings.enableMic ? 'micOn' : 'micOff',
    runtimeSettings.enableMic ? 'Микрофон включён' : 'Микрофон выключен',
    runtimeSettings.enableMic ? 'Микрофон включён' : 'Микрофон выключен'
  );
  micBtn.disabled = controlsLocked;
  micBtn.setAttribute('aria-pressed', String(runtimeSettings.enableMic));
  if (sessionMicToggle) {
    sessionMicToggle.textContent = runtimeSettings.enableMic ? 'Выключить микрофон' : 'Включить микрофон';
    sessionMicToggle.disabled = controlsLocked;
  }
  sceneBtn.classList.remove('active');
  sceneBtn.setAttribute('aria-pressed', 'false');
  sceneBtn.disabled = false;
  renderIconButton(sceneBtn, 'clock', 'Таймер', 'Таймер');
  sceneStrip.style.display = 'none';

  sizeGrid?.classList.toggle('is-disabled', fullWidthMode);
  positionGrid?.classList.toggle('is-disabled', fullWidthMode);

  qualityGrid?.classList.toggle('is-disabled', controlsLocked);
  delayGrid?.classList.toggle('is-disabled', controlsLocked);
  settingsBtn.classList.toggle('active', drawer.classList.contains('open'));
  settingsBtn.setAttribute('aria-pressed', String(drawer.classList.contains('open')));
  settingsBtn.disabled = controlsLocked;

  updateSessionMeta();
  updateRecordButtonState();
}

function updateSessionMeta() {
  metaQuality.textContent = `${runtimeSettings.quality}p`;
  metaCamera.textContent = cameraResolutionLabel;
  metaDelay.textContent = `${runtimeSettings.startDelay} сек`;
  metaMic.textContent = runtimeSettings.enableMic ? 'Включён' : 'Выключен';
  qualityChip.textContent = `${runtimeSettings.quality}p`;
  cameraChip.textContent = `Камера: ${cameraResolutionLabel}`;
  delayChip.textContent = `Таймер: ${runtimeSettings.startDelay} сек`;
}

function showToast(type, message) {
  const target = type === 'warning' ? warningToast : errorToast;
  target.textContent = message;
  target.classList.add('active');
}

function clearToast(type) {
  const target = type === 'warning' ? warningToast : errorToast;
  target.textContent = '';
  target.classList.remove('active');
}

function clearAllToasts() {
  clearToast('warning');
  clearToast('error');
}

function setStatus(kind, text) {
  statusChip.textContent = text;
  statusChip.classList.remove('recording', 'uploading', 'error');

  if (kind === 'recording') statusChip.classList.add('recording');
  if (kind === 'uploading') statusChip.classList.add('uploading');
  if (kind === 'error') statusChip.classList.add('error');

  updateRecordButtonState();
}

function updateRecordButtonState() {
  recordBtn.classList.remove('recording', 'uploading');
  const compactControlMode = isRecording || isStarting || isUploading;
  dock?.classList.toggle('recording-mode', compactControlMode);

  if (isUploading) {
    renderIconButton(sceneBtn, 'loading', 'Загрузка', 'Загрузка');
    renderIconButton(recordBtn, 'loading', 'Загрузка', 'Загрузка');
    recordBtn.classList.add('uploading');
    recordBtn.disabled = true;
    return;
  }

  if (isRecording) {
    renderSceneTimer(timerChip.textContent || '00:00');
    renderIconButton(recordBtn, 'stop', 'Остановить запись', 'Остановить запись');
    recordBtn.classList.add('recording');
    recordBtn.disabled = false;
    return;
  }

  if (isStarting) {
    renderIconButton(sceneBtn, 'clock', 'Таймер старта', 'Таймер старта');
    renderIconButton(recordBtn, 'stop', 'Отменить старт', 'Отменить старт');
    recordBtn.disabled = false;
    return;
  }

  renderIconButton(sceneBtn, 'clock', 'Таймер', 'Таймер');
  renderIconButton(recordBtn, 'record', 'Начать запись', 'Начать запись');
  recordBtn.disabled = false;
}

function toggleMic() {
  if (isRecording || isStarting || isUploading) {
    return;
  }

  runtimeSettings.enableMic = !runtimeSettings.enableMic;
  applyControlState();
}

function getCameraVideoConstraints() {
  const target = QUALITY_CONFIG[runtimeSettings.quality] || QUALITY_CONFIG['1080'];
  const idealWidth = Math.max(1920, target.width);
  const idealHeight = Math.max(1080, target.height);

  return {
    facingMode: 'user',
    width: { ideal: idealWidth, min: 640 },
    height: { ideal: idealHeight, min: 360 },
    aspectRatio: { ideal: 16 / 9 },
    frameRate: { ideal: 30, max: 60 }
  };
}

async function ensureVideoReady(videoElement) {
  if (!videoElement) return;
  if (videoElement.readyState >= 2 && videoElement.videoWidth > 0 && videoElement.videoHeight > 0) {
    return;
  }

  await new Promise((resolve) => {
    let resolved = false;

    const finish = () => {
      if (resolved) return;
      resolved = true;
      videoElement.removeEventListener('loadedmetadata', onReady);
      videoElement.removeEventListener('canplay', onReady);
      resolve();
    };

    const onReady = () => finish();

    videoElement.addEventListener('loadedmetadata', onReady, { once: true });
    videoElement.addEventListener('canplay', onReady, { once: true });
    setTimeout(finish, 1000);
  });
}

function updateCameraResolutionLabel(width, height) {
  if (width > 0 && height > 0) {
    cameraResolutionLabel = `${width}x${height}`;
  } else {
    cameraResolutionLabel = '-';
  }
  updateSessionMeta();
}

function getCameraVideoTrack() {
  if (!cameraStream) return null;
  const tracks = cameraStream.getVideoTracks();
  return tracks?.[0] || null;
}

function clearCameraEffectObserver() {
  removeCameraEffectObserver = null;
}

function ensureSoftwareBlurProcessor() {
  return null;
}

async function setSoftwareBlurEnabled(enabled) {
  void enabled;
  return true;
}

function getCameraRenderSource() {
  return cameraVideo;
}

function refreshCameraEffectSupport(track) {
  void track;
  cameraEffectSupport = {
    nativeBlur: {
      supported: false,
      controllable: false,
      hasCapability: false,
      current: false
    }
  };
  return cameraEffectSupport;
}

function attachCameraEffectObserver(track) {
  void track;
  clearCameraEffectObserver();
}

async function applyCameraEffect(options = {}) {
  void options;
  const track = getCameraVideoTrack();
  if (!track) return;
  await setSoftwareBlurEnabled(false);
  studioSettings.cameraEffect = CAMERA_EFFECTS.OFF;
  if (CameraEffectsApi && typeof CameraEffectsApi.applyEffect === 'function') {
    try {
      await CameraEffectsApi.applyEffect(track, CAMERA_EFFECTS.OFF);
    } catch (_err) {
      // no-op
    }
  }

  applyControlState();
}

async function getMicrophoneStreamWithFallback() {
  const attempts = [
    {
      audio: {
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true
      }
    },
    { audio: true }
  ];

  let lastError = null;
  for (const constraints of attempts) {
    try {
      return await navigator.mediaDevices.getUserMedia(constraints);
    } catch (err) {
      lastError = err;
    }
  }

  throw lastError || new Error('Микрофон недоступен');
}

async function onRecordButtonClick() {
  if (isUploading) return;

  if (isRecording) {
    await stopRecordingFlow();
    return;
  }

  if (isStarting && !isRecording) {
    startAbortRequested = true;
    isStarting = false;
    countdownOverlay.classList.remove('active');
    setStatus('ready', 'Старт отменён. Готов к записи.');
    updateRecordButtonState();
    return;
  }

  await startRecordingFlow();
}

async function startCameraPreview(forceRestart = false) {
  clearToast('error');

  if (forceRestart && cameraStream) {
    await setSoftwareBlurEnabled(false);
    clearCameraEffectObserver();
    cameraStream.getTracks().forEach((track) => track.stop());
    cameraStream = null;
  }

  if (cameraStream) {
    cameraMissing.classList.remove('active');
    return;
  }

  try {
    cameraStream = await navigator.mediaDevices.getUserMedia({
      video: getCameraVideoConstraints(),
      audio: false
    });

    cameraVideo.srcObject = cameraStream;
    await cameraVideo.play().catch(() => {});
    await ensureVideoReady(cameraVideo);

    const [videoTrack] = cameraStream.getVideoTracks();
    if (videoTrack) {
      const target = QUALITY_CONFIG[runtimeSettings.quality] || QUALITY_CONFIG['1080'];
      try {
        await videoTrack.applyConstraints({
          width: { ideal: Math.max(target.width, 1920) },
          height: { ideal: Math.max(target.height, 1080) },
          frameRate: { ideal: 30 }
        });
      } catch (err) {
        console.warn('[Camera Studio] Unable to apply HD constraints:', err);
      }

      const settings = videoTrack.getSettings();
      updateCameraResolutionLabel(settings.width || cameraVideo.videoWidth, settings.height || cameraVideo.videoHeight);
      if ((settings.width || 0) < 640) {
        showToast('warning', 'Низкое разрешение камеры. Проверьте настройки устройства и освещение.');
      }

      refreshCameraEffectSupport(videoTrack);
      attachCameraEffectObserver(videoTrack);
      await applyCameraEffect({ silent: true });

      videoTrack.onended = () => {
        void setSoftwareBlurEnabled(false);
        clearCameraEffectObserver();
        cameraStream = null;
        cameraEffectSupport = {
          nativeBlur: {
            supported: false,
            controllable: false,
            hasCapability: false,
            current: false
          }
        };
        updateCameraResolutionLabel(0, 0);
        cameraMissing.classList.add('active');
        applyControlState();
        if (isRecording) {
          void stopRecordingFlow({ cancelled: true });
          return;
        }
        setStatus('error', 'Камера отключилась');
        showToast('error', 'Камера остановилась. Нажмите «Обновить камеру».');
      };
    }

    cameraMissing.classList.remove('active');
    if (!isRecording && !isStarting && !isUploading) {
      setStatus('ready', 'Готово. Нажми «Запись» и говори.');
    }
  } catch (err) {
    console.error('[Camera Studio] Camera access failed:', err);
    await setSoftwareBlurEnabled(false);
    clearCameraEffectObserver();
    cameraEffectSupport = {
      nativeBlur: {
        supported: false,
        controllable: false,
        hasCapability: false,
        current: false
      }
    };
    updateCameraResolutionLabel(0, 0);
    cameraMissing.classList.add('active');
    applyControlState();
    setStatus('error', 'Камера недоступна');
    showToast('error', 'Нет доступа к камере. Разрешите доступ и попробуйте снова.');
  }
}

function startDrawLoop() {
  const loop = (ts) => {
    if (ts - lastDrawTs >= 33) {
      if (previewCtx) {
        drawCompositeFrame(previewCtx, previewCanvas.width, previewCanvas.height);
      }
      if (recordingCtx) {
        drawCompositeFrame(recordingCtx, recordingCanvas.width, recordingCanvas.height);
      }
      lastDrawTs = ts;
    }

    drawFrameId = requestAnimationFrame(loop);
  };

  drawFrameId = requestAnimationFrame(loop);
}

function drawCompositeFrame(ctx, width, height) {
  drawBackground(ctx, width, height);

  const source = getCameraRenderSource();
  const sourceWidth = source === cameraVideo
    ? (cameraVideo.videoWidth || 0)
    : (source?.width || 0);
  const sourceHeight = source === cameraVideo
    ? (cameraVideo.videoHeight || 0)
    : (source?.height || 0);

  if (!source || sourceWidth <= 0 || sourceHeight <= 0 || (source === cameraVideo && cameraVideo.readyState < 2)) {
    drawCameraPlaceholder(ctx, width, height);
    return;
  }

  if (studioSettings.cameraLayout === 'fullwidth') {
    const padRatio = FRAME_PADDING_RATIO[studioSettings.framePadding] ?? FRAME_PADDING_RATIO.M;
    const inset = Math.round(Math.min(width, height) * padRatio);
    const frameX = inset;
    const frameY = inset;
    const frameWidth = Math.max(2, width - inset * 2);
    const frameHeight = Math.max(2, height - inset * 2);
    const frameRadius = Math.max(16, Math.round(Math.min(frameWidth, frameHeight) * 0.04));

    ctx.save();
    ctx.beginPath();
    drawRoundedRectPath(ctx, frameX, frameY, frameWidth, frameHeight, frameRadius);
    ctx.clip();
    drawVideoCoverMirrored(ctx, source, frameX, frameY, frameWidth, frameHeight);
    ctx.restore();
    return;
  }

  const sizeRatio = SIZE_RATIO[studioSettings.cameraSize] || SIZE_RATIO.M;
  const bubbleSize = Math.round(Math.min(width, height) * sizeRatio);
  const marginX = Math.round(width * 0.06);
  const verticalCenter = Math.round((height - bubbleSize) / 2);

  let x = marginX;
  let y = verticalCenter;

  if (studioSettings.cameraPosition === 'top') {
    x = Math.round((width - bubbleSize) / 2);
    y = Math.round(height * 0.08);
  } else if (studioSettings.cameraPosition === 'right') {
    x = Math.round(width - bubbleSize - marginX);
  }

  ctx.save();
  applyCameraPath(ctx, x, y, bubbleSize, studioSettings.cameraShape);
  ctx.clip();
  drawVideoCoverMirrored(ctx, source, x, y, bubbleSize, bubbleSize);
  ctx.restore();
}

function drawVideoCoverMirrored(ctx, source, dx, dy, dw, dh) {
  const srcWidth = source.videoWidth || source.width || dw;
  const srcHeight = source.videoHeight || source.height || dh;

  let sx = 0;
  let sy = 0;
  let sw = srcWidth;
  let sh = srcHeight;

  const srcAspect = srcWidth / srcHeight;
  const dstAspect = dw / dh;

  if (srcAspect > dstAspect) {
    sw = srcHeight * dstAspect;
    sx = (srcWidth - sw) / 2;
  } else if (srcAspect < dstAspect) {
    sh = srcWidth / dstAspect;
    sy = (srcHeight - sh) / 2;
  }

  ctx.imageSmoothingEnabled = true;
  ctx.imageSmoothingQuality = 'high';
  ctx.translate(dx + dw, dy);
  ctx.scale(-1, 1);
  ctx.drawImage(source, sx, sy, sw, sh, 0, 0, dw, dh);
}

function drawBackground(ctx, width, height) {
  const preset = BACKGROUND_PRESETS[studioSettings.background] || BACKGROUND_PRESETS['warm-sunset'];

  if (preset.type === 'gradient') {
    const gradient = ctx.createLinearGradient(0, 0, width, height);
    gradient.addColorStop(0, preset.colors[0]);
    gradient.addColorStop(1, preset.colors[1]);
    ctx.fillStyle = gradient;
  } else {
    ctx.fillStyle = preset.color;
  }

  ctx.fillRect(0, 0, width, height);
}

function drawCameraPlaceholder(ctx, width, height) {
  ctx.fillStyle = 'rgba(2, 6, 23, 0.2)';
  ctx.fillRect(0, 0, width, height);

  ctx.fillStyle = 'rgba(241, 245, 249, 0.88)';
  ctx.font = `600 ${Math.max(22, Math.round(width * 0.02))}px Inter`;
  ctx.textAlign = 'center';
  ctx.fillText('Подключаем камеру', width / 2, height / 2);
}

function applyCameraPath(ctx, x, y, size, shape) {
  ctx.beginPath();

  if (shape === 'circle') {
    ctx.arc(x + size / 2, y + size / 2, size / 2, 0, Math.PI * 2);
    return;
  }

  if (shape === 'rounded') {
    drawRoundedRectPath(ctx, x, y, size, size, Math.max(16, Math.round(size * 0.16)));
    return;
  }

  ctx.rect(x, y, size, size);
}

function drawRoundedRectPath(ctx, x, y, width, height, radius) {
  const r = Math.min(radius, width / 2, height / 2);
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + width, y, x + width, y + height, r);
  ctx.arcTo(x + width, y + height, x, y + height, r);
  ctx.arcTo(x, y + height, x, y, r);
  ctx.arcTo(x, y, x + width, y, r);
  ctx.closePath();
}

async function startRecordingFlow() {
  clearAllToasts();

  if (!cameraStream) {
    await startCameraPreview(true);
  }

  if (!cameraStream) {
    setStatus('error', 'Камера не готова');
    showToast('error', 'Не получилось подключить камеру. Нажмите «Обновить камеру».');
    return;
  }

  isStarting = true;
  startAbortRequested = false;
  setStatus('ready', runtimeSettings.startDelay > 0 ? `Старт через ${runtimeSettings.startDelay} сек` : 'Запускаем запись');
  updateRecordButtonState();

  if (runtimeSettings.startDelay > 0) {
    const done = await runCountdown(runtimeSettings.startDelay);
    if (!done) {
      setStatus('ready', 'Старт отменён. Готов к записи.');
      return;
    }
  }

  try {
    await beginMediaRecorder();
    isStarting = false;
    isRecording = true;
    startAbortRequested = false;

    startTime = Date.now();
    timerChip.textContent = '00:00';

    setStatus('recording', 'Запись идёт. Говори в камеру.');
    chrome.runtime.sendMessage({ type: 'CAMERA_RECORDING_STARTED' });
    chrome.runtime.sendMessage({ type: 'TIMER_UPDATE', time: '00:00' });

    timerInterval = setInterval(() => {
      const elapsed = Date.now() - startTime;
      const formatted = formatTime(elapsed);
      timerChip.textContent = formatted;
      renderSceneTimer(formatted);
      chrome.runtime.sendMessage({ type: 'TIMER_UPDATE', time: formatted });
    }, 1000);
  } catch (err) {
    console.error('[Camera Studio] Failed to start recording:', err);
    isStarting = false;
    setStatus('error', 'Не удалось начать запись');
    showToast('error', err?.message || 'Ошибка старта записи');
  } finally {
    updateRecordButtonState();
  }
}

async function runCountdown(seconds) {
  countdownOverlay.classList.add('active');

  for (let current = seconds; current > 0; current -= 1) {
    countdownOverlay.textContent = String(current);
    await sleep(1000);

    if (startAbortRequested) {
      countdownOverlay.classList.remove('active');
      isStarting = false;
      updateRecordButtonState();
      return false;
    }
  }

  countdownOverlay.classList.remove('active');
  return true;
}

async function beginMediaRecorder() {
  const config = QUALITY_CONFIG[runtimeSettings.quality] || QUALITY_CONFIG['1080'];

  if (recordingCanvas.width !== config.width || recordingCanvas.height !== config.height) {
    recordingCanvas.width = config.width;
    recordingCanvas.height = config.height;
  }

  await ensureVideoReady(cameraVideo);

  composedStream = recordingCanvas.captureStream(30);

  clearToast('warning');
  if (runtimeSettings.enableMic) {
    try {
      micStream = await getMicrophoneStreamWithFallback();

      micStream.getAudioTracks().forEach((track) => {
        composedStream.addTrack(track);
      });
    } catch (err) {
      console.warn('[Camera Studio] Microphone denied:', err);
      runtimeSettings.enableMic = false;
      applyControlState();
      showToast('warning', 'Микрофон недоступен. Переключил запись в режим без звука.');
      micStream = null;
    }
  }

  const mimeType = MediaRecorder.isTypeSupported('video/webm;codecs=vp9')
    ? 'video/webm;codecs=vp9'
    : 'video/webm';

  mediaRecorder = new MediaRecorder(composedStream, {
    mimeType,
    videoBitsPerSecond: config.bitrate,
    audioBitsPerSecond: 128000
  });

  recordedChunks = [];

  mediaRecorder.ondataavailable = (event) => {
    if (event.data.size > 0) {
      recordedChunks.push(event.data);
    }
  };

  mediaRecorder.onstop = () => void handleRecordingStop();
  mediaRecorder.onerror = (event) => {
    console.error('[Camera Studio] MediaRecorder error:', event?.error || event);
  };

  mediaRecorder.start(1000);
}

async function stopRecordingFlow(options = {}) {
  const shouldCancel = !!options.cancelled;

  if (isStarting && !isRecording) {
    startAbortRequested = true;
    isStarting = false;
    countdownOverlay.classList.remove('active');
    setStatus('ready', 'Старт отменён. Готов к записи.');
    updateRecordButtonState();
    return;
  }

  if (!mediaRecorder || mediaRecorder.state === 'inactive') {
    if (shouldCancel) {
      chrome.runtime.sendMessage({ type: 'CAMERA_RECORDING_STOPPED' });
    }
    return;
  }

  cancelledRecording = shouldCancel;

  try {
    if (mediaRecorder.state === 'recording') {
      try {
        mediaRecorder.requestData();
      } catch (err) {
        console.warn('[Camera Studio] requestData failed before stop:', err);
      }
    }
    mediaRecorder.stop();
  } catch (err) {
    console.error('[Camera Studio] Stop failed:', err);
    setStatus('error', 'Не удалось остановить запись');
    showToast('error', 'Ошибка остановки записи');
  }
}

async function handleRecordingStop() {
  if (timerInterval) {
    clearInterval(timerInterval);
    timerInterval = null;
  }

  isStarting = false;
  isRecording = false;

  cleanupMedia({ keepCamera: true });

  if (cancelledRecording) {
    cancelledRecording = false;
    recordedChunks = [];
    timerChip.textContent = '00:00';
    setStatus('ready', 'Запись отменена. Можно начать снова.');
    chrome.runtime.sendMessage({ type: 'CAMERA_RECORDING_STOPPED' });
    updateRecordButtonState();
    return;
  }

  const blob = new Blob(recordedChunks, { type: 'video/webm' });
  recordedChunks = [];

  if (!blob.size) {
    setStatus('error', 'Не удалось сохранить видео');
    showToast('error', 'Файл записи пустой. Попробуйте ещё раз.');
    chrome.runtime.sendMessage({ type: 'RECORDING_STOPPED' });
    updateRecordButtonState();
    return;
  }

  isUploading = true;
  setStatus('uploading', 'Загружаем видео и готовим ссылку');
  updateRecordButtonState();

  try {
    const durationSeconds = Math.floor((Date.now() - startTime) / 1000);
    const filename = `recording_${Date.now()}.webm`;
    const authData = await getBoxAuthData();

    // 1. Create record immediately
    const initResponse = await fetchWithTimeout(`${authData.apiBaseUrl}/api/extension/uploads/init`, {
      method: 'POST',
      headers: { 'Authorization': `Bearer ${authData.accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: filename.replace(/\.[^/.]+$/, ''),
        originalFilename: filename,
        mimeType: blob.type || 'video/webm',
        fileSizeBytes: blob.size,
        durationSeconds: durationSeconds ?? null,
        source: 'extension'
      })
    }, UPLOAD_TIMEOUT_MS);
    const uploadSession = await readBoxJson(initResponse, 'box_upload_init');

    if (!uploadSession?.video?.id) throw new Error('Failed to create video record');

    // 2. Redirect immediately
    chrome.runtime.sendMessage({ type: 'OPEN_QREATA_PAGE', path: `/share/${uploadSession.video.id}` });
    setStatus('ready', 'Видео создано. Загрузка продолжается в фоне.');

    // 3. Upload in background
    const totalParts = Math.max(1, Math.ceil(blob.size / uploadSession.partSizeBytes));
    for (let index = 0; index < totalParts; index += 1) {
      const partNumber = index + 1;
      const chunk = blob.slice(index * uploadSession.partSizeBytes, Math.min(blob.size, (index + 1) * uploadSession.partSizeBytes));
      await fetchWithTimeout(
        `${authData.apiBaseUrl}/api/extension/uploads/${uploadSession.uploadId}/part?partNumber=${partNumber}`,
        { method: 'PUT', headers: { 'Authorization': `Bearer ${authData.accessToken}`, 'Content-Type': 'application/octet-stream' }, body: chunk },
        UPLOAD_TIMEOUT_MS
      );
    }
    await fetchWithTimeout(
      `${authData.apiBaseUrl}/api/extension/uploads/${uploadSession.uploadId}/complete`,
      { method: 'POST', headers: { 'Authorization': `Bearer ${authData.accessToken}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ expectedPartCount: totalParts }) },
      UPLOAD_TIMEOUT_MS
    );
    await chrome.runtime.sendMessage({ type: 'INVALIDATE_LIMITS_CACHE' });
  } catch (err) {
    console.error('[Camera Studio] Upload error:', err);
    setStatus('error', 'Загрузка не завершилась. Можно перезаписать.');
    showToast('error', err?.message || 'Ошибка загрузки');
  } finally {
    isUploading = false;
    timerChip.textContent = '00:00';
    chrome.runtime.sendMessage({ type: 'RECORDING_STOPPED' });
    updateRecordButtonState();
  }
}

function cleanupMedia({ keepCamera }) {
  if (!keepCamera && cameraStream) {
    void setSoftwareBlurEnabled(false);
    clearCameraEffectObserver();
    cameraStream.getTracks().forEach((track) => track.stop());
    cameraStream = null;
    cameraVideo.srcObject = null;
    cameraEffectSupport = {
      nativeBlur: {
        supported: false,
        controllable: false,
        hasCapability: false,
        current: false
      }
    };
    updateCameraResolutionLabel(0, 0);
  }

  if (micStream) {
    micStream.getTracks().forEach((track) => track.stop());
    micStream = null;
  }

  if (composedStream) {
    composedStream.getTracks().forEach((track) => track.stop());
    composedStream = null;
  }

  mediaRecorder = null;
}

function formatTime(ms) {
  const seconds = Math.floor(ms / 1000);
  const minutes = Math.floor(seconds / 60);
  const remain = seconds % 60;
  return `${minutes.toString().padStart(2, '0')}:${remain.toString().padStart(2, '0')}`;
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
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

    if (
      parsedUploadUrl.hostname === parsedBaseUrl.hostname &&
      parsedUploadUrl.origin !== parsedBaseUrl.origin
    ) {
      parsedUploadUrl.protocol = parsedBaseUrl.protocol;
      parsedUploadUrl.port = parsedBaseUrl.port;
      return parsedUploadUrl.toString();
    }

    return parsedUploadUrl.toString();
  } catch (_err) {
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

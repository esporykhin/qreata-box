// Настройки
let settings = {
  source: 'screen',
  quality: '1080',
  enableMic: true,
  enableCamera: false,
  startDelay: 0
};

// DOM - Main
const mainContent = document.getElementById('main-content');
const recordBtn = document.getElementById('record-btn');
const cameraOnlyBtn = document.getElementById('camera-only-btn');
const stopBtn = document.getElementById('stop-btn');
const settingsDiv = document.getElementById('settings');
const recordingStatus = document.getElementById('recording-status');
const timerEl = document.getElementById('timer');
const micToggle = document.getElementById('mic-toggle');
const cameraToggle = document.getElementById('camera-toggle');

// DOM - Auth Bar
const authBar = document.getElementById('auth-bar');
const authGuest = document.getElementById('auth-guest');
const authUser = document.getElementById('auth-user');
const userEmailEl = document.getElementById('user-email');
const loginBtnHeader = document.getElementById('login-btn-header');
const logoutBtn = document.getElementById('logout-btn');

// DOM - Auth Panel
const authPanel = document.getElementById('auth-panel');
const authTabs = document.querySelectorAll('.auth-tab');
const loginForm = document.getElementById('login-form');
const registerForm = document.getElementById('register-form');
const authMessage = document.getElementById('auth-message');
const authBack = document.getElementById('auth-back');
const AUTH_SESSION_KEY = 'sr_auth_session';

// Инициализация
document.addEventListener('DOMContentLoaded', async () => {
  await loadSettings();
  await applyDefaultQualityLocks();
  updateUI();

  await hydrateAuthStateFromCache();

  await Promise.all([
    checkRecordingState(),
    checkAuthState()
  ]);

  setupListeners();
  
  // Показываем оверлей сразу для настройки страницы
  await showOverlay();
});

async function applyDefaultQualityLocks() {
  unlockAllQualityButtons();
}

function unlockAllQualityButtons() {
  document.querySelectorAll('.sr-quality-btn').forEach(btn => {
    btn.classList.remove('disabled');
    btn.title = '';
  });
}

function block4KByDefault() {
  console.log('[block4KByDefault] Starting, current quality:', settings.quality);
  
  // Блокируем 1080p
  const btn1080 = document.querySelector('.sr-quality-btn[data-quality="1080"]');
  if (btn1080) {
    btn1080.classList.add('disabled');
    btn1080.title = 'Недоступно в текущей конфигурации';
    console.log('[block4KByDefault] 1080p blocked');
  }
  
  // Блокируем 4K
  const btn4k = document.querySelector('.sr-quality-btn[data-quality="4k"]');
  if (btn4k) {
    btn4k.classList.add('disabled');
    btn4k.title = 'Недоступно в текущей конфигурации';
    console.log('[block4KByDefault] 4K blocked');
  }
  
  // Если выбрано недоступное качество — переключаем на 720p
  if (settings.quality === '1080' || settings.quality === '4k') {
    console.log('[block4KByDefault] Switching from', settings.quality, 'to 720');
    settings.quality = '720';
    chrome.storage.local.set({ sr_settings: settings });
  }
  
  console.log('[block4KByDefault] Done, quality now:', settings.quality);
}

function normalizeQualityFromApi(value) {
  if (typeof value !== 'string') {
    return null;
  }

  const quality = value.trim().toLowerCase();
  if (quality === '720' || quality === '720p' || quality === 'hd') return '720';
  if (quality === '1080' || quality === '1080p' || quality === 'fullhd' || quality === 'full hd') return '1080';
  if (quality === '4k' || quality === '2160' || quality === '2160p' || quality === 'uhd') return '4k';
  return null;
}

// Обновление кнопок качества по лимитам от API
function updateQualityButtons(limits) {
  if (limits?.reason === 'VIDEO_LIMIT_REACHED') {
    // Для зарегистрированных лимит количества видео не должен резать качество.
    console.warn('[Limits] Ignoring VIDEO_LIMIT_REACHED for quality controls:', limits);
    unlockAllQualityButtons();
    return;
  }

  const rawMaxQuality = limits?.limits?.maxQuality
    ?? limits?.limits?.max_quality
    ?? limits?.maxQuality
    ?? limits?.max_quality
    ?? limits?.plan?.maxQuality
    ?? limits?.plan?.max_quality
    ?? limits?.plan?.limits?.maxQuality
    ?? limits?.plan?.limits?.max_quality;

  const maxQuality = normalizeQualityFromApi(rawMaxQuality);
  if (!maxQuality) {
    console.log('[Limits] No valid maxQuality in response, keeping default blocks. Raw value:', rawMaxQuality);
    return;
  }

  const qualityMap = { '720': 0, '1080': 1, '4k': 2 };
  const maxIndex = qualityMap[maxQuality];

  console.log('[Limits] maxQuality from API:', rawMaxQuality, 'normalized:', maxQuality, 'maxIndex:', maxIndex);
  
  document.querySelectorAll('.sr-quality-btn').forEach(btn => {
    const quality = btn.dataset.quality; // '720', '1080', '4k'
    const qualityIndex = qualityMap[quality];
    
    console.log(`[Limits] Button ${quality}: index=${qualityIndex}, maxIndex=${maxIndex}, shouldBlock=${qualityIndex > maxIndex}`);
    
    if (qualityIndex > maxIndex) {
      // Блокируем качество выше разрешённого
      btn.classList.add('disabled');
      btn.title = 'Недоступно в текущей конфигурации';
      
      // Если выбрано недоступное качество — переключаем на максимальное
      if (btn.classList.contains('active')) {
        btn.classList.remove('active');
        const maxBtn = document.querySelector(`.sr-quality-btn[data-quality="${maxQuality}"]`);
        if (maxBtn) {
          maxBtn.classList.add('active');
          settings.quality = maxQuality;
          saveSettings();
        }
      }
    } else {
      // Разблокируем качество в пределах тарифа
      btn.classList.remove('disabled');
      btn.title = '';
    }
  });
}

async function loadSettings() {
  const stored = await chrome.storage.local.get('sr_settings');
  if (stored.sr_settings) {
    settings = { ...settings, ...stored.sr_settings };
  }
  // НЕ вызываем updateUI здесь — вызовем после block4KByDefault
}

async function saveSettings() {
  await chrome.storage.local.set({ sr_settings: settings });
}

function updateUI() {
  // Source buttons
  document.querySelectorAll('.sr-source-btn').forEach(btn => {
    btn.classList.toggle('active', btn.dataset.source === settings.source);
  });
  
  // Quality buttons - не ставим active на disabled
  document.querySelectorAll('.sr-quality-btn').forEach(btn => {
    const isSelected = btn.dataset.quality === settings.quality;
    const isDisabled = btn.classList.contains('disabled');
    const shouldBeActive = isSelected && !isDisabled;
    console.log(`[updateUI] ${btn.dataset.quality}: selected=${isSelected}, disabled=${isDisabled}, active=${shouldBeActive}`);
    btn.classList.toggle('active', shouldBeActive);
  });
  
  // Toggle switches
  if (micToggle) micToggle.checked = settings.enableMic;
  if (cameraToggle) cameraToggle.checked = settings.enableCamera;
  
  // Timer select
  const timerSelect = document.getElementById('timer-select');
  if (timerSelect) timerSelect.value = settings.startDelay.toString();
}

function setupListeners() {
  // Source buttons
  document.querySelectorAll('.sr-source-btn').forEach(btn => {
    btn.addEventListener('click', () => {
      document.querySelectorAll('.sr-source-btn').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      settings.source = btn.dataset.source;
      saveSettings();
    });
  });

  // Quality buttons - проверяем disabled
  document.querySelectorAll('.sr-quality-btn').forEach(btn => {
    btn.addEventListener('click', () => {
      // Не даём кликать на заблокированные
      if (btn.classList.contains('disabled')) {
        return;
      }
      document.querySelectorAll('.sr-quality-btn').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      settings.quality = btn.dataset.quality;
      saveSettings();
    });
  });

  // Toggle switches
  if (micToggle) {
    micToggle.addEventListener('change', function() {
      settings.enableMic = this.checked;
      saveSettings();
    });
  }

  if (cameraToggle) {
    cameraToggle.addEventListener('change', function() {
      settings.enableCamera = this.checked;
      saveSettings();
      updateOverlay();
    });
  }

  // Timer select
  const timerSelect = document.getElementById('timer-select');
  if (timerSelect) {
    timerSelect.addEventListener('change', function() {
      settings.startDelay = parseInt(this.value);
      saveSettings();
    });
  }

  // recordBtn обрабатывается через onclick в updateRecordButtonState
  cameraOnlyBtn?.addEventListener('click', openCameraStudio);
  stopBtn.addEventListener('click', stopRecording);

  // Auth listeners
  loginBtnHeader.addEventListener('click', showAuthPanel);
  logoutBtn.addEventListener('click', handleLogout);
  authBack.addEventListener('click', hideAuthPanel);
  document.getElementById('my-videos-btn')?.addEventListener('click', openQreataApp);

  // Auth tabs
  authTabs.forEach(tab => {
    tab.addEventListener('click', () => {
      const tabName = tab.dataset.tab;
      authTabs.forEach(t => t.classList.remove('active'));
      tab.classList.add('active');
      
      if (tabName === 'login') {
        loginForm.classList.add('active');
        registerForm.classList.remove('active');
      } else {
        loginForm.classList.remove('active');
        registerForm.classList.add('active');
      }
      hideMessage();
    });
  });

  // Auth forms
  loginForm.addEventListener('submit', handleLogin);
  registerForm.addEventListener('submit', handleRegister);
  
  document.getElementById('limit-upgrade-btn')?.addEventListener('click', openUpgradePage);
  document.getElementById('limit-close-btn')?.addEventListener('click', hideLimitModal);

  // Close modals on backdrop click
  document.getElementById('limit-modal')?.addEventListener('click', (event) => {
    if (event.target?.id === 'limit-modal') hideLimitModal();
  });

  // Close modals on Escape
  document.addEventListener('keydown', (event) => {
    if (event.key !== 'Escape') return;
    hideLimitModal();
  });
}

// Auth functions
async function checkAuthState() {
  try {
    const response = await chrome.runtime.sendMessage({ type: 'AUTH_GET_USER' });
    const user = response.user;

    updateAuthUI(user);
    updateRecordButtonState(user);

    if (user) {
      await loadLimits(true);
    }
  } catch (err) {
    console.error('Auth check error:', err);
    updateAuthUI(null);
    updateRecordButtonState(null);
  }
}

async function hydrateAuthStateFromCache() {
  try {
    const stored = await chrome.storage.local.get(AUTH_SESSION_KEY);
    const cachedUser = stored?.[AUTH_SESSION_KEY]?.user || null;
    updateAuthUI(cachedUser);
    updateRecordButtonState(cachedUser);
  } catch (err) {
    console.warn('[Auth] Failed to hydrate cached auth state:', err);
    updateAuthUI(null);
    updateRecordButtonState(null);
  }
}

async function loadLimits(forceRefresh = false) {
  try {
    const authResponse = await chrome.runtime.sendMessage({ type: 'AUTH_GET_USER' });
    const currentUser = authResponse?.user || null;

    const response = await chrome.runtime.sendMessage({ type: 'CHECK_LIMITS', forceRefresh });
    if (response.success && response.limits) {
      console.log('[Limits] API payload:', response.limits);
      if (currentUser && response.limits.reason === 'VIDEO_LIMIT_REACHED') {
        console.warn('[Limits] Registered user got VIDEO_LIMIT_REACHED, keeping quality unlocked.');
        unlockAllQualityButtons();
        return;
      }
      updateQualityButtons(response.limits);
      return;
    }

    if (!forceRefresh) {
      const retryResponse = await chrome.runtime.sendMessage({ type: 'CHECK_LIMITS', forceRefresh: true });
      if (retryResponse.success && retryResponse.limits) {
        console.log('[Limits] API retry payload:', retryResponse.limits);
        if (currentUser && retryResponse.limits.reason === 'VIDEO_LIMIT_REACHED') {
          console.warn('[Limits] Registered user got VIDEO_LIMIT_REACHED on retry, keeping quality unlocked.');
          unlockAllQualityButtons();
          return;
        }
        updateQualityButtons(retryResponse.limits);
      }
    }
  } catch (err) {
    console.error('Limits check error:', err);
  }
}

function updateAuthUI(user) {
  if (authBar) {
    authBar.classList.remove('auth-bar--loading');
  }

  if (user) {
    authGuest.style.display = 'none';
    authUser.style.display = 'flex';
    userEmailEl.textContent = user.email;
    unlockAllQualityButtons();
    hideLimitModal();
  } else {
    authGuest.style.display = 'flex';
    authUser.style.display = 'none';
    userEmailEl.textContent = '';
  }
}

// Обновление кнопки записи в зависимости от авторизации
function updateRecordButtonState(user) {
  const subtitle = document.getElementById('record-btn-subtitle');

  if (user) {
    recordBtn.innerHTML = `
      <span class="sr-icon sr-icon--record"></span>
      Начать запись
    `;
    recordBtn.classList.remove('record-btn--login');
    recordBtn.onclick = startRecording;
    if (subtitle) subtitle.textContent = '';
  } else {
    recordBtn.innerHTML = `
      <span class="sr-icon sr-icon--lock"></span>
      Войти, чтобы записывать
    `;
    recordBtn.classList.add('record-btn--login');
    recordBtn.onclick = showAuthPanel;
    if (subtitle) subtitle.textContent = 'Коробочная версия работает только для авторизованных пользователей';
  }
}

function showAuthPanel() {
  mainContent.classList.add('hidden');
  authPanel.classList.add('active');
  hideMessage();
}

async function hideAuthPanel() {
  mainContent.classList.remove('hidden');
  authPanel.classList.remove('active');
  hideMessage();
  loginForm.reset();
  registerForm.reset();
  // Проверяем авторизацию при возврате — кнопка должна соответствовать состоянию
  const response = await chrome.runtime.sendMessage({ type: 'AUTH_GET_USER' });
  updateRecordButtonState(response.user);
}

function showMessage(text, type) {
  authMessage.textContent = text;
  authMessage.className = 'auth-message ' + type;
}

function hideMessage() {
  authMessage.className = 'auth-message';
  authMessage.textContent = '';
}

async function handleLogin(e) {
  e.preventDefault();
  hideMessage();
  
  const email = document.getElementById('login-email').value.trim();
  const password = document.getElementById('login-password').value;
  const btn = document.getElementById('login-submit-btn');
  
  btn.disabled = true;
  btn.textContent = 'Вход...';
  
  try {
    const response = await chrome.runtime.sendMessage({
      type: 'AUTH_SIGN_IN',
      email,
      password
    });
    
    if (response.success) {
      showMessage('Вход выполнен!', 'success');
      updateAuthUI(response.user);
      updateRecordButtonState(response.user);
      await loadLimits(true);
      setTimeout(hideAuthPanel, 500);
    } else {
      showMessage(response.error || 'Ошибка входа', 'error');
    }
  } catch (err) {
    showMessage(err.message || 'Ошибка соединения', 'error');
  } finally {
    btn.disabled = false;
    btn.textContent = 'Войти';
  }
}

async function handleRegister(e) {
  e.preventDefault();
  hideMessage();
  
  const email = document.getElementById('register-email').value.trim();
  const password = document.getElementById('register-password').value;
  const passwordConfirm = document.getElementById('register-password-confirm').value;
  const btn = document.getElementById('register-submit-btn');
  
  if (password !== passwordConfirm) {
    showMessage('Пароли не совпадают', 'error');
    return;
  }
  
  btn.disabled = true;
  btn.textContent = 'Регистрация...';
  
  try {
    const response = await chrome.runtime.sendMessage({
      type: 'AUTH_SIGN_UP',
      email,
      password
    });
    
    if (response.success) {
      if (response.error) {
        showMessage(response.error, 'success');
      } else {
        showMessage('Регистрация успешна!', 'success');
        updateAuthUI(response.user);
        updateRecordButtonState(response.user);
        await loadLimits(true);
        setTimeout(hideAuthPanel, 500);
      }
    } else {
      showMessage(response.error || 'Ошибка регистрации', 'error');
    }
  } catch (err) {
    showMessage(err.message || 'Ошибка соединения', 'error');
  } finally {
    btn.disabled = false;
    btn.textContent = 'Зарегистрироваться';
  }
}

async function handleLogout() {
  logoutBtn.disabled = true;
  try {
    await chrome.runtime.sendMessage({ type: 'AUTH_SIGN_OUT' });
    updateAuthUI(null);
    updateRecordButtonState(null);
    // Сбрасываем качество на 720p после выхода
    block4KByDefault();
    updateUI();
  } catch (err) {
    console.error('Logout error:', err);
  } finally {
    logoutBtn.disabled = false;
  }
}

// Recording functions
async function checkRecordingState() {
  try {
    const response = await chrome.runtime.sendMessage({ type: 'GET_STATE' });
    if (response && response.isRecording) {
      showRecordingUI();
      timerEl.textContent = response.time || '00:00';
      startTimerUpdate();
    }
  } catch (err) {
    console.error('Check recording state error:', err);
    // Если не удалось получить состояние - сбрасываем UI
    showIdleUI();
  }
}

async function startRecording() {
  recordBtn.disabled = true;
  recordBtn.innerHTML = `
    <span class="sr-icon sr-icon--clock"></span>
    Запуск...
  `;

  try {
    const canStart = await ensureCanStartRecording();
    if (!canStart) {
      resetRecordButton();
      return;
    }

    const response = await chrome.runtime.sendMessage({
      type: 'START_RECORDING',
      settings: settings
    });

    if (response.success) {
      window.close();
    } else {
      throw new Error(response.error || 'Ошибка');
    }
  } catch (err) {
    console.error(err);
    showLimitError(err.message);
    resetRecordButton();
  }
}

async function openCameraStudio() {
  if (!cameraOnlyBtn) return;

  const originalContent = cameraOnlyBtn.innerHTML;
  cameraOnlyBtn.disabled = true;
  cameraOnlyBtn.innerHTML = `
    <span class="sr-icon sr-icon--clock"></span>
    Открытие...
  `;

  try {
    const canStart = await ensureCanStartRecording();
    if (!canStart) {
      resetCameraOnlyButton(originalContent);
      return;
    }

    const response = await chrome.runtime.sendMessage({
      type: 'OPEN_CAMERA_STUDIO',
      settings: {
        quality: settings.quality,
        enableMic: settings.enableMic,
        startDelay: settings.startDelay
      }
    });

    if (response?.success) {
      window.close();
      return;
    }

    throw new Error(response?.error || 'Не удалось открыть camera studio');
  } catch (err) {
    console.error('[Camera Studio] Open error:', err);
    showLimitError(err.message || 'Не удалось открыть camera studio');
  }

  resetCameraOnlyButton(originalContent);
}

function resetCameraOnlyButton(originalContent) {
  if (!cameraOnlyBtn) return;
  cameraOnlyBtn.disabled = false;
  cameraOnlyBtn.innerHTML = originalContent || `
    <span class="sr-icon sr-icon--camera"></span>
    Только камера
  `;
}

async function ensureCanStartRecording() {
  const authResponse = await chrome.runtime.sendMessage({ type: 'AUTH_GET_USER' });
  const user = authResponse.user;

  if (!user) {
    showAuthPanel();
    showLimitError('Сначала войдите в Qreata Box, затем начните запись.');
    return false;
  }

  const limitsResponse = await chrome.runtime.sendMessage({ type: 'CHECK_LIMITS', forceRefresh: true });
  if (!limitsResponse.success) {
    if (limitsResponse.error === 'NOT_AUTHORIZED') {
      showAuthPanel();
      showLimitError('Сессия box-расширения истекла. Войдите снова.');
      return false;
    }
    showLimitError('Не удалось проверить лимит хранилища');
    return false;
  }

  const limits = limitsResponse.limits || {};
  const reason = limits.reason;
  const hasStorageCap = limits?.limits?.maxStorageBytes !== null && limits?.limits?.maxStorageBytes !== undefined;
  const storageRemaining = limits?.usage?.storageRemainingBytes;
  const storageReached = reason === 'STORAGE_LIMIT_REACHED'
    || (hasStorageCap && typeof storageRemaining === 'number' && storageRemaining <= 0);

  if (storageReached) {
    showLimitError(getReasonText('STORAGE_LIMIT_REACHED'));
    return false;
  }

  if (!limits.allowed && reason !== 'VIDEO_LIMIT_REACHED') {
    console.warn('Ignoring non-storage limits for registered user:', limits);
    hideLimitModal();
    return true;
  }

  // VIDEO_LIMIT_REACHED для зарегистрированных игнорируем.
  hideLimitModal();
  return true;
}

function resetRecordButton() {
  recordBtn.disabled = false;
  recordBtn.innerHTML = `
    <span class="sr-icon sr-icon--record"></span>
    Начать запись
  `;
}

function getReasonText(reason) {
  const reasons = {
    'VIDEO_LIMIT_REACHED': 'Достигнут лимит видео',
    'STORAGE_LIMIT_REACHED': 'Достигнут лимит хранилища',
    'PLAN_EXPIRED': 'Истёк срок действия конфигурации',
    'NO_ACTIVE_PLAN': 'Конфигурация не активирована',
  };
  return reasons[reason] || reason || 'Запись недоступна';
}

function showLimitError(message) {
  const modal = document.getElementById('limit-modal');
  const modalMessage = document.getElementById('limit-modal-message');
  
  if (modal && modalMessage) {
    modalMessage.textContent = message;
    modal.classList.add('active');
  } else {
    alert(message);
  }
}

function hideLimitModal() {
  const modal = document.getElementById('limit-modal');
  if (modal) {
    modal.classList.remove('active');
  }
}

function openUpgradePage() {
  chrome.runtime.sendMessage({ type: 'OPEN_QREATA_PAGE', path: '/my-videos' });
  hideLimitModal();
}

async function openQreataApp() {
  const btn = document.getElementById('my-videos-btn');
  btn.disabled = true;
  btn.textContent = '...';

  try {
    await chrome.runtime.sendMessage({ type: 'OPEN_QREATA_PAGE', path: '/my-videos' });
  } catch (err) {
    console.error('Open Qreata error:', err);
  } finally {
    btn.disabled = false;
    btn.textContent = 'Мои видео';
  }
}

async function stopRecording() {
  try {
    await chrome.runtime.sendMessage({ type: 'STOP_RECORDING' });
  } catch (err) {
    console.error('Stop recording error:', err);
    // Если не удалось остановить - принудительно сбрасываем состояние
    await chrome.runtime.sendMessage({ type: 'RESET_STATE' });
  }
  showIdleUI();
}

// Функция для принудительного сброса зависшего состояния
async function forceResetState() {
  try {
    await chrome.runtime.sendMessage({ type: 'RESET_STATE' });
    showIdleUI();
    console.log('State reset successfully');
  } catch (err) {
    console.error('Force reset error:', err);
  }
}

function showRecordingUI() {
  settingsDiv.style.display = 'none';
  recordingStatus.classList.add('active');
  
  // Добавляем кнопку сброса если её нет
  if (!document.getElementById('reset-btn')) {
    const resetBtn = document.createElement('button');
    resetBtn.id = 'reset-btn';
    resetBtn.className = 'sr-btn sr-btn--secondary';
    resetBtn.style.marginTop = '8px';
    resetBtn.style.fontSize = '12px';
    resetBtn.innerHTML = 'Сбросить зависшее состояние';
    resetBtn.addEventListener('click', forceResetState);
    recordingStatus.appendChild(resetBtn);
  }
}

function showIdleUI() {
  settingsDiv.style.display = 'flex';
  recordingStatus.classList.remove('active');
  
  // Удаляем кнопку сброса если есть
  const resetBtn = document.getElementById('reset-btn');
  if (resetBtn) {
    resetBtn.remove();
  }
}

function startTimerUpdate() {
  setInterval(async () => {
    const response = await chrome.runtime.sendMessage({ type: 'GET_STATE' });
    if (response && response.isRecording) {
      timerEl.textContent = response.time || '00:00';
    } else {
      showIdleUI();
    }
  }, 1000);
}

// Overlay functions
async function showOverlay() {
  try {
    await chrome.runtime.sendMessage({
      type: 'SHOW_OVERLAY',
      settings: settings
    });
  } catch (err) {
    console.error('Show overlay error:', err);
  }
}

async function updateOverlay() {
  await showOverlay();
}

// Не скрываем оверлей при закрытии попапа - он должен оставаться для настройки
// window.addEventListener('beforeunload', async () => {
//   try {
//     await chrome.runtime.sendMessage({ type: 'HIDE_OVERLAY' });
//   } catch (err) {
//     // Игнорируем ошибки при закрытии
//   }
// });

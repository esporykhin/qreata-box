// Статусы разрешений
const permissions = {
  screen: false,
  camera: false,
  microphone: false
};

const screenStatus = document.getElementById('screen-status');
const cameraStatus = document.getElementById('camera-status');
const micStatus = document.getElementById('mic-status');
const grantBtn = document.getElementById('grant-btn');
const successMessage = document.getElementById('success-message');

// SVG Icons
const icons = {
  check: `<span class="sr-icon sr-icon--sm sr-icon--check sr-icon--success"></span>`,
  close: `<span class="sr-icon sr-icon--sm sr-icon--close sr-icon--danger"></span>`,
  clock: `<span class="sr-icon sr-icon--sm sr-icon--clock"></span>`,
  unlock: `<span class="sr-icon sr-icon--unlock"></span>`
};

// Проверка текущих разрешений
async function checkPermissions() {
  try {
    // Проверяем камеру
    const cameraPermission = await navigator.permissions.query({ name: 'camera' });
    updateStatus('camera', cameraPermission.state);
    cameraPermission.addEventListener('change', () => {
      updateStatus('camera', cameraPermission.state);
    });

    // Проверяем микрофон
    const micPermission = await navigator.permissions.query({ name: 'microphone' });
    updateStatus('microphone', micPermission.state);
    micPermission.addEventListener('change', () => {
      updateStatus('microphone', micPermission.state);
    });

    // Для экрана нет прямого API проверки, показываем как pending
    // Разрешение на экран запрашивается через desktopCapture API
    
  } catch (error) {
    console.error('Error checking permissions:', error);
  }
}

function updateStatus(type, state) {
  const statusEl = type === 'camera' ? cameraStatus : 
                   type === 'microphone' ? micStatus : screenStatus;
  
  // Reset classes
  statusEl.className = 'sr-permission-item__status';
  
  if (state === 'granted') {
    statusEl.classList.add('sr-permission-item__status--granted');
    statusEl.innerHTML = icons.check;
    permissions[type] = true;
  } else if (state === 'denied') {
    statusEl.classList.add('sr-permission-item__status--denied');
    statusEl.innerHTML = icons.close;
    permissions[type] = false;
  } else {
    statusEl.classList.add('sr-permission-item__status--pending');
    statusEl.innerHTML = icons.clock;
    permissions[type] = false;
  }

  checkAllGranted();
}

function checkAllGranted() {
  if (permissions.camera && permissions.microphone) {
    successMessage.classList.add('active');
    grantBtn.style.display = 'none';
    
    // Уведомляем background script
    chrome.runtime.sendMessage({
      type: 'PERMISSIONS_GRANTED',
      payload: { permissions }
    });
  }
}

// Запрос разрешений
async function requestPermissions() {
  grantBtn.disabled = true;
  grantBtn.innerHTML = `${icons.clock} Запрашиваем...`;

  try {
    // Запрашиваем камеру и микрофон
    const stream = await navigator.mediaDevices.getUserMedia({
      video: true,
      audio: true
    });

    // Останавливаем потоки после получения разрешений
    stream.getTracks().forEach(track => track.stop());

    updateStatus('camera', 'granted');
    updateStatus('microphone', 'granted');
    updateStatus('screen', 'granted'); // Считаем что экран тоже доступен

    // Сохраняем информацию о разрешениях
    await chrome.storage.local.set({ 
      permissionsGranted: true,
      permissionsGrantedAt: Date.now()
    });

  } catch (error) {
    console.error('Permission request failed:', error);
    
    if (error.name === 'NotAllowedError') {
      // Пользователь отклонил
      updateStatus('camera', 'denied');
      updateStatus('microphone', 'denied');
    }
  }

  grantBtn.disabled = false;
  grantBtn.innerHTML = `${icons.unlock} Предоставить разрешения`;
}

// Инициализация
grantBtn.addEventListener('click', requestPermissions);
checkPermissions();

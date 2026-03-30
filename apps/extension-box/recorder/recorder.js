// Состояние
let isRecording = false;
let mediaRecorder = null;
let recordedChunks = [];
let screenStream = null;
let cameraStream = null;
let micStream = null;
let startTime = 0;
let timerInterval = null;

// Настройки
let settings = {
  source: 'screen',
  quality: '1080',
  enableMic: true,
  enableCamera: false
};

// Сохранённые записи (в памяти, для демо)
let recordings = [];

// SVG Icons (inline for use in JS)
const icons = {
  record: `<span class="sr-icon sr-icon--record"></span>`,
  stop: `<span class="sr-icon sr-icon--stop"></span>`,
  play: `<span class="sr-icon sr-icon--play"></span>`,
  download: `<span class="sr-icon sr-icon--download"></span>`,
  close: `<span class="sr-icon sr-icon--close"></span>`,
  clock: `<span class="sr-icon sr-icon--clock"></span>`,
  video: `<span class="sr-icon sr-icon--xl sr-icon--video sr-icon--muted"></span>`
};

// DOM элементы
const recordBtn = document.getElementById('record-btn');
const stopBtn = document.getElementById('stop-btn');
const timerDisplay = document.getElementById('timer');
const recordingIndicator = document.getElementById('recording-indicator');
const screenPreview = document.getElementById('screen-preview');
const screenVideo = document.getElementById('screen-video');
const cameraPreview = document.getElementById('camera-preview');
const cameraVideo = document.getElementById('camera-video');
const micToggle = document.getElementById('mic-toggle');
const cameraToggle = document.getElementById('camera-toggle');
const recordingsList = document.getElementById('recordings-list');
const videoModal = document.getElementById('video-modal');
const modalVideo = document.getElementById('modal-video');
const modalClose = document.getElementById('modal-close');

// Инициализация
document.addEventListener('DOMContentLoaded', () => {
  setupEventListeners();
  loadRecordings();
});

function setupEventListeners() {
  // Выбор источника
  document.querySelectorAll('.sr-source-btn').forEach(btn => {
    btn.addEventListener('click', () => {
      document.querySelectorAll('.sr-source-btn').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      settings.source = btn.dataset.source;
    });
  });

  // Микрофон (checkbox toggle)
  micToggle.addEventListener('change', function() {
    settings.enableMic = this.checked;
  });

  // Камера (checkbox toggle)
  cameraToggle.addEventListener('change', async function() {
    settings.enableCamera = this.checked;
    
    if (settings.enableCamera) {
      await startCameraPreview();
    } else {
      stopCameraPreview();
    }
  });

  // Запись
  recordBtn.addEventListener('click', startRecording);
  stopBtn.addEventListener('click', stopRecording);

  // Модальное окно
  modalClose.addEventListener('click', closeModal);
  videoModal.addEventListener('click', (e) => {
    if (e.target === videoModal) closeModal();
  });
}

async function startCameraPreview() {
  try {
    cameraStream = await navigator.mediaDevices.getUserMedia({
      video: { width: 320, height: 240 },
      audio: false
    });
    cameraVideo.srcObject = cameraStream;
    cameraPreview.classList.add('active');
  } catch (err) {
    console.error('Camera error:', err);
    alert('Не удалось получить доступ к камере. Проверьте разрешения.');
    settings.enableCamera = false;
    cameraToggle.checked = false;
  }
}

function stopCameraPreview() {
  if (cameraStream) {
    cameraStream.getTracks().forEach(t => t.stop());
    cameraStream = null;
  }
  cameraVideo.srcObject = null;
  cameraPreview.classList.remove('active');
}

async function startRecording() {
  try {
    recordBtn.disabled = true;
    recordBtn.innerHTML = `${icons.clock} Запуск...`;

    // Определяем разрешение по качеству с учётом devicePixelRatio для Retina
    const dpr = window.devicePixelRatio || 1;
    const screenWidth = window.screen.width * dpr;
    const screenHeight = window.screen.height * dpr;
    
    const qualitySettings = {
      '720': { width: 1280, height: 720 },
      '1080': { width: 1920, height: 1080 },
      '4k': { width: Math.max(3840, screenWidth), height: Math.max(2160, screenHeight) },
      'native': { width: screenWidth, height: screenHeight }
    };
    
    // Для 4K и native используем реальное разрешение экрана если оно больше
    let quality = qualitySettings[settings.quality] || qualitySettings['1080'];
    
    // Если выбрано качество выше чем 720p, учитываем Retina
    if (settings.quality !== '720') {
      quality = {
        width: Math.max(quality.width, screenWidth),
        height: Math.max(quality.height, screenHeight)
      };
    }

    // Запрашиваем экран/окно/вкладку
    const displayMediaOptions = {
      video: {
        displaySurface: settings.source === 'screen' ? 'monitor' : 
                        settings.source === 'window' ? 'window' : 'browser',
        width: { ideal: quality.width, max: quality.width },
        height: { ideal: quality.height, max: quality.height },
        frameRate: { ideal: 30, max: 60 }
      },
      audio: true // Системный звук
    };

    screenStream = await navigator.mediaDevices.getDisplayMedia(displayMediaOptions);
    
    // Показываем превью экрана
    screenVideo.srcObject = screenStream;
    screenPreview.classList.add('active');

    // Микрофон
    if (settings.enableMic) {
      try {
        micStream = await navigator.mediaDevices.getUserMedia({ audio: true });
      } catch (e) {
        console.warn('Mic not available:', e);
      }
    }

    // Комбинируем потоки
    const tracks = [...screenStream.getTracks()];
    if (micStream) {
      tracks.push(...micStream.getAudioTracks());
    }
    const combinedStream = new MediaStream(tracks);

    // Создаём MediaRecorder
    const mimeType = MediaRecorder.isTypeSupported('video/webm;codecs=vp9') 
      ? 'video/webm;codecs=vp9' 
      : 'video/webm';
    
    // Битрейт в зависимости от качества
    // Высокий битрейт = более чёткое изображение
    const bitrateSettings = {
      '720': 2500000,   // 2.5 Mbps
      '1080': 5000000,  // 5 Mbps  
      '4k': 12000000    // 12 Mbps
    };
    const videoBitsPerSecond = bitrateSettings[settings.quality] || 5000000;

    mediaRecorder = new MediaRecorder(combinedStream, { 
      mimeType,
      videoBitsPerSecond,
      audioBitsPerSecond: 128000
    });
    recordedChunks = [];

    mediaRecorder.ondataavailable = (e) => {
      if (e.data.size > 0) {
        recordedChunks.push(e.data);
      }
    };

    mediaRecorder.onstop = handleRecordingStop;

    // Обработка остановки потока (когда пользователь нажимает "Прекратить демонстрацию")
    screenStream.getVideoTracks()[0].onended = () => {
      if (isRecording) {
        stopRecording();
      }
    };

    // Старт
    mediaRecorder.start(1000);
    isRecording = true;
    startTime = Date.now();
    startTimer();

    // Уведомляем background
    chrome.runtime.sendMessage({ type: 'SET_RECORDING', payload: { isRecording: true } });

    // UI
    recordBtn.innerHTML = `${icons.record} Запись...`;
    recordBtn.classList.add('recording');
    stopBtn.disabled = false;
    recordingIndicator.classList.add('active');
    timerDisplay.classList.add('recording');

  } catch (err) {
    console.error('Recording error:', err);
    recordBtn.disabled = false;
    recordBtn.innerHTML = `${icons.record} Начать запись`;
    
    if (err.name === 'NotAllowedError') {
      alert('Запись отменена. Выберите экран/окно/вкладку для записи.');
    } else {
      alert('Ошибка: ' + err.message);
    }
  }
}


function stopRecording() {
  if (!isRecording || !mediaRecorder) return;

  mediaRecorder.stop();
  isRecording = false;
  stopTimer();

  // Уведомляем background
  chrome.runtime.sendMessage({ type: 'SET_RECORDING', payload: { isRecording: false } });

  // Останавливаем потоки
  if (screenStream) {
    screenStream.getTracks().forEach(t => t.stop());
    screenStream = null;
  }
  if (micStream) {
    micStream.getTracks().forEach(t => t.stop());
    micStream = null;
  }

  // UI
  recordBtn.disabled = false;
  recordBtn.innerHTML = `${icons.record} Начать запись`;
  recordBtn.classList.remove('recording');
  stopBtn.disabled = true;
  recordingIndicator.classList.remove('active');
  timerDisplay.classList.remove('recording');
  screenVideo.srcObject = null;
  screenPreview.classList.remove('active');
}

function handleRecordingStop() {
  const blob = new Blob(recordedChunks, { type: 'video/webm' });
  const url = URL.createObjectURL(blob);
  const duration = Date.now() - startTime;
  
  const recording = {
    id: Date.now(),
    url,
    blob,
    duration,
    date: new Date().toLocaleString('ru-RU'),
    name: `Запись ${recordings.length + 1}`
  };

  recordings.unshift(recording);
  saveRecordings();
  renderRecordings();

  // Сразу предлагаем скачать
  downloadRecording(recording);
}

function startTimer() {
  timerInterval = setInterval(() => {
    const elapsed = Date.now() - startTime;
    timerDisplay.textContent = formatTime(elapsed);
  }, 1000);
}

function stopTimer() {
  if (timerInterval) {
    clearInterval(timerInterval);
    timerInterval = null;
  }
}

function formatTime(ms) {
  const totalSeconds = Math.floor(ms / 1000);
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);
  const seconds = totalSeconds % 60;

  if (hours > 0) {
    return `${pad(hours)}:${pad(minutes)}:${pad(seconds)}`;
  }
  return `${pad(minutes)}:${pad(seconds)}`;
}

function pad(n) {
  return n.toString().padStart(2, '0');
}

function formatDuration(ms) {
  const totalSeconds = Math.floor(ms / 1000);
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  return `${minutes}:${pad(seconds)}`;
}

function renderRecordings() {
  if (recordings.length === 0) {
    recordingsList.innerHTML = `
      <div class="empty-state">
        <div class="empty-state__icon">${icons.video}</div>
        <p>Записей пока нет. Нажмите «Начать запись» чтобы создать первую.</p>
      </div>
    `;
    return;
  }

  recordingsList.innerHTML = recordings.map(rec => `
    <div class="recording-item" data-id="${rec.id}">
      <div class="recording-item__thumb">
        <video src="${rec.url}" muted></video>
      </div>
      <div class="recording-item__info">
        <div class="recording-item__title">${rec.name}</div>
        <div class="recording-item__meta">${rec.date} · ${formatDuration(rec.duration)}</div>
      </div>
      <div class="recording-item__actions">
        <button class="sr-btn sr-btn--primary sr-btn--sm" onclick="playRecording(${rec.id})">
          ${icons.play} Смотреть
        </button>
        <button class="sr-btn sr-btn--secondary sr-btn--sm" onclick="downloadRecording(recordings.find(r => r.id === ${rec.id}))">
          ${icons.download}
        </button>
        <button class="sr-btn sr-btn--ghost sr-btn--sm" onclick="deleteRecording(${rec.id})">
          ${icons.close}
        </button>
      </div>
    </div>
  `).join('');
}

function playRecording(id) {
  const rec = recordings.find(r => r.id === id);
  if (!rec) return;

  modalVideo.src = rec.url;
  videoModal.classList.add('active');
  modalVideo.play();
}

function closeModal() {
  videoModal.classList.remove('active');
  modalVideo.pause();
  modalVideo.src = '';
}

function downloadRecording(rec) {
  const a = document.createElement('a');
  a.href = rec.url;
  a.download = `${rec.name.replace(/\s+/g, '_')}_${Date.now()}.webm`;
  a.click();
}

function deleteRecording(id) {
  const idx = recordings.findIndex(r => r.id === id);
  if (idx !== -1) {
    URL.revokeObjectURL(recordings[idx].url);
    recordings.splice(idx, 1);
    saveRecordings();
    renderRecordings();
  }
}

function saveRecordings() {
  // Сохраняем только метаданные (без blob)
  const meta = recordings.map(r => ({
    id: r.id,
    duration: r.duration,
    date: r.date,
    name: r.name
  }));
  localStorage.setItem('recordings_meta', JSON.stringify(meta));
}

function loadRecordings() {
  // Загружаем метаданные (blob'ы теряются при перезагрузке)
  try {
    JSON.parse(localStorage.getItem('recordings_meta') || '[]');
    // Старые записи без blob показываем как недоступные
    recordings = [];
    renderRecordings();
  } catch (e) {
    recordings = [];
    renderRecordings();
  }
}

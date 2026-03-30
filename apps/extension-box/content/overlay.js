// Оверлей управления записью
(function() {
  console.log('[SR Overlay] Script loaded');
  const OVERLAY_RUNTIME_VERSION = '2026-02-bgfx-v2';
  
  // При навигации DOM очищается, но window.__SR_OVERLAY__ может остаться.
  // Проверяем наличие виджета в DOM — если его нет, нужна полная реинициализация.
  if (
    window.__SR_OVERLAY__
    && document.getElementById('sr-widget')
    && window.__SR_OVERLAY_VERSION__ === OVERLAY_RUNTIME_VERSION
  ) {
    console.log('[SR Overlay] Already active with widget');
    return;
  }

  if (window.__SR_OVERLAY__ && document.getElementById('sr-widget')) {
    document.getElementById('sr-widget')?.remove();
    document.getElementById('sr-drawing-canvas')?.remove();
    document.getElementById('sr-countdown-overlay')?.remove();
    document.getElementById('sr-dynamic-mini-bar')?.remove();
  }
  
  // Удаляем предыдущий listener если был (при реинъекции без навигации)
  if (window.__SR_OVERLAY__ && window.__SR_OVERLAY_LISTENER__) {
    chrome.runtime.onMessage.removeListener(window.__SR_OVERLAY_LISTENER__);
    console.log('[SR Overlay] Removed old message listener');
  }

  if (window.__SR_OVERLAY__ && window.__SR_OVERLAY_IFRAME_LISTENER__) {
    window.removeEventListener('message', window.__SR_OVERLAY_IFRAME_LISTENER__);
  }
  
  window.__SR_OVERLAY__ = true;
  window.__SR_OVERLAY_VERSION__ = OVERLAY_RUNTIME_VERSION;

  let widget = null;
  let currentTime = '00:00';
  let dragCleanup = null;
  
  // Drawing state
  let drawingCanvas = null;
  let drawingCtx = null;
  let isDrawing = false;
  let currentTool = null;
  let currentColor = '#f97316';
  let lastX = 0;
  let lastY = 0;
  let arrowStart = null;
  
  // Camera state
  let cameraSize = 'M';
  let cameraShape = 'circle';
  let cameraPosition = 'top'; // 'top', 'left', 'right', 'bottom'
  
  // Panel state
  let activePanel = null; // 'draw', 'camera', 'blur', null
  
  // Blur tool
  let blurTool = null;
  
  // Widget state
  let hasCamera = false; // Сохраняем состояние камеры
  let controlsCollapsed = false; // Состояние свёрнутости панели управления
  let savedSettings = {}; // Сохранённые настройки для записи
  
  const CAMERA_SIZES = { S: 80, M: 120, L: 180 };
  const CAMERA_SHAPES = { circle: '50%', rounded: '16px', square: '4px' };

  const icons = {
    pause: `<svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/></svg>`,
    play: `<svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor"><polygon points="5,3 19,12 5,21"/></svg>`,
    stop: `<svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="6" width="12" height="12" rx="1"/></svg>`,
    record: `<svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor"><circle cx="12" cy="12" r="8"/></svg>`,
    pen: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M17 3a2.85 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5Z"/></svg>`,
    marker: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m9 11-6 6v3h9l3-3"/><path d="m22 12-4.6 4.6a2 2 0 0 1-2.8 0l-5.2-5.2a2 2 0 0 1 0-2.8L14 4"/></svg>`,
    arrow: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="m12 5 7 7-7 7"/></svg>`,
    eraser: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m7 21-4.3-4.3c-1-1-1-2.5 0-3.4l9.6-9.6c1-1 2.5-1 3.4 0l5.6 5.6c1 1 1 2.5 0 3.4L13 21"/><path d="M22 21H7"/><path d="m5 11 9 9"/></svg>`,
    clear: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/></svg>`,
    draw: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19l7-7 3 3-7 7-3-3z"/><path d="M18 13l-1.5-7.5L2 2l3.5 14.5L13 18l5-5z"/><path d="M2 2l7.586 7.586"/><circle cx="11" cy="11" r="2"/></svg>`,
    camera: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z"/><circle cx="12" cy="13" r="3"/></svg>`,
    blur: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="3"/><path d="M12 2v4m0 12v4M2 12h4m12 0h4m-2.5-7.5l-2.8 2.8m-5.4 5.4l-2.8 2.8m12.5 0l-2.8-2.8m-5.4-5.4l-2.8-2.8"/></svg>`,
    close: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round"><path d="M18 6L6 18"/><path d="M6 6l12 12"/></svg>`,
    circle: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="9"/></svg>`,
    rounded: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="3" width="18" height="18" rx="5"/></svg>`,
    square: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="3" width="18" height="18" rx="2"/></svg>`,
    chevronDown: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="m6 9 6 6 6-6"/></svg>`,
    chevronUp: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="m18 15-6-6-6 6"/></svg>`,
    menu: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 12h16"/><path d="M4 6h16"/><path d="M4 18h16"/></svg>`
  };
  
  const colors = ['#f97316', '#ef4444', '#22c55e', '#3b82f6', '#8b5cf6', '#ffffff', '#000000'];

  // === Drawing Functions ===
  function createDrawingCanvas() {
    if (drawingCanvas) return;
    
    // Размер canvas = размер всего документа (не viewport)
    const docWidth = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth);
    const docHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight);
    
    drawingCanvas = document.createElement('canvas');
    drawingCanvas.id = 'sr-drawing-canvas';
    drawingCanvas.className = 'sr-drawing-canvas';
    drawingCanvas.width = docWidth;
    drawingCanvas.height = docHeight;
    document.body.appendChild(drawingCanvas);
    
    drawingCtx = drawingCanvas.getContext('2d', { willReadFrequently: true });
    if (!drawingCtx) return;
    drawingCtx.lineCap = 'round';
    drawingCtx.lineJoin = 'round';
    
    drawingCanvas.addEventListener('mousedown', startDrawing);
    drawingCanvas.addEventListener('mousemove', draw);
    drawingCanvas.addEventListener('mouseup', stopDrawing);
    drawingCanvas.addEventListener('mouseleave', stopDrawing);
    
    // Resize при изменении размера документа
    const resizeObserver = new ResizeObserver(() => {
      if (!drawingCanvas || !drawingCtx) return;
      const newWidth = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth);
      const newHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight);
      if (newWidth > drawingCanvas.width || newHeight > drawingCanvas.height) {
        const imageData = drawingCtx.getImageData(0, 0, drawingCanvas.width, drawingCanvas.height);
        drawingCanvas.width = Math.max(newWidth, drawingCanvas.width);
        drawingCanvas.height = Math.max(newHeight, drawingCanvas.height);
        drawingCtx.putImageData(imageData, 0, 0);
        drawingCtx.lineCap = 'round';
        drawingCtx.lineJoin = 'round';
      }
    });
    resizeObserver.observe(document.body);
  }

  function removeDrawingCanvas() {
    if (drawingCanvas) {
      drawingCanvas.remove();
      drawingCanvas = null;
      drawingCtx = null;
    }
  }

  function startDrawing(e) {
    if (!currentTool) return;
    isDrawing = true;
    // Координаты относительно документа (с учётом скролла)
    lastX = e.pageX;
    lastY = e.pageY;
    if (currentTool === 'arrow') {
      arrowStart = { x: e.pageX, y: e.pageY };
    }
  }

  function draw(e) {
    if (!isDrawing || !currentTool || !drawingCtx) return;
    if (currentTool === 'arrow') return;
    
    drawingCtx.beginPath();
    if (currentTool === 'eraser') {
      drawingCtx.globalCompositeOperation = 'destination-out';
      drawingCtx.lineWidth = 20;
    } else {
      drawingCtx.globalCompositeOperation = 'source-over';
      drawingCtx.strokeStyle = currentColor;
      drawingCtx.lineWidth = currentTool === 'marker' ? 12 : 3;
      if (currentTool === 'marker') drawingCtx.globalAlpha = 0.5;
    }
    
    drawingCtx.moveTo(lastX, lastY);
    drawingCtx.lineTo(e.pageX, e.pageY);
    drawingCtx.stroke();
    drawingCtx.globalAlpha = 1;
    lastX = e.pageX;
    lastY = e.pageY;
  }

  function stopDrawing(e) {
    if (!isDrawing) return;
    if (currentTool === 'arrow' && arrowStart && drawingCtx) {
      drawArrow(arrowStart.x, arrowStart.y, e.pageX, e.pageY);
      arrowStart = null;
    }
    isDrawing = false;
  }

  function drawArrow(fromX, fromY, toX, toY) {
    const headLength = 15;
    const angle = Math.atan2(toY - fromY, toX - fromX);
    
    drawingCtx.beginPath();
    drawingCtx.strokeStyle = currentColor;
    drawingCtx.lineWidth = 3;
    drawingCtx.globalCompositeOperation = 'source-over';
    drawingCtx.moveTo(fromX, fromY);
    drawingCtx.lineTo(toX, toY);
    drawingCtx.lineTo(toX - headLength * Math.cos(angle - Math.PI / 6), toY - headLength * Math.sin(angle - Math.PI / 6));
    drawingCtx.moveTo(toX, toY);
    drawingCtx.lineTo(toX - headLength * Math.cos(angle + Math.PI / 6), toY - headLength * Math.sin(angle + Math.PI / 6));
    drawingCtx.stroke();
  }

  function clearCanvas() {
    if (drawingCtx && drawingCanvas) {
      drawingCtx.clearRect(0, 0, drawingCanvas.width, drawingCanvas.height);
    }
  }

  function setTool(tool) {
    currentTool = currentTool === tool ? null : tool;
    updateToolButtons();
    updateCanvasState();
  }

  function exitDrawMode() {
    currentTool = null;
    updateToolButtons();
    updateCanvasState();
  }

  function updateToolButtons() {
    document.querySelectorAll('.sr-tool-btn').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.tool === currentTool);
    });
    // Update main draw button
    const drawBtn = document.getElementById('sr-draw-toggle');
    if (drawBtn) {
      drawBtn.classList.toggle('active', currentTool !== null);
    }
  }

  function updateCanvasState() {
    if (drawingCanvas) {
      drawingCanvas.style.pointerEvents = currentTool ? 'auto' : 'none';
      drawingCanvas.style.cursor = currentTool ? 'crosshair' : 'default';
    }
  }

  function setColor(color) {
    currentColor = color;
    document.querySelectorAll('.sr-color-btn').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.color === color);
    });
  }

  // === Camera Functions ===
  function normalizeCameraBackgroundEffect(effect) {
    return 'off';
  }

  function sendCameraIframeMessage(message) {
    const iframe = document.querySelector('.sr-camera-iframe');
    if (iframe && iframe.contentWindow) {
      iframe.contentWindow.postMessage(message, '*');
    }
  }

  function updateCameraBackgroundEffectButtons() {
    // Эффекты фона отключены.
  }

  function setCameraBackgroundEffect(effect) {
    normalizeCameraBackgroundEffect(effect);
  }

  function handleCameraEffectStatus(status) {
    if (!status || typeof status !== 'object') return;
  }

  function setCameraSize(size) {
    cameraSize = size;
    const wrapper = document.querySelector('.sr-camera-wrapper');
    if (wrapper) {
      const px = CAMERA_SIZES[size];
      wrapper.style.width = px + 'px';
      wrapper.style.height = px + 'px';
    }
    document.querySelectorAll('.sr-size-btn').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.size === size);
    });
  }

  function setCameraShape(shape) {
    cameraShape = shape;
    const wrapper = document.querySelector('.sr-camera-wrapper');
    if (wrapper) {
      wrapper.style.borderRadius = CAMERA_SHAPES[shape];
    }
    const iframe = document.querySelector('.sr-camera-iframe');
    if (iframe) {
      iframe.style.borderRadius = CAMERA_SHAPES[shape];
      sendCameraIframeMessage({ type: 'setShape', shape: CAMERA_SHAPES[shape] });
    }
    document.querySelectorAll('.sr-shape-btn').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.shape === shape);
    });
  }

  function setCameraPosition(position) {
    cameraPosition = position;
    const container = document.querySelector('.sr-widget-container');
    if (container) {
      container.className = `sr-widget-container sr-camera-${position}`;
    }
    document.querySelectorAll('.sr-position-btn').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.position === position);
    });
  }

  function toggleCameraVisibility() {
    console.log('[SR Overlay] toggleCameraVisibility called, current cameraVisible:', cameraVisible);
    cameraVisible = !cameraVisible;
    console.log('[SR Overlay] new cameraVisible:', cameraVisible);
    
    const wrapper = document.querySelector('.sr-camera-wrapper');
    const visibilityRow = document.getElementById('sr-camera-visibility-row');
    
    console.log('[SR Overlay] wrapper:', !!wrapper, 'visibilityRow:', !!visibilityRow);
    
    if (wrapper) {
      wrapper.style.display = cameraVisible ? '' : 'none';
      // Останавливаем/запускаем камеру в iframe
      sendCameraIframeMessage(cameraVisible ? 'start' : 'stop');
    }
    
    // Показываем/скрываем кнопку "Показать камеру" в панели
    if (visibilityRow) {
      visibilityRow.style.display = cameraVisible ? 'none' : 'block';
    }
    
    // Обновляем кнопку камеры в панели
    const cameraToggle = document.getElementById('sr-camera-toggle');
    if (cameraToggle) {
      cameraToggle.classList.toggle('camera-hidden', !cameraVisible);
      cameraToggle.title = cameraVisible ? 'Настройки камеры' : 'Камера скрыта';
    }
  }

  function restoreCamera() {
    console.log('[SR Overlay] restoreCamera called, cameraVisible:', cameraVisible);
    if (!cameraVisible) {
      toggleCameraVisibility();
    }
  }

  const iframeMessageListener = (event) => {
    const iframe = document.querySelector('.sr-camera-iframe');
    if (!iframe || event.source !== iframe.contentWindow) {
      return;
    }

    const data = event.data;
    if (!data || typeof data !== 'object') return;

    handleCameraEffectStatus(data);
  };

  window.addEventListener('message', iframeMessageListener);
  window.__SR_OVERLAY_IFRAME_LISTENER__ = iframeMessageListener;

  // === Controls Collapse Functions ===
  function toggleControlsCollapse() {
    controlsCollapsed = !controlsCollapsed;
    
    const mainBar = document.getElementById('sr-main-bar');
    const expandBtn = document.getElementById('sr-expand');
    const miniBar = document.getElementById('sr-mini-bar');
    const cameraWrapper = document.querySelector('.sr-camera-wrapper');
    const panels = document.querySelectorAll('.sr-panel');
    
    console.log('[SR Overlay] toggleControlsCollapse:', controlsCollapsed, 'hasCamera:', hasCamera, 'cameraVisible:', cameraVisible);
    
    if (mainBar) {
      mainBar.style.display = controlsCollapsed ? 'none' : 'flex';
    }
    
    // Если есть камера и она видима - показываем кнопку на камере
    if (expandBtn && hasCamera && cameraVisible) {
      expandBtn.style.display = controlsCollapsed ? 'flex' : 'none';
    }
    
    // Если нет камеры ИЛИ камера скрыта - показываем mini-bar
    if (miniBar) {
      miniBar.style.display = controlsCollapsed ? 'flex' : 'none';
    }
    
    // Если камера есть но скрыта, и панель свёрнута - нужен mini-bar
    // Но mini-bar не существует если hasCamera=true, поэтому создадим его динамически
    if (hasCamera && !cameraVisible && controlsCollapsed) {
      let dynamicMiniBar = document.getElementById('sr-dynamic-mini-bar');
      if (!dynamicMiniBar && cameraWrapper) {
        dynamicMiniBar = document.createElement('div');
        dynamicMiniBar.id = 'sr-dynamic-mini-bar';
        dynamicMiniBar.className = 'sr-mini-bar';
        dynamicMiniBar.innerHTML = `<button class="sr-mini-expand-btn" id="sr-expand-dynamic" title="Показать панель управления">${icons.menu}</button>`;
        cameraWrapper.parentNode.insertBefore(dynamicMiniBar, cameraWrapper.nextSibling);
        document.getElementById('sr-expand-dynamic')?.addEventListener('click', () => toggleControlsCollapse());
      }
      if (dynamicMiniBar) {
        dynamicMiniBar.style.display = 'flex';
      }
    } else {
      const dynamicMiniBar = document.getElementById('sr-dynamic-mini-bar');
      if (dynamicMiniBar) {
        dynamicMiniBar.style.display = 'none';
      }
    }
    
    // Закрываем все панели при сворачивании
    if (controlsCollapsed) {
      activePanel = null;
      panels.forEach(panel => panel.classList.remove('open'));
    }
  }

  // === Blur Tool Functions ===
  function initBlurTool() {
    if (!blurTool && window.__SR_BLUR_TOOL__) {
      blurTool = window.__SR_BLUR_TOOL__;
    }
  }

  function toggleBlurTool() {
    initBlurTool();
    if (!blurTool) return;
    
    if (blurTool.isActive) {
      blurTool.deactivate();
      // Закрываем панель при деактивации
      if (activePanel === 'blur') {
        activePanel = null;
        updatePanels();
      }
    } else {
      blurTool.activate();
    }
    updateBlurButton();
  }

  function updateBlurButton() {
    const blurToggle = document.getElementById('sr-blur-toggle');
    if (blurToggle && blurTool) {
      blurToggle.classList.toggle('active', blurTool.isActive);
    }
  }

  function setBlurIntensity(intensity) {
    initBlurTool();
    if (blurTool) {
      blurTool.setIntensity(intensity);
    }
  }

  function clearAllBlurs() {
    initBlurTool();
    if (blurTool) {
      blurTool.clearAll();
    }
  }

  // === Panel Functions ===
  function togglePanel(panel) {
    if (activePanel === panel) {
      activePanel = null;
    } else {
      activePanel = panel;
    }
    updatePanels();
  }

  function updatePanels() {
    const drawPanel = document.getElementById('sr-draw-panel');
    const cameraPanel = document.getElementById('sr-camera-panel');
    const blurPanel = document.getElementById('sr-blur-panel');
    const drawToggle = document.getElementById('sr-draw-toggle');
    const cameraToggle = document.getElementById('sr-camera-toggle');
    const blurToggle = document.getElementById('sr-blur-toggle');
    
    if (drawPanel) drawPanel.classList.toggle('open', activePanel === 'draw');
    if (cameraPanel) cameraPanel.classList.toggle('open', activePanel === 'camera');
    if (blurPanel) blurPanel.classList.toggle('open', activePanel === 'blur');
    if (drawToggle) drawToggle.classList.toggle('panel-open', activePanel === 'draw');
    if (cameraToggle) cameraToggle.classList.toggle('panel-open', activePanel === 'camera');
    if (blurToggle) blurToggle.classList.toggle('panel-open', activePanel === 'blur');
  }


  // Camera visibility state (can be toggled during recording)
  let cameraVisible = true;
  
  // === Widget ===
  function createWidget(showCamera, isRecording = false, widgetSettings = {}) {
    // Сохраняем настройки глобально
    if (Object.keys(widgetSettings).length > 0) {
      savedSettings = widgetSettings;
    }
    
    // Удаляем существующий виджет если есть
    const existingWidget = document.getElementById('sr-widget');
    if (existingWidget) {
      console.log('[SR Overlay] Removing existing widget before creating new one');
      existingWidget.remove();
    }
    if (dragCleanup) {
      dragCleanup();
      dragCleanup = null;
    }
    
    // Сохраняем состояние камеры глобально
    hasCamera = showCamera;
    cameraVisible = showCamera; // Сбрасываем видимость при создании
    
    console.log('[SR Overlay] Creating widget, hasCamera:', showCamera, 'isRecording:', isRecording);
    createDrawingCanvas();

    widget = document.createElement('div');
    widget.id = 'sr-widget';
    widget.className = `sr-widget-container sr-camera-${cameraPosition}`;
    
    const colorsHtml = colors.map(c => 
      `<button class="sr-color-btn ${c === currentColor ? 'active' : ''}" data-color="${c}" style="background:${c}" title="${c}"></button>`
    ).join('');
    
    widget.innerHTML = `
      ${showCamera ? `
        <div class="sr-camera-wrapper" style="width:${CAMERA_SIZES[cameraSize]}px;height:${CAMERA_SIZES[cameraSize]}px;border-radius:${CAMERA_SHAPES[cameraShape]}">
          <iframe 
            src="${chrome.runtime.getURL('camera/camera.html')}" 
            class="sr-camera-iframe"
            style="border-radius:${CAMERA_SHAPES[cameraShape]}"
            allow="camera"
          ></iframe>
          <button class="sr-camera-hide-btn" id="sr-camera-hide" title="Скрыть камеру">${icons.close}</button>
          <button class="sr-camera-expand-btn" id="sr-expand" style="display: none;" title="Показать панель управления">${icons.menu}</button>
        </div>
      ` : `
        <!-- Mini bar for when no camera but controls collapsed -->
        <div class="sr-mini-bar" id="sr-mini-bar" style="display: none;">
          <button class="sr-mini-expand-btn" id="sr-expand-no-camera" title="Показать панель управления">${icons.menu}</button>
        </div>
      `}
      
      <div class="sr-main-bar" id="sr-main-bar">
        <div class="sr-drag-handle" id="sr-drag-handle">
          <div class="sr-drag-dots"><span></span><span></span><span></span><span></span><span></span><span></span></div>
        </div>
        
        ${isRecording ? `
        <div class="sr-timer">
          <span class="sr-dot"></span>
          <span class="sr-time" id="sr-time">${currentTime}</span>
        </div>
        ` : `
        <button class="sr-icon-btn sr-record-btn" id="sr-record" title="Начать запись">${icons.record}</button>
        `}
        
        <div class="sr-divider"></div>
        
        <button class="sr-icon-btn" id="sr-draw-toggle" title="Рисование">${icons.draw}</button>
        <button class="sr-icon-btn" id="sr-blur-toggle" title="Блюр элементов">${icons.blur}</button>
        ${showCamera ? `<button class="sr-icon-btn" id="sr-camera-toggle" title="Настройки камеры">${icons.camera}</button>` : ''}
        
        ${isRecording ? `
        <div class="sr-divider"></div>
        
        <button class="sr-icon-btn" id="sr-pause" title="Пауза">${icons.pause}</button>
        <button class="sr-icon-btn sr-stop-btn" id="sr-stop" title="Остановить">${icons.stop}</button>
        ` : ''}
        
        <div class="sr-divider"></div>
        <button class="sr-icon-btn sr-collapse-btn" id="sr-collapse" title="Свернуть панель">${icons.chevronDown}</button>
        <button class="sr-icon-btn sr-close-btn" id="sr-close" title="${isRecording ? 'Отменить запись' : 'Закрыть'}">${icons.close}</button>
      </div>
      
      <!-- Drawing Panel -->
      <div class="sr-panel" id="sr-draw-panel">
        <div class="sr-panel-header">
          <span>Рисование</span>
          <button class="sr-panel-close" id="sr-draw-close">${icons.close}</button>
        </div>
        <div class="sr-panel-content">
          <div class="sr-tools-row">
            <button class="sr-tool-btn ${currentTool === 'pen' ? 'active' : ''}" data-tool="pen" title="Карандаш">${icons.pen}</button>
            <button class="sr-tool-btn ${currentTool === 'marker' ? 'active' : ''}" data-tool="marker" title="Маркер">${icons.marker}</button>
            <button class="sr-tool-btn ${currentTool === 'arrow' ? 'active' : ''}" data-tool="arrow" title="Стрелка">${icons.arrow}</button>
            <button class="sr-tool-btn ${currentTool === 'eraser' ? 'active' : ''}" data-tool="eraser" title="Ластик">${icons.eraser}</button>
          </div>
          <div class="sr-colors-row">${colorsHtml}</div>
          <div class="sr-panel-actions">
            <button class="sr-text-btn" id="sr-clear">Очистить</button>
            <button class="sr-text-btn sr-exit-btn" id="sr-exit-draw">Выйти</button>
          </div>
        </div>
      </div>
      
      ${showCamera ? `
      <!-- Camera Panel -->
      <div class="sr-panel" id="sr-camera-panel">
        <div class="sr-panel-header">
          <span>Камера</span>
          <button class="sr-panel-close" id="sr-camera-close">${icons.close}</button>
        </div>
        <div class="sr-panel-content">
          <div class="sr-camera-visibility-row" id="sr-camera-visibility-row" style="display: none;">
            <button class="sr-text-btn sr-show-camera-btn" id="sr-show-camera">Показать камеру</button>
          </div>
          <div class="sr-control-row">
            <span class="sr-control-label">Размер</span>
            <div class="sr-btn-group">
              <button class="sr-size-btn ${cameraSize === 'S' ? 'active' : ''}" data-size="S">S</button>
              <button class="sr-size-btn ${cameraSize === 'M' ? 'active' : ''}" data-size="M">M</button>
              <button class="sr-size-btn ${cameraSize === 'L' ? 'active' : ''}" data-size="L">L</button>
            </div>
          </div>
          <div class="sr-control-row">
            <span class="sr-control-label">Форма</span>
            <div class="sr-btn-group">
              <button class="sr-shape-btn ${cameraShape === 'circle' ? 'active' : ''}" data-shape="circle" title="Круг">${icons.circle}</button>
              <button class="sr-shape-btn ${cameraShape === 'rounded' ? 'active' : ''}" data-shape="rounded" title="Скруглённый">${icons.rounded}</button>
              <button class="sr-shape-btn ${cameraShape === 'square' ? 'active' : ''}" data-shape="square" title="Квадрат">${icons.square}</button>
            </div>
          </div>
          <div class="sr-control-row">
            <span class="sr-control-label">Позиция</span>
            <div class="sr-btn-group">
              <button class="sr-position-btn ${cameraPosition === 'top' ? 'active' : ''}" data-position="top">Сверху</button>
              <button class="sr-position-btn ${cameraPosition === 'right' ? 'active' : ''}" data-position="right">Справа</button>
              <button class="sr-position-btn ${cameraPosition === 'left' ? 'active' : ''}" data-position="left">Слева</button>
            </div>
          </div>
        </div>
      </div>
      ` : ''}
      
      <!-- Blur Panel -->
      <div class="sr-panel" id="sr-blur-panel">
        <div class="sr-panel-header">
          <span>Блюр элементов</span>
          <button class="sr-panel-close" id="sr-blur-panel-close">${icons.close}</button>
        </div>
        <div class="sr-panel-content">
          <div class="sr-blur-status" id="sr-blur-status">
            <span class="sr-blur-status-active">✓ Режим активен - кликайте на элементы</span>
          </div>
          <div class="sr-control-row">
            <span class="sr-control-label">Интенсивность</span>
            <div class="sr-btn-group">
              <button class="sr-intensity-btn" data-intensity="5">Слабо</button>
              <button class="sr-intensity-btn active" data-intensity="10">Средне</button>
              <button class="sr-intensity-btn" data-intensity="20">Сильно</button>
            </div>
          </div>
          <div class="sr-panel-actions">
            <button class="sr-text-btn" id="sr-clear-blurs">Очистить всё</button>
            <button class="sr-text-btn sr-exit-btn" id="sr-exit-blur">Выйти из режима</button>
          </div>
          <div class="sr-blur-hint">
            Delete - снять блюр с элемента под курсором
          </div>
        </div>
      </div>
    `;

    document.body.appendChild(widget);
    
    // После добавления в DOM отправляем форму в iframe
    setTimeout(() => {
      sendCameraIframeMessage({ type: 'setShape', shape: CAMERA_SHAPES[cameraShape] });
    }, 500);

    // Event listeners
    
    // Кнопка сворачивания/разворачивания
    document.getElementById('sr-collapse')?.addEventListener('click', () => toggleControlsCollapse());
    document.getElementById('sr-expand')?.addEventListener('click', () => toggleControlsCollapse());
    document.getElementById('sr-expand-no-camera')?.addEventListener('click', () => toggleControlsCollapse());
    
    // Кнопка закрытия - всегда есть
    const closeBtn = document.getElementById('sr-close');
    if (closeBtn) {
      closeBtn.addEventListener('click', () => {
        if (isRecording) {
          // Во время записи - отменяем запись
          if (confirm('Отменить запись? Видео не будет сохранено.')) {
            chrome.runtime.sendMessage({ type: 'CANCEL_RECORDING' });
            removeWidget();
          }
        } else {
          // До записи - просто закрываем виджет
          removeWidget();
        }
      });
    }
    
    if (isRecording) {
      document.getElementById('sr-pause')?.addEventListener('click', () => {
        chrome.runtime.sendMessage({ type: 'OVERLAY_PAUSE' });
      });
      document.getElementById('sr-stop')?.addEventListener('click', () => {
        chrome.runtime.sendMessage({ type: 'OVERLAY_STOP' });
      });
    } else {
      // Кнопка записи
      document.getElementById('sr-record')?.addEventListener('click', () => {
        console.log('[SR Overlay] Record button clicked, settings:', savedSettings);
        chrome.runtime.sendMessage({ 
          type: 'START_RECORDING',
          settings: savedSettings
        });
      });
    }
    
    // Draw panel - всегда доступна
    document.getElementById('sr-draw-toggle')?.addEventListener('click', () => togglePanel('draw'));
    document.getElementById('sr-draw-close')?.addEventListener('click', () => togglePanel('draw'));
    document.getElementById('sr-clear')?.addEventListener('click', clearCanvas);
    document.getElementById('sr-exit-draw')?.addEventListener('click', () => {
      exitDrawMode();
      togglePanel('draw');
    });
    
    document.querySelectorAll('.sr-tool-btn').forEach(btn => {
      btn.addEventListener('click', () => setTool(btn.dataset.tool));
    });
    document.querySelectorAll('.sr-color-btn').forEach(btn => {
      btn.addEventListener('click', () => setColor(btn.dataset.color));
    });
    
    // Blur tool - всегда доступен
    const blurToggle = document.getElementById('sr-blur-toggle');
    if (blurToggle) {
      blurToggle.addEventListener('click', () => {
        toggleBlurTool();
        togglePanel('blur');
      });
    }
    
    const blurPanelClose = document.getElementById('sr-blur-panel-close');
    if (blurPanelClose) {
      blurPanelClose.addEventListener('click', () => {
        if (blurTool && blurTool.isActive) {
          blurTool.deactivate();
          updateBlurButton();
        }
        togglePanel('blur');
      });
    }
    
    const exitBlur = document.getElementById('sr-exit-blur');
    if (exitBlur) {
      exitBlur.addEventListener('click', () => {
        if (blurTool && blurTool.isActive) {
          blurTool.deactivate();
          updateBlurButton();
        }
        togglePanel('blur');
      });
    }
    
    const clearBlurs = document.getElementById('sr-clear-blurs');
    if (clearBlurs) {
      clearBlurs.addEventListener('click', clearAllBlurs);
    }
    
    document.querySelectorAll('.sr-intensity-btn').forEach(btn => {
      btn.addEventListener('click', () => {
        document.querySelectorAll('.sr-intensity-btn').forEach(b => b.classList.remove('active'));
        btn.classList.add('active');
        setBlurIntensity(parseInt(btn.dataset.intensity));
      });
    });

    // Camera panel - всегда доступна
    if (showCamera) {
      document.getElementById('sr-camera-toggle')?.addEventListener('click', () => togglePanel('camera'));
      document.getElementById('sr-camera-close')?.addEventListener('click', () => togglePanel('camera'));
      
      // Кнопка скрытия камеры
      document.getElementById('sr-camera-hide')?.addEventListener('click', () => {
        toggleCameraVisibility();
      });
      
      // Кнопка показа камеры в панели
      document.getElementById('sr-show-camera')?.addEventListener('click', () => {
        restoreCamera();
      });
      
      document.querySelectorAll('.sr-size-btn').forEach(btn => {
        btn.addEventListener('click', () => setCameraSize(btn.dataset.size));
      });
      document.querySelectorAll('.sr-shape-btn').forEach(btn => {
        btn.addEventListener('click', () => setCameraShape(btn.dataset.shape));
      });
      document.querySelectorAll('.sr-position-btn').forEach(btn => {
        btn.addEventListener('click', () => setCameraPosition(btn.dataset.position));
      });
    }

    // Drag handles - и точки, и камера
    const dragHandle = document.getElementById('sr-drag-handle');
    const cameraWrapper = document.querySelector('.sr-camera-wrapper');
    dragCleanup = makeDraggable(widget, dragHandle, cameraWrapper);
  }

  function removeWidget() {
    console.log('[SR Overlay] Removing widget');
    if (dragCleanup) { dragCleanup(); dragCleanup = null; }
    if (widget) { widget.remove(); widget = null; }
    removeDrawingCanvas();
    
    // Деактивируем blur tool
    if (blurTool && blurTool.isActive) {
      blurTool.deactivate();
    }
    
    currentTime = '00:00';
    currentTool = null;
    activePanel = null;
    // НЕ сбрасываем hasCamera - он нужен для повторного создания
  }

  // === Countdown ===
  function showCountdown(seconds) {
    return new Promise((resolve) => {
      // Создаём оверлей обратного отсчёта
      const overlay = document.createElement('div');
      overlay.id = 'sr-countdown-overlay';
      overlay.className = 'sr-countdown-overlay';
      overlay.innerHTML = `
        <div class="sr-countdown-content">
          <div class="sr-countdown-circle">
            <svg class="sr-countdown-ring" viewBox="0 0 200 200">
              <circle cx="100" cy="100" r="90"></circle>
            </svg>
            <div class="sr-countdown-number">${seconds}</div>
          </div>
          <div class="sr-countdown-text">Запись начнётся через...</div>
        </div>
      `;
      document.body.appendChild(overlay);
      
      const numberEl = overlay.querySelector('.sr-countdown-number');
      const ring = overlay.querySelector('.sr-countdown-ring circle');
      
      let remaining = seconds;
      
      const updateCountdown = () => {
        numberEl.textContent = remaining;
        // Перезапускаем анимацию
        ring.style.animation = 'none';
        setTimeout(() => {
          ring.style.animation = 'sr-countdown-ring 1s linear';
        }, 10);
        
        if (remaining <= 0) {
          overlay.remove();
          resolve();
        } else {
          remaining--;
          setTimeout(updateCountdown, 1000);
        }
      };
      
      updateCountdown();
    });
  }

  function updateTime(time) {
    currentTime = time;
    const el = document.getElementById('sr-time');
    if (el) el.textContent = time;
  }

  function updateWidgetToRecording() {
    console.log('[SR Overlay] Updating widget to recording mode');
    
    // Заменяем кнопку записи на таймер
    const recordBtn = document.getElementById('sr-record');
    if (recordBtn) {
      const timerHtml = `
        <div class="sr-timer">
          <span class="sr-dot"></span>
          <span class="sr-time" id="sr-time">${currentTime}</span>
        </div>
      `;
      recordBtn.outerHTML = timerHtml;
    } else {
      console.log('[SR Overlay] Record button not found, timer may already exist');
    }
    
    // Обновляем title кнопки закрытия
    const closeBtn = document.getElementById('sr-close');
    if (closeBtn) {
      closeBtn.title = 'Отменить запись';
    }
    
    // Добавляем кнопки паузы и стопа если их нет
    if (!document.getElementById('sr-pause')) {
      const blurToggle = document.getElementById('sr-blur-toggle');
      const cameraToggle = document.getElementById('sr-camera-toggle');
      const collapseBtn = document.getElementById('sr-collapse');
      
      // Находим элемент после которого вставить кнопки
      const insertAfter = cameraToggle || blurToggle;
      
      console.log('[SR Overlay] Adding pause/stop buttons, insertAfter:', insertAfter?.id);
      
      if (insertAfter) {
        const controlsHtml = `
          <div class="sr-divider sr-recording-controls"></div>
          <button class="sr-icon-btn sr-recording-controls" id="sr-pause" title="Пауза">${icons.pause}</button>
          <button class="sr-icon-btn sr-stop-btn sr-recording-controls" id="sr-stop" title="Остановить">${icons.stop}</button>
        `;
        insertAfter.insertAdjacentHTML('afterend', controlsHtml);
      } else if (collapseBtn) {
        // Fallback - вставляем перед кнопкой сворачивания
        console.log('[SR Overlay] Using collapse button as fallback');
        const controlsHtml = `
          <div class="sr-divider sr-recording-controls"></div>
          <button class="sr-icon-btn sr-recording-controls" id="sr-pause" title="Пауза">${icons.pause}</button>
          <button class="sr-icon-btn sr-stop-btn sr-recording-controls" id="sr-stop" title="Остановить">${icons.stop}</button>
        `;
        collapseBtn.insertAdjacentHTML('beforebegin', controlsHtml);
      } else {
        console.error('[SR Overlay] Cannot find element to insert pause/stop buttons');
      }
      
      // Добавляем обработчики
      document.getElementById('sr-pause')?.addEventListener('click', () => {
        chrome.runtime.sendMessage({ type: 'OVERLAY_PAUSE' });
      });
      document.getElementById('sr-stop')?.addEventListener('click', () => {
        chrome.runtime.sendMessage({ type: 'OVERLAY_STOP' });
      });
    } else {
      console.log('[SR Overlay] Pause button already exists');
    }
    
    console.log('[SR Overlay] Widget updated to recording mode');
  }

  function updatePauseState(paused) {
    const btn = document.getElementById('sr-pause');
    const dot = document.querySelector('.sr-dot');
    if (btn) {
      btn.innerHTML = paused ? icons.play : icons.pause;
      btn.title = paused ? 'Продолжить' : 'Пауза';
    }
    if (dot) dot.classList.toggle('paused', paused);
  }

  function makeDraggable(element, handle, secondaryHandle) {
    let isDragging = false;
    let startX, startY, startLeft, startTop;

    const onMouseDown = (e) => {
      isDragging = true;
      startX = e.clientX;
      startY = e.clientY;
      const rect = element.getBoundingClientRect();
      startLeft = rect.left;
      startTop = rect.top;
      element.style.transition = 'none';
      document.body.style.userSelect = 'none';
      // Отключаем pointer-events на iframe чтобы не мешал перетаскиванию
      const iframe = element.querySelector('iframe');
      if (iframe) iframe.style.pointerEvents = 'none';
      e.preventDefault();
    };

    const onMouseMove = (e) => {
      if (!isDragging) return;
      let newLeft = startLeft + (e.clientX - startX);
      let newTop = startTop + (e.clientY - startY);
      const rect = element.getBoundingClientRect();
      newLeft = Math.max(0, Math.min(newLeft, window.innerWidth - rect.width));
      newTop = Math.max(0, Math.min(newTop, window.innerHeight - rect.height));
      element.style.left = newLeft + 'px';
      element.style.top = newTop + 'px';
      element.style.right = 'auto';
      element.style.bottom = 'auto';
    };

    const onMouseUp = () => {
      if (isDragging) {
        isDragging = false;
        element.style.transition = '';
        document.body.style.userSelect = '';
        // Возвращаем pointer-events на iframe
        const iframe = element.querySelector('iframe');
        if (iframe) iframe.style.pointerEvents = '';
      }
    };

    handle.addEventListener('mousedown', onMouseDown);
    if (secondaryHandle) {
      secondaryHandle.addEventListener('mousedown', onMouseDown);
    }
    document.addEventListener('mousemove', onMouseMove);
    document.addEventListener('mouseup', onMouseUp);

    return () => {
      handle.removeEventListener('mousedown', onMouseDown);
      if (secondaryHandle) {
        secondaryHandle.removeEventListener('mousedown', onMouseDown);
      }
      document.removeEventListener('mousemove', onMouseMove);
      document.removeEventListener('mouseup', onMouseUp);
    };
  }

  const messageListener = (message, _sender, sendResponse) => {
    console.log('[SR Overlay] Message:', message.type, 'hasCamera:', message.hasCamera, 'isRecording:', message.isRecording);
    switch (message.type) {
      case 'INIT_OVERLAY':
        // Проверяем нужно ли пересоздать виджет (изменились настройки камеры)
        const existingWidget = document.getElementById('sr-widget');
        const needsRecreate = existingWidget && hasCamera !== message.hasCamera;
        
        if (existingWidget && !needsRecreate) {
          console.log('[SR Overlay] Widget already exists with same camera setting, skipping recreation');
          sendResponse({ success: true });
          break;
        }
        
        if (needsRecreate) {
          console.log('[SR Overlay] Camera setting changed, recreating widget');
        }
        
        createWidget(message.hasCamera, message.isRecording || false, message.settings || {});
        updateTime(message.time || '00:00');
        updatePauseState(message.isPaused || false);
        sendResponse({ success: true });
        break;
      case 'START_RECORDING_UI':
        // Обновляем виджет в режим записи без пересоздания
        updateWidgetToRecording();
        sendResponse({ success: true });
        break;
      case 'UPDATE_TIME':
        updateTime(message.time);
        sendResponse({ success: true });
        break;
      case 'UPDATE_PAUSE':
        updatePauseState(message.isPaused);
        sendResponse({ success: true });
        break;
      case 'SHOW_COUNTDOWN':
        showCountdown(message.delay).then(() => sendResponse({ success: true }));
        return true; // Async response
      case 'REMOVE_OVERLAY':
        removeWidget();
        sendResponse({ success: true });
        break;
    }
    return true;
  };

  chrome.runtime.onMessage.addListener(messageListener);
  window.__SR_OVERLAY_LISTENER__ = messageListener;

  console.log('[SR Overlay] Ready');
})();

/**
 * Blur Tool Component
 * Позволяет выбирать и блюрить элементы на странице
 */

// Проверяем, не загружен ли уже скрипт
if (typeof window.__SR_BLUR_TOOL_LOADED__ === 'undefined') {
  window.__SR_BLUR_TOOL_LOADED__ = true;

class BlurTool {
  constructor() {
    this.isActive = false;
    this.blurredElements = new Set();
    this.highlightOverlay = null;
    this.currentTarget = null;
    this.blurIntensity = 10; // px
    
    this.handleMouseMove = this.handleMouseMove.bind(this);
    this.handleClick = this.handleClick.bind(this);
    this.handleKeyDown = this.handleKeyDown.bind(this);
  }

  activate() {
    if (this.isActive) return;
    
    this.isActive = true;
    this.createHighlightOverlay();
    
    document.addEventListener('mousemove', this.handleMouseMove, true);
    document.addEventListener('click', this.handleClick, true);
    document.addEventListener('keydown', this.handleKeyDown, true);
    
    // Меняем курсор
    document.body.style.cursor = 'crosshair';
    
    console.log('[Blur Tool] Activated');
  }

  deactivate() {
    if (!this.isActive) return;
    
    this.isActive = false;
    this.removeHighlightOverlay();
    
    document.removeEventListener('mousemove', this.handleMouseMove, true);
    document.removeEventListener('click', this.handleClick, true);
    document.removeEventListener('keydown', this.handleKeyDown, true);
    
    document.body.style.cursor = '';
    
    console.log('[Blur Tool] Deactivated');
  }

  createHighlightOverlay() {
    if (this.highlightOverlay) return;
    
    this.highlightOverlay = document.createElement('div');
    this.highlightOverlay.id = 'sr-blur-highlight';
    this.highlightOverlay.style.cssText = `
      position: absolute;
      pointer-events: none;
      border: 3px solid #f97316;
      background: rgba(249, 115, 22, 0.1);
      z-index: 2147483645;
      display: none;
      transition: all 0.1s ease;
      border-radius: 4px;
    `;
    document.body.appendChild(this.highlightOverlay);
  }

  removeHighlightOverlay() {
    if (this.highlightOverlay) {
      this.highlightOverlay.remove();
      this.highlightOverlay = null;
    }
  }

  handleMouseMove(e) {
    if (!this.isActive) return;
    
    // Игнорируем элементы виджета и оверлея
    const target = e.target;
    if (this.isWidgetElement(target)) {
      this.hideHighlight();
      return;
    }
    
    this.currentTarget = target;
    this.showHighlight(target);
  }

  handleClick(e) {
    if (!this.isActive) return;
    
    const target = e.target;
    if (this.isWidgetElement(target)) return;
    
    e.preventDefault();
    e.stopPropagation();
    
    this.toggleBlur(target);
  }

  handleKeyDown(e) {
    if (!this.isActive) return;
    
    // ESC - выход из режима
    if (e.key === 'Escape') {
      e.preventDefault();
      this.deactivate();
      // Уведомляем виджет
      window.postMessage({ type: 'SR_BLUR_TOOL_DEACTIVATED' }, '*');
    }
    
    // Delete/Backspace - удалить блюр с текущего элемента
    if ((e.key === 'Delete' || e.key === 'Backspace') && this.currentTarget) {
      e.preventDefault();
      this.removeBlur(this.currentTarget);
    }
  }

  isWidgetElement(element) {
    // Проверяем, не является ли элемент частью виджета или оверлея
    return element.closest('.sr-widget-container') || 
           element.closest('.sr-panel') ||
           element.closest('#sr-widget') || 
           element.closest('#sr-blur-highlight') ||
           element.closest('.sr-drawing-canvas') ||
           element.closest('.sr-camera-wrapper') ||
           element.classList?.contains('sr-widget-container') ||
           element.classList?.contains('sr-panel') ||
           element.id === 'sr-widget' ||
           element.id === 'sr-blur-highlight';
  }

  showHighlight(element) {
    if (!this.highlightOverlay) return;
    
    const rect = element.getBoundingClientRect();
    const scrollX = window.pageXOffset || document.documentElement.scrollLeft;
    const scrollY = window.pageYOffset || document.documentElement.scrollTop;
    
    this.highlightOverlay.style.display = 'block';
    this.highlightOverlay.style.left = (rect.left + scrollX) + 'px';
    this.highlightOverlay.style.top = (rect.top + scrollY) + 'px';
    this.highlightOverlay.style.width = rect.width + 'px';
    this.highlightOverlay.style.height = rect.height + 'px';
    
    // Показываем, заблюрен ли элемент
    if (this.blurredElements.has(element)) {
      this.highlightOverlay.style.borderColor = '#22c55e';
      this.highlightOverlay.style.background = 'rgba(34, 197, 94, 0.1)';
    } else {
      this.highlightOverlay.style.borderColor = '#f97316';
      this.highlightOverlay.style.background = 'rgba(249, 115, 22, 0.1)';
    }
  }

  hideHighlight() {
    if (this.highlightOverlay) {
      this.highlightOverlay.style.display = 'none';
    }
  }

  toggleBlur(element) {
    if (this.blurredElements.has(element)) {
      this.removeBlur(element);
    } else {
      this.addBlur(element);
    }
  }

  addBlur(element) {
    if (this.blurredElements.has(element)) return;
    
    // Сохраняем оригинальный фильтр
    const originalFilter = element.style.filter || '';
    element.dataset.srOriginalFilter = originalFilter;
    
    // Применяем блюр
    const newFilter = originalFilter 
      ? `${originalFilter} blur(${this.blurIntensity}px)` 
      : `blur(${this.blurIntensity}px)`;
    element.style.filter = newFilter;
    
    // Добавляем маркер
    element.dataset.srBlurred = 'true';
    this.blurredElements.add(element);
    
    // Обновляем подсветку
    this.showHighlight(element);
    
    console.log('[Blur Tool] Blurred element:', element);
  }

  removeBlur(element) {
    if (!this.blurredElements.has(element)) return;
    
    // Восстанавливаем оригинальный фильтр
    const originalFilter = element.dataset.srOriginalFilter || '';
    element.style.filter = originalFilter;
    
    // Удаляем маркеры
    delete element.dataset.srOriginalFilter;
    delete element.dataset.srBlurred;
    this.blurredElements.delete(element);
    
    // Обновляем подсветку
    this.showHighlight(element);
    
    console.log('[Blur Tool] Unblurred element:', element);
  }

  clearAll() {
    this.blurredElements.forEach(element => {
      const originalFilter = element.dataset.srOriginalFilter || '';
      element.style.filter = originalFilter;
      delete element.dataset.srOriginalFilter;
      delete element.dataset.srBlurred;
    });
    this.blurredElements.clear();
    console.log('[Blur Tool] Cleared all blurs');
  }

  setIntensity(intensity) {
    this.blurIntensity = intensity;
    
    // Обновляем все заблюренные элементы
    this.blurredElements.forEach(element => {
      const originalFilter = element.dataset.srOriginalFilter || '';
      const newFilter = originalFilter 
        ? `${originalFilter} blur(${this.blurIntensity}px)` 
        : `blur(${this.blurIntensity}px)`;
      element.style.filter = newFilter;
    });
    
    console.log('[Blur Tool] Intensity set to:', intensity);
  }

  getState() {
    return {
      isActive: this.isActive,
      blurredCount: this.blurredElements.size,
      intensity: this.blurIntensity
    };
  }
}

// Экспортируем singleton
if (!window.__SR_BLUR_TOOL__) {
  window.__SR_BLUR_TOOL__ = new BlurTool();
}

} // end of if check

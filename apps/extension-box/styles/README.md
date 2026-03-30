# Screen Recorder Design System

Дизайн-система для расширения Screen Recorder. Чистый, современный UI с голубыми/белыми цветами.

## Файлы

- `design-system.css` — основные стили, CSS переменные, компоненты
- `icons.css` — SVG иконки как CSS классы

## CSS Переменные (Design Tokens)

### Цвета

```css
/* Primary (голубой) */
--color-primary-50 ... --color-primary-900

/* Neutral (серый) */
--color-gray-50 ... --color-gray-900

/* Semantic */
--color-success-500, --color-danger-500, --color-warning-500
```

### Типографика

```css
--font-size-xs: 11px
--font-size-sm: 13px
--font-size-base: 14px
--font-size-lg: 16px
--font-size-xl: 18px
--font-size-2xl: 24px
--font-size-3xl: 32px
```

### Отступы

```css
--spacing-1: 4px
--spacing-2: 8px
--spacing-3: 12px
--spacing-4: 16px
--spacing-5: 20px
--spacing-6: 24px
--spacing-8: 32px
```

### Скругления

```css
--radius-sm: 4px
--radius-md: 8px
--radius-lg: 12px
--radius-xl: 16px
--radius-2xl: 20px
--radius-full: 9999px
```

## Компоненты

### Кнопки

```html
<button class="sr-btn sr-btn--primary">Primary</button>
<button class="sr-btn sr-btn--secondary">Secondary</button>
<button class="sr-btn sr-btn--danger">Danger</button>
<button class="sr-btn sr-btn--ghost">Ghost</button>

<!-- Размеры -->
<button class="sr-btn sr-btn--primary sr-btn--sm">Small</button>
<button class="sr-btn sr-btn--primary sr-btn--lg">Large</button>
<button class="sr-btn sr-btn--primary sr-btn--full">Full Width</button>

<!-- Icon button -->
<button class="sr-btn sr-btn--icon sr-btn--primary">
  <span class="sr-icon sr-icon--play"></span>
</button>
```

### Toggle Switch

```html
<label class="sr-toggle">
  <input type="checkbox" class="sr-toggle__input">
  <span class="sr-toggle__track"></span>
  <span class="sr-toggle__label">Label</span>
</label>
```

### Card

```html
<div class="sr-card">
  <div class="sr-card__title">Title</div>
  <!-- content -->
</div>
```

### Source Selector

```html
<div class="sr-source-grid">
  <button class="sr-source-btn active" data-source="screen">
    <span class="sr-icon sr-icon--lg sr-icon--screen"></span>
    <span class="sr-source-btn__label">Screen</span>
  </button>
</div>
```

### Recording Status

```html
<div class="sr-recording-status">
  <span class="sr-recording-dot"></span>
  <span class="sr-recording-time">00:00</span>
</div>
```

## Иконки

```html
<span class="sr-icon sr-icon--screen"></span>
<span class="sr-icon sr-icon--window"></span>
<span class="sr-icon sr-icon--tab"></span>
<span class="sr-icon sr-icon--mic"></span>
<span class="sr-icon sr-icon--camera"></span>
<span class="sr-icon sr-icon--record"></span>
<span class="sr-icon sr-icon--stop"></span>
<span class="sr-icon sr-icon--pause"></span>
<span class="sr-icon sr-icon--play"></span>
<span class="sr-icon sr-icon--download"></span>
<span class="sr-icon sr-icon--folder"></span>
<span class="sr-icon sr-icon--lock"></span>
<span class="sr-icon sr-icon--unlock"></span>
<span class="sr-icon sr-icon--check"></span>
<span class="sr-icon sr-icon--close"></span>
<span class="sr-icon sr-icon--clock"></span>
<span class="sr-icon sr-icon--video"></span>

<!-- Размеры -->
<span class="sr-icon sr-icon--sm sr-icon--play"></span>  <!-- 16px -->
<span class="sr-icon sr-icon--play"></span>              <!-- 20px -->
<span class="sr-icon sr-icon--lg sr-icon--play"></span>  <!-- 24px -->
<span class="sr-icon sr-icon--xl sr-icon--play"></span>  <!-- 32px -->

<!-- Цвета -->
<span class="sr-icon sr-icon--play sr-icon--primary"></span>
<span class="sr-icon sr-icon--play sr-icon--danger"></span>
<span class="sr-icon sr-icon--play sr-icon--success"></span>
<span class="sr-icon sr-icon--play sr-icon--muted"></span>
```

## Утилиты

```html
<div class="sr-text-center">Centered text</div>
<div class="sr-text-sm">Small text</div>
<div class="sr-text-muted">Muted text</div>

<div class="sr-mt-4">Margin top</div>
<div class="sr-mb-4">Margin bottom</div>

<div class="sr-flex sr-items-center sr-gap-2">Flex container</div>
<div class="sr-hidden">Hidden element</div>
```

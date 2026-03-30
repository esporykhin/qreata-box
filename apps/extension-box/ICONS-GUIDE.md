# Руководство по иконкам для Qreata

## Где разместить иконки

Все иконки должны быть размещены в папке: `screen-recorder-extension/assets/`

## Необходимые иконки

### 1. Основные иконки расширения (обязательные)

Эти иконки отображаются в Chrome и должны быть в формате **PNG** или **SVG**:

#### Файлы:
- `icon-16.png` или `icon-16.svg` — 16×16 пикселей
- `icon-32.png` или `icon-32.svg` — 32×32 пикселя
- `icon-48.png` или `icon-48.svg` — 48×48 пикселей
- `icon-128.png` или `icon-128.svg` — 128×128 пикселей

#### Где используются:
- **16px** — в панели инструментов браузера (toolbar)
- **32px** — в панели инструментов на Retina-дисплеях
- **48px** — на странице управления расширениями (chrome://extensions/)
- **128px** — при установке расширения и в Chrome Web Store

#### Путь:
```
screen-recorder-extension/assets/icon-16.png
screen-recorder-extension/assets/icon-16.svg
screen-recorder-extension/assets/icon-32.png
screen-recorder-extension/assets/icon-32.svg
screen-recorder-extension/assets/icon-48.png
screen-recorder-extension/assets/icon-48.svg
screen-recorder-extension/assets/icon-128.png
screen-recorder-extension/assets/icon-128.svg
```

---

### 2. Иконки для состояния "Идет запись" (опционально)

Эти иконки показываются, когда идет запись экрана:

#### Файлы:
- `icon-recording-16.svg` — 16×16 пикселей
- `icon-recording-32.svg` — 32×32 пикселя
- `icon-recording-48.svg` — 48×48 пикселей
- `icon-recording-128.svg` — 128×128 пикселей

#### Путь:
```
screen-recorder-extension/assets/icon-recording-16.svg
screen-recorder-extension/assets/icon-recording-32.svg
screen-recorder-extension/assets/icon-recording-48.svg
screen-recorder-extension/assets/icon-recording-128.svg
```

---

## Рекомендации по дизайну иконок

### Основная иконка (icon-*.png/svg):
- Должна отражать бренд Qreata
- Простой, узнаваемый дизайн
- Хорошо читается в маленьком размере (16px)
- Рекомендуется использовать фирменные цвета Qreata

### Иконка записи (icon-recording-*.svg):
- Визуально отличается от основной иконки
- Обычно добавляют красную точку или красный акцент
- Показывает, что идет активная запись
- Пример: основная иконка + красный круг в углу

---

## Форматы файлов

### PNG (растровый формат):
- ✅ Поддерживается везде
- ✅ Хорошо для фотореалистичных иконок
- ❌ Может выглядеть размыто на Retina-дисплеях
- **Рекомендация**: используйте PNG с удвоенным разрешением (например, 32px физически для 16px логически)

### SVG (векторный формат):
- ✅ Масштабируется без потери качества
- ✅ Идеально для Retina-дисплеев
- ✅ Меньший размер файла
- ❌ Не поддерживает сложные эффекты
- **Рекомендация**: предпочтительный формат для иконок расширений

---

## Текущая конфигурация в manifest.json

```json
{
  "icons": {
    "16": "assets/icon-16.svg",
    "32": "assets/icon-32.svg",
    "48": "assets/icon-48.svg",
    "128": "assets/icon-128.svg"
  },
  "action": {
    "default_icon": {
      "16": "assets/icon-16.svg",
      "32": "assets/icon-32.svg",
      "48": "assets/icon-48.svg",
      "128": "assets/icon-128.svg"
    }
  }
}
```

---

## Как заменить иконки

1. Подготовьте иконки Qreata в нужных размерах
2. Сохраните их в папку `screen-recorder-extension/assets/`
3. Используйте точные названия файлов, указанные выше
4. Пересоберите расширение: `npm run build`
5. Перезагрузите расширение в Chrome

---

## Инструменты для создания иконок

- **Figma** — для дизайна
- **SVGOMG** (https://jakearchibald.github.io/svgomg/) — для оптимизации SVG
- **ImageOptim** — для сжатия PNG (macOS)
- **TinyPNG** (https://tinypng.com/) — для сжатия PNG онлайн

---

## Проверка иконок

После замены иконок проверьте:
1. Иконка в toolbar браузера (16px/32px)
2. Страница chrome://extensions/ (48px)
3. Popup расширения
4. Иконка при записи (если используете icon-recording-*)

---

## Примечания

- Сейчас в проекте уже есть SVG иконки, но они, вероятно, содержат placeholder-дизайн
- Замените их на фирменные иконки Qreata
- Убедитесь, что иконки хорошо видны на светлом и темном фоне
- Для Chrome Web Store потребуется дополнительно:
  - Промо-изображение 440×280 px
  - Скриншоты 1280×800 px или 640×400 px

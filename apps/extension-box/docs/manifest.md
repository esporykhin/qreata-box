# Manifest

**Файл:** `manifest.json`

## Версия манифеста

```json
"manifest_version": 3
```

Используется Manifest V3 — актуальная версия для Chrome Extensions.

## Permissions

```json
"permissions": [
  "storage",      // Сохранение настроек
  "tabs",         // Получение информации о вкладках
  "scripting",    // Инжекция content scripts
  "activeTab"     // Доступ к активной вкладке
]
```

## Host Permissions

```json
"host_permissions": ["<all_urls>"]
```

Нужно для инжекции оверлея на любой сайт.

## Background

```json
"background": {
  "service_worker": "background.js",
  "type": "module"
}
```

Service Worker работает в фоне, координирует работу расширения.

## Action (Popup)

```json
"action": {
  "default_popup": "popup/popup.html",
  "default_icon": { ... }
}
```

Определяет popup при клике на иконку расширения.

## Web Accessible Resources

```json
"web_accessible_resources": [
  {
    "resources": ["capture/*", "content/*", "camera/*", "assets/*"],
    "matches": ["<all_urls>"]
  }
]
```

Ресурсы, доступные из веб-страниц:
- `capture/*` — страница захвата
- `camera/*` — iframe с камерой
- `content/*` — CSS оверлея
- `assets/*` — иконки

## Иконки

```json
"icons": {
  "16": "assets/icon-16.svg",
  "32": "assets/icon-32.svg",
  "48": "assets/icon-48.svg",
  "128": "assets/icon-128.svg"
}
```

SVG иконки для разных размеров.

## Полный manifest.json

```json
{
  "manifest_version": 3,
  "name": "Screen Recorder",
  "description": "Запись экрана с камерой и микрофоном — как Loom",
  "version": "1.0.0",
  "icons": { ... },
  "action": {
    "default_popup": "popup/popup.html",
    "default_icon": { ... }
  },
  "background": {
    "service_worker": "background.js",
    "type": "module"
  },
  "permissions": ["storage", "tabs", "scripting", "activeTab"],
  "host_permissions": ["<all_urls>"],
  "web_accessible_resources": [
    {
      "resources": ["capture/*", "content/*", "camera/*", "assets/*"],
      "matches": ["<all_urls>"]
    }
  ]
}
```

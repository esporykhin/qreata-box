# Extension Setup

Этот гайд объясняет, как собрать, настроить, протестировать и упаковать приватное Chrome-расширение для `qreata-box`.

## Что нужно для сборки

Сборка использует три переменные окружения:

- `QREATA_BOX_EXTENSION_PRODUCT_NAME`
- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`

Важно:

- `QREATA_BOX_EXTENSION_APP_URL` должен быть origin веб-приложения
- `QREATA_BOX_EXTENSION_API_URL` должен быть origin API
- используйте только origin, без путей
- если у вас single-domain deployment через встроенный proxy, оба значения должны быть одинаковыми

## Локальная сборка

Если веб-продукт доступен на `http://localhost` через встроенный proxy:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Box" \
QREATA_BOX_EXTENSION_APP_URL="http://localhost" \
QREATA_BOX_EXTENSION_API_URL="http://localhost" \
npm run build
```

После этого загружайте unpacked extension из:

```text
apps/extension-box/dist
```

В Chrome:

1. Откройте `chrome://extensions`
2. Включите `Developer mode`
3. Нажмите `Load unpacked`
4. Выберите `apps/extension-box/dist`

## Локальная сборка без встроенного proxy

Если веб работает на `http://localhost:3010`, а API на `http://localhost:4000`:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Box Local" \
QREATA_BOX_EXTENSION_APP_URL="http://localhost:3010" \
QREATA_BOX_EXTENSION_API_URL="http://localhost:4000" \
npm run build
```

## Production-пакет

Пример сборки под компанию:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Company" \
QREATA_BOX_EXTENSION_APP_URL="https://box.company.com" \
QREATA_BOX_EXTENSION_API_URL="https://box.company.com" \
npm run package
```

Результат:

```text
apps/extension-box/qreata-box-extension.zip
```

## Как это работает во время использования

- сотрудники входят с обычными box-учетками
- расширение хранит токены локально в браузере
- когда оно открывает веб-приложение, оно обменивает сессию через `/api/extension/auth/session`
- веб-приложение завершает вход на `/auth/extension-login`

## Полезные файлы

- сгенерированный build config: [generated-config.ts](../apps/extension-box/src/generated-config.ts)
- генератор build-time конфигурации: [prepare-build.mjs](../apps/extension-box/scripts/prepare-build.mjs)
- runtime config: [config.ts](../apps/extension-box/src/config.ts)

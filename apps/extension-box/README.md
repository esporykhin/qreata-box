# Qreata Box Extension

Private Chrome extension for recording, uploading, and opening videos inside `qreata-box`.

## What it does

- records screen, tab, or window
- supports camera and microphone capture
- uploads recordings into the box backend
- opens the web product with automatic session handoff

## Main commands

Build:

```bash
npm run build
```

Watch:

```bash
npm run watch
```

Package ZIP:

```bash
npm run package
```

## Build configuration

The extension build uses:

- `QREATA_BOX_EXTENSION_PRODUCT_NAME`
- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`

Use origin values only.

Single-domain example:

```bash
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Company" \
QREATA_BOX_EXTENSION_APP_URL="https://box.company.com" \
QREATA_BOX_EXTENSION_API_URL="https://box.company.com" \
npm run package
```

## Documentation

- web product setup: [WEB_APP_SETUP.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/WEB_APP_SETUP.md)
- extension setup: [EXTENSION_SETUP.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/EXTENSION_SETUP.md)
- employee rollout: [EMPLOYEE_ACCESS.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/docs/EMPLOYEE_ACCESS.md)
- icons: [ICONS-GUIDE.md](/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/extension-box/ICONS-GUIDE.md)

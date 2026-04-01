# Qreata Box Extension

Private Chrome extension for recording, uploading, and opening videos inside `qreata-box`.

## What It Does

- records the screen, tab, or window
- supports camera and microphone
- uploads recordings to the box backend
- opens the web product with automatic session handoff

## Main Commands

Build:

```bash
npm run build
```

Watch mode:

```bash
npm run watch
```

Package ZIP:

```bash
npm run package
```

## Build Configuration

The build uses:

- `QREATA_BOX_EXTENSION_PRODUCT_NAME`
- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`

Use origin values only.

Example for a single-domain deployment:

```bash
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Company" \
QREATA_BOX_EXTENSION_APP_URL="https://box.company.com" \
QREATA_BOX_EXTENSION_API_URL="https://box.company.com" \
npm run package
```

## Documentation

- web product setup: [WEB_APP_SETUP.md](../../docs/WEB_APP_SETUP.md)
- extension setup: [EXTENSION_SETUP.md](../../docs/EXTENSION_SETUP.md)
- employee access: [EMPLOYEE_ACCESS.md](../../docs/EMPLOYEE_ACCESS.md)
- icons: [ICONS-GUIDE.md](ICONS-GUIDE.md)

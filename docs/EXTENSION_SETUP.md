# Extension Setup

This guide explains how to build, configure, test, and package the private Chrome extension for `qreata-box`.

## What the extension needs

The build uses three environment variables:

- `QREATA_BOX_EXTENSION_PRODUCT_NAME`
- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`

Important:

- `QREATA_BOX_EXTENSION_APP_URL` must be the web app origin
- `QREATA_BOX_EXTENSION_API_URL` must be the API origin
- use origins only, not paths
- for a single-domain deployment behind the bundled proxy, both values should be the same origin

## Local development build

If the web app is available on `http://localhost` through the bundled proxy:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Box" \
QREATA_BOX_EXTENSION_APP_URL="http://localhost" \
QREATA_BOX_EXTENSION_API_URL="http://localhost" \
npm run build
```

Then load the unpacked extension from:

```text
apps/extension-box/dist
```

In Chrome:

1. Open `chrome://extensions`
2. Enable Developer mode
3. Click `Load unpacked`
4. Select `apps/extension-box/dist`

## Local dev build without the bundled proxy

If you run the web app on `http://localhost:3010` and the API on `http://localhost:4000`:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Box Local" \
QREATA_BOX_EXTENSION_APP_URL="http://localhost:3010" \
QREATA_BOX_EXTENSION_API_URL="http://localhost:4000" \
npm run build
```

## Production package

Example company build:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Company" \
QREATA_BOX_EXTENSION_APP_URL="https://box.company.com" \
QREATA_BOX_EXTENSION_API_URL="https://box.company.com" \
npm run package
```

Output:

```text
apps/extension-box/qreata-box-extension.zip
```

## Runtime behavior

- employees sign in with their normal box credentials
- the extension stores tokens locally in the browser
- when it opens the web app, it exchanges the session through `/api/extension/auth/session`
- the web app completes the login on `/auth/extension-login`

## Related files

- generated build config: [generated-config.ts](/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/extension-box/src/generated-config.ts)
- build-time config generator: [prepare-build.mjs](/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/extension-box/scripts/prepare-build.mjs)
- runtime config reader: [config.ts](/Users/evgeny/Desktop/Проекты разработка/qreata-box/apps/extension-box/src/config.ts)

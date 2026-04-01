# Extension Setup

This guide explains how to build, configure, test, and package the private Chrome extension for `qreata-box`.

## Build Requirements

The build uses three environment variables:

- `QREATA_BOX_EXTENSION_PRODUCT_NAME`
- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`

Important:

- `QREATA_BOX_EXTENSION_APP_URL` must be the origin of the web app
- `QREATA_BOX_EXTENSION_API_URL` must be the origin of the API
- use origins only, without paths
- if you use the built-in proxy in a single-domain deployment, both values should be the same

## Local Build

If the web product is available at `http://localhost` through the built-in proxy:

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
2. Enable `Developer mode`
3. Click `Load unpacked`
4. Select `apps/extension-box/dist`

## Local Build Without the Built-In Proxy

If the web app runs on `http://localhost:3010` and the API runs on `http://localhost:4000`:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Box Local" \
QREATA_BOX_EXTENSION_APP_URL="http://localhost:3010" \
QREATA_BOX_EXTENSION_API_URL="http://localhost:4000" \
npm run build
```

## Production Package

Example build for a company deployment:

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

## Runtime Behavior

- employees sign in with their regular box accounts
- the extension stores tokens locally in the browser
- when it opens the web app, it exchanges the session through `/api/extension/auth/session`
- the web app completes sign-in on `/auth/extension-login`

## Useful Files

- generated build config: [generated-config.ts](../apps/extension-box/src/generated-config.ts)
- build-time config generator: [prepare-build.mjs](../apps/extension-box/scripts/prepare-build.mjs)
- runtime config: [config.ts](../apps/extension-box/src/config.ts)

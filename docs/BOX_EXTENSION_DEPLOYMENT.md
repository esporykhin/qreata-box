# Box Extension Deployment

`apps/extension-box` is a separate private extension build for the self-hosted product.

## Where the box URL is configured

The extension build now gets its target box URLs at build time:

- `QREATA_BOX_EXTENSION_APP_URL`
- `QREATA_BOX_EXTENSION_API_URL`
- `QREATA_BOX_EXTENSION_PRODUCT_NAME`

These values are compiled into:

- [apps/extension-box/src/generated-config.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/apps/extension-box/src/generated-config.ts)

The generated config is created by:

- [apps/extension-box/scripts/prepare-build.mjs](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/apps/extension-box/scripts/prepare-build.mjs)

At runtime, the extension reads:

- [apps/extension-box/src/config.ts](/Users/evgeny/Desktop/Проекты%20разработка/qreata-box/apps/extension-box/src/config.ts)

## Recommended single-domain setup

If the VPS deployment uses the bundled reverse proxy, set:

- `QREATA_BOX_EXTENSION_APP_URL=https://box.company.com`
- `QREATA_BOX_EXTENSION_API_URL=https://box.company.com`

Why both are the same:

- UI pages open on `BOX_APP_URL`
- API requests go to `BOX_API_URL/api/...`
- with the bundled proxy, `/api` is routed internally to the box backend

## Build

Example private company build:

```bash
cd apps/extension-box
QREATA_BOX_EXTENSION_PRODUCT_NAME="Qreata Company" \
QREATA_BOX_EXTENSION_APP_URL="https://box.company.com" \
QREATA_BOX_EXTENSION_API_URL="https://box.company.com" \
npm run package
```

Result:

- `apps/extension-box/qreata-box-extension.zip`

## Distribution for employees

The extension does not need to be public.

Recommended options:

1. Chrome Enterprise policy / Google Admin deployment inside the company
2. Private unlisted distribution through the Chrome Web Store
3. Manual `Load unpacked` or internal ZIP delivery for early pilots

## Auth flow

The extension does not use anonymous mode in box builds.

Employees sign in with their normal box credentials:

- `POST /api/auth/login`
- tokens are stored in extension local storage
- when opening the box UI, the extension exchanges them via `/api/extension/auth/session`
- the web app completes login on `/auth/extension-login`

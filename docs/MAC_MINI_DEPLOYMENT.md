# Qreata Box Mac Mini Deployment

This document describes the current deployment baseline for running `qreata-box` on a macOS Mac mini.

## Current baseline

The current box product can run without external Postgres/Redis/MinIO because the first production-ready core persists its state in `QREATA_BOX_DATA_DIR`.

That means the current deployment path is:

1. clone the repository on the Mac mini
2. install Node 22+
3. run `npm install`
4. run `npm run build`
5. copy `deploy/mac-mini/qreata-box.env.example` to `deploy/mac-mini/qreata-box.env`
6. adjust the env file for the local machine
7. start API and web through the included launchd scripts

## Included files

- `deploy/mac-mini/qreata-box.env.example`
- `deploy/mac-mini/run-api.sh`
- `deploy/mac-mini/run-web.sh`
- `deploy/mac-mini/run-smoke.sh`
- `deploy/mac-mini/com.qreata.box.api.plist`
- `deploy/mac-mini/com.qreata.box.web.plist`
- `deploy/mac-mini/install-launchd.sh`

## One-time setup on the Mac mini

```bash
cd ~/qreata-box
npm install
npm run build
cp deploy/mac-mini/qreata-box.env.example deploy/mac-mini/qreata-box.env
chmod +x deploy/mac-mini/run-api.sh
chmod +x deploy/mac-mini/run-web.sh
chmod +x deploy/mac-mini/run-smoke.sh
chmod +x deploy/mac-mini/install-launchd.sh
./deploy/mac-mini/install-launchd.sh
```

## Manual start without launchd

Terminal 1:

```bash
cd ~/qreata-box
./deploy/mac-mini/run-api.sh
```

Terminal 2:

```bash
cd ~/qreata-box
./deploy/mac-mini/run-web.sh
```

## Smoke test as a user

```bash
cd ~/qreata-box
./deploy/mac-mini/run-smoke.sh
```

The smoke flow validates:

- login
- extension upload init/part/complete
- transcript generation
- chapters generation
- custom document creation
- AI generation over SSE
- render job creation and completion
- dashboard fetch

## Notes

- The current app still exposes config knobs for Postgres/Redis/S3 because they remain target architecture dependencies, but the current working slice does not require them at runtime.
- `QREATA_BOX_STT_BASE_URL` and `QREATA_BOX_LLM_BASE_URL` can point to local services on the Mac mini. If STT is unavailable, transcript generation returns an explicit error (no synthetic fallback transcript).

# macOS release pipeline

Every push to `main` and every `vX.Y.Z` tag triggers `.github/workflows/release-macos.yml`. The workflow builds
Qreata, signs and notarizes the app and DMG, creates a Sparkle appcast, publishes a GitHub
Release, uploads the versioned DMG to R2, and replaces `Qreata.dmg`. The website therefore
always downloads the latest stable release without a deploy.

Main builds use `0.1.<workflow run number>`; tags and manual runs can provide an
explicit version. Sparkle build numbers use UTC timestamps and increase independently
of the display version. Stable publishing is serialized to avoid overlapping uploads.
GitHub concurrency keeps one pending run, so rapid pushes may coalesce into the latest
pending commit. No path filters are applied.

Configuration is checked before building. Missing Apple signing/notarization secrets
fail the workflow and preserve the previous download; unsigned builds are never used as
a fallback. R2 uploads publish the immutable DMG first, the website alias second, and
the signed appcast last. The website alias uses revalidation instead of long-lived caching.

Required GitHub Actions secrets:

- `APPLE_CERTIFICATE_P12_BASE64`
- `APPLE_CERTIFICATE_PASSWORD`
- `APPLE_DEVELOPER_ID_NAME`
- `APPLE_ID`
- `APPLE_APP_PASSWORD`
- `APPLE_TEAM_ID`
- `SPARKLE_PRIVATE_KEY_DER_B64`
- `R2_ACCOUNT_ID`
- `R2_ACCESS_KEY_ID`
- `R2_SECRET_ACCESS_KEY`
- `QREATA_GOOGLE_CLIENT_ID` and `QREATA_GOOGLE_CLIENT_SECRET` when Drive is enabled

Required repository variable:

- `SPARKLE_PUBLIC_KEY`

Create a release only from a clean, tested commit:

```bash
git tag v0.2.0
git push origin v0.2.0
```

Do not rotate the Sparkle key after users install a build containing its public key.

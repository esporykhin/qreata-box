# Qreata for macOS

Native macOS screen recorder and editor built with Swift, SwiftUI, AppKit,
ScreenCaptureKit and AVFoundation.

## Requirements

- macOS 14 or newer
- Xcode command-line tools with Swift 5.10+
- Apple Silicon is the primary supported platform

## Build and test

```bash
cd apps/macos/QreataKit
swift test
./scripts/make-app.sh debug
```

The application bundle is created at:

```text
apps/macos/QreataKit/dist/Qreata.app
```

To install the local build:

```bash
ditto apps/macos/QreataKit/dist/Qreata.app /Applications/Qreata.app
open /Applications/Qreata.app
```

The first launch requires macOS permission for screen recording. Camera and
microphone permissions are requested only when their tracks are enabled.

## Repository layout

```text
apps/macos/QreataKit/  Swift package, application, recorder and tests
docs/                  macOS product specifications and research
scripts/               documentation tooling
```

## License

- Personal and noncommercial use: [LICENSE](LICENSE)
- Commercial use: [COMMERCIAL_LICENSE.md](COMMERCIAL_LICENSE.md)
- Plain-language summary: [LICENSE-FAQ.md](LICENSE-FAQ.md)

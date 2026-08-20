# macOS Editor Redesign (Tella-style) + App-wide Light Theme Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Light flat theme across the whole app; editor rebuilt Tella-style (left tool rail, contextual panels, right Script panel, single top bar without duplicated buttons, bottom transport+timeline bar); timeline v2 (waveform, word tokens, cut markers, zoom slider); strike-word-to-cut; one-click cleanup of silences and filler words.

**Architecture:** Light tokens promoted from `Theme.Launcher` to an app-wide `Theme.Light` system; editor navigation becomes `EditorTool` rail enum (pure, tested); new pure types `WaveformPlan`, `CutMarkerPlan`, `SilenceDetector`, `TranscriptWord`+word ops — all outside Views/ (coverage gate ≥95%). Audio PCM read once by a new `MicSampleReaderLive` (AVAssetReader), consumed by both waveform and silence detection, session-time aligned via `MicLeadInRecovery`.

**Tech Stack:** Swift 6.3, SwiftUI/AppKit, AVFoundation (AVAssetReader), WhisperKit (`DecodingOptions.wordTimestamps`), XCTest.

**Spec:** `docs/superpowers/specs/2026-08-12-macos-editor-redesign.md` + user decisions 2026-08-20: light theme EVERYWHERE (not only editor); kill duplicated buttons (two undo/redo sets, two competing accent CTAs).

## Global Constraints

- User-facing strings Russian; code/identifiers/commits English. FOREGROUND builds/tests, big timeout, re-run on timeout; full `swift test` per commit.
- HARD INVARIANTS (violation = regression): session-time timebase, per-track leadIn from host anchors, negative leadIn valid (canon in `PlayerController.swift` header); WYSIWYG — preview uses export LayoutMath canons; rounding via native cornerRadius on AVPlayerLayer; CaptureGraphLock / recording pipeline untouched; TrackPlaybackClamp behavior kept.
- `./scripts/check-coverage.sh` ≥95 must pass at wave end — new pure logic (non-Views) needs tests.
- Light canon (web `globals.css`): bg #F7F3EE, panel-strong #FFFFFF, panel rgba(255,255,255,.82), sidebar rgba(255,255,255,.72), text #191919, muted #6B7280, line rgba(148,163,184,.2), accent #F43F5E, accent-dark #BE123C, accent-soft #FFE4EA, ok #15803D, danger #B91C1C, radii control 16 / card 22, no gradients on surfaces (accent gradient allowed only on the record CTA).
- Camera bubble / recording HUD windows: untouched.
- `transcript.json` schema changes additive-optional (old files must decode).

---

### Task 1: App-wide light theme

**Files:**
- Modify: `Sources/QreataApp/Views/Theme.swift` — promote light tokens to `Theme.Light` (background, surface, panel, sidebar, textPrimary, textMuted, line, accent set, ok/danger, Radius control=16/card=22/pill, shadow); keep `Theme.Launcher` as thin aliases to `Theme.Light` (launcher look unchanged); dark tokens (`editorBackground` etc.) stay declared but stop being used by Main/Library/Editor views; rework ALL button styles (`qreataPrimary`, `SecondaryButtonStyle`, circular styles, `RecordButtonStyle`) for light surfaces (dark text on light secondary surfaces, accent-filled primaries with white text, borders `Theme.Light.line`).
- Modify (relight, keep structure): `Views/Main/MainWindowController.swift` (AppKit `window.backgroundColor` → NSColor(Theme.Light.background) — do not miss this non-SwiftUI path; also `NSAppearance(named:.aqua)` instead of darkAqua if set), `MainWindowView.swift`, `MainTopBar.swift`, `LibraryScreenView.swift`, `Library/RecordingCardView.swift`, `RecordScreenView.swift`, `LicenseSheetView.swift`, `AboutSheetView.swift`, `SettingsSheetView.swift`, `Settings/SettingsView.swift`, `ExportSheetView.swift`, `EditorScreenView.swift` + `EditorWindowView.swift` (REMOVE both `.preferredColorScheme(.dark)`), `EffectsPanelView.swift` + section views, `Editor/EditorToolbar.swift`, `Editor/TransportBar.swift`, `TimelineView.swift`, `Timeline/SegmentLane.swift`, `Timeline/FilmstripThumbnailView.swift`, `PreviewPlayerView.swift`.
- Notes: preview canvas area becomes a light neutral (#ECE7E0-ish new token `canvas`) so the video card reads as a card with the web shadow; timeline playhead white→#191919 with accent cap; segment selection tint opacities re-tuned for light (0.18/0.38 — implementer eyeballs via ImageRenderer PNG); duration badge on cards stays dark-on-thumbnail (thumbnails are photos — unchanged).

- [ ] Implement; render a PNG smoke of LibraryScreenView and EditorWindowView via ImageRenderer in a throwaway executable or test (visual self-check, then delete scratch); full `swift test`; commit `feat(macos): app-wide flat light theme`.

---

### Task 2: Editor shell — rail, panels, single top bar, transport row

**Files:**
- Create: `Sources/QreataApp/Views/Editor/EditorToolRail.swift`
- Create: `Sources/QreataApp/Views/Editor/ScriptPanelView.swift` (this task: readable transcript text per segment, click segment → `player.seek(toEdited:)`; strike-to-cut lands in Task 4)
- Modify: `Sources/QreataApp/EditorViewModel.swift` or new `Sources/QreataApp/EditorTool.swift` — pure enum:

```swift
/// Left-rail destinations. Which are available depends on the project (camera/cursor/mic tracks).
public enum EditorTool: String, CaseIterable, Identifiable {
    case cut        // «Обрезка» — silences/fillers (Task 5) + Разделить/Удалить help text now
    case layout     // «Макет» — VideoSection (отступы/скругление) + BackgroundSection
    case zoom       // «Zoom» — ZoomSection
    case style      // «Стиль» — CameraSection (форма/размер/фон камеры)
    case cursor     // «Курсор» — CursorSection
    case audio      // «Аудио» — mic on/off info (placeholder v1: громкость не трогаем)
    public var title: String { ... }        // Russian
    public var systemImage: String { ... }
    public static func available(hasCamera: Bool, hasCursor: Bool, hasMic: Bool) -> [EditorTool]
}
```

- Modify: `Sources/QreataApp/Views/EditorWindowView.swift` — new layout: `HStack { EditorToolRail(56pt); contextual panel (300pt, white card, closable) IF a tool selected; preview center; ScriptPanelView (280pt, closable, toggle button) }`; bottom row ABOVE timeline: transport (⏮ play/pause ⏭, speed menu 1.0x/1.25x/1.5x/2.0x, время тек/общ) + «Разделить» «Удалить» + timeline zoom slider (1×–4×). TransportBar pill dissolves into this row.
- Modify: `Sources/QreataApp/Views/Main/MainTopBar.swift` — editor mode: «← Библиотека», title, Spacer, undo/redo (ONE set, moved here), «Экспорт» (qreataPrimary). «Записать» and trial pill hidden on `.editor` screen (export gating unchanged — Экспорт still checks license). EditorToolbar.swift DELETED (its contents merge into MainTopBar editor mode); undo/redo removed from TimelineView toolbar (keyboard shortcuts stay).
- Modify: `Sources/QreataApp/PlayerController.swift` — `var playbackRate: Float = 1.0` applied to all players on play (and live when changed during playback); doc comment: uniform rate on all tracks preserves the session-time canon (positions map identically). Keep seek/pause logic intact.
- Modify: `Sources/QreataApp/Views/TimelineView.swift` — horizontal `ScrollView` wrapping tracks; `timelineScale: CGFloat` (1–4) multiplies `TimelineGeometry` width; all gestures keep working through the SAME named coordinate space (verify trim/scrub after wrapping!).
- Modify: `Sources/QreataApp/Views/EffectsPanelView.swift` — becomes the contextual panel content switch (sections regrouped per EditorTool); `EditorPanelTab` enum + its tests replaced by `EditorTool` tests (delete `EditorPanelTabTests`, add `EditorToolTests`: availability matrix, titles non-empty, raw values stable).
- Test: `Tests/QreataAppTests/EditorToolTests.swift`.

- [ ] TDD EditorTool; implement shell; ImageRenderer PNG self-check; full suite; commit `feat(macos): Tella-style editor shell — tool rail, script panel, unified top bar`.

---

### Task 3: Timeline v2 — waveform, word tokens, cut markers

**Files:**
- Create: `Sources/EditModel/WaveformPlan.swift` — pure:

```swift
/// Downsampled peak buckets for drawing: input mono samples + target bucket count → [0,1] peaks.
public enum WaveformPlan {
    public static func buckets(samples: [Float], bucketCount: Int) -> [Float]   // max(abs) per bucket, normalized to global peak (all-silence → zeros)
    /// Maps session-time window to sample indices given micLeadIn and sampleRate; negative leadIn valid.
    public static func sampleRange(sessionStart: Double, sessionEnd: Double, micLeadIn: Double, sampleRate: Double, totalSamples: Int) -> Range<Int>
}
```

- Create: `Sources/EditModel/CutMarkerPlan.swift` — pure: given `segments: [EditSegment]` + `sourceDuration`, returns `[CutMarker{editedTime: Double, removedSeconds: Double}]` for every gap between consecutive segments (and leading/trailing trims), label «−N,Nс» formatting helper (ru comma, one decimal).
- Create: `Sources/QreataApp/MicSampleReaderLive.swift` — AVAssetReader: mic.m4a → mono Float samples downsampled to ~2000 samples/min (rate documented); async, cached per project; `Live` suffix (coverage-exempt), thin.
- Create: `Sources/QreataApp/Views/Timeline/WaveformLane.swift` (Canvas bars, `Theme.Light` muted bars / accent under playhead-passed region), `Sources/QreataApp/Views/Timeline/WordTokenLane.swift` (transcript segments→ word chips по таймстампам; click chip → seek; chips clipped to visible edited ranges), cut markers drawn in `SegmentLane` or a thin overlay lane («−N,Nс» pill at each cut point).
- Modify: `TimelineView.swift` — lane stack: ruler → WaveformLane (28pt, if mic) → SegmentLane (filmstrip) → WordTokenLane (20pt, if transcript) → ZoomLane; total height + coordinate space integrity preserved (trim/scrub/tap re-verified).
- Tests: `Tests/EditModelTests/WaveformPlanTests.swift` (buckets math incl. empty/short input, normalization, all-silence; sampleRange incl. negative leadIn and clamping), `CutMarkerPlanTests.swift` (no cuts → empty; middle gap; leading trim; label format «−1,5с»).

- [ ] TDD pure types; implement lanes; full suite; commit `feat(macos): timeline v2 — waveform, word tokens, cut markers, zoom`.

---

### Task 4: Word timestamps + strike-word-to-cut (главная фича)

**Files:**
- Modify: `Sources/Transcription/Transcript.swift` — additive:

```swift
public struct TranscriptWord: Codable, Equatable {
    public let start: Double; public let end: Double; public let text: String
}
// TranscriptSegment += public let words: [TranscriptWord]?   (optional, old JSON decodes)
```

- Modify: `Sources/Transcription/WhisperKitEngineLive.swift` — `DecodingOptions(..., wordTimestamps: true)`; map WhisperKit word timings (segment.words) into `TranscriptWord` (session-time: apply the same offset math the segment times already use — read the current mapping first).
- Create: `Sources/Transcription/WordCut.swift` — pure:

```swift
/// Which words are currently cut: a word is visible iff its midpoint lies inside any segment (source-time).
public enum WordCut {
    public static func isVisible(word: TranscriptWord, segments: [EditSegment]) -> Bool
    /// Range to remove for a set of words: per-word [start,end] merged, with small padding (0.04s) clamped to neighbors.
    public static func removalRanges(words: [TranscriptWord], padding: Double) -> [TimeRange]
}
```

- Modify: `Sources/QreataApp/Views/Editor/ScriptPanelView.swift` — words rendered as flowing text (per segment paragraph); word click → seek; word(s) selected + Delete/клик по ножницам → `viewModel.removeSourceRanges(WordCut.removalRanges(...))` (one undo step); cut words shown strikethrough+muted (derived via `WordCut.isVisible` — undo automatically un-strikes); segments without words fall back to whole-segment behavior (old projects).
- Modify: `Sources/QreataApp/TranscriptionViewModel.swift` — expose words; re-transcribe button «Обновить транскрипт» in Script panel for old projects without words (deletes transcript.json, restarts engine).
- Tests: `Tests/TranscriptionTests/WordCutTests.swift` (visibility across cut/kept segments; removal merge+padding; empty), `TranscriptCodingTests` (old JSON without words decodes; round-trip with words), engine mapping test if a seam exists (else document manual check).

- [ ] TDD; implement; full suite; commit `feat(macos): word-level transcript and strike-word-to-cut editing`.

---

### Task 5: One-click cleanup — silences + filler words («Обрезка» panel)

**Files:**
- Create: `Sources/EditModel/SilenceDetector.swift` — pure:

```swift
/// Energy-based silence detection over waveform buckets (same PCM pipeline as WaveformPlan).
public enum SilenceDetector {
    public struct Settings: Equatable { public var threshold: Float = 0.06; public var minDuration: Double = 0.8; public var edgePadding: Double = 0.12 }
    /// samples in session-time via sampleRate+micLeadIn; returns merged silence ranges (source-time), each ≥ minDuration, shrunk by edgePadding on both sides.
    public static func ranges(samples: [Float], sampleRate: Double, micLeadIn: Double, duration: Double, settings: Settings) -> [TimeRange]
}
```

- Modify: `Sources/Transcription/FillerWordDetector.swift` — when `segment.words` present, candidate ranges become word-accurate (word bounds + 0.04s padding) instead of whole-segment; segment-level fallback preserved; confidence rules unchanged.
- Modify: `Sources/QreataApp/Views/EffectsPanelView.swift` (cut tool content) — «Обрезка» panel: card «Молчания»: «Найдено N молчаний — убрать M,M сек» + button «Убрать молчания»; card «Слова-паразиты»: «N слов — убрать M,M сек» + «Убрать слова-паразиты» (only .high confidence auto; .review listed with checkboxes); both apply via `viewModel.removeSourceRanges` (one undo step each); after apply — re-analyze against new segments (already-removed ranges excluded: intersect candidate ranges with current segments first — pure helper `CleanupPlanner.remaining(ranges:segments:)` in EditModel + tests).
- Tests: `Tests/EditModelTests/SilenceDetectorTests.swift` (synthetic samples: pure silence, speech-silence-speech, below-min-duration ignored, edgePadding shrink, negative leadIn), `CleanupPlannerTests.swift`, extend `FillerWordDetectorTests` for word-accurate ranges.

- [ ] TDD; implement; full suite; commit `feat(macos): one-click silence and filler-word cleanup`.

---

### Task 6: Final verification

- [ ] Full `swift test`; `./scripts/check-coverage.sh` (≥95 must pass — add tests to new pure types if short); `swift build` warning-free.
- [ ] `scripts/make-app.sh` rebuild + install /Applications/Qreata.app («Qreata Dev»), launch, log clean.
- [ ] ImageRenderer PNG renders of: library screen, editor shell, timeline with waveform — eyeball for light-theme artifacts (white-on-white, dark leftovers) — fix trivial ones.
- [ ] Commit fixups `fix(macos): editor redesign integration fixups`.

## Self-Review

- Spec stages: 1 = Tasks 1–2, 2 = Task 3, 3 = Task 4, 4 = Task 5. Duplicated-buttons cleanup (user's screenshot complaint) = Task 2 top-bar merge. Light-everywhere decision = Task 1.
- Known risks from recon are baked into task notes: `.preferredColorScheme` removal, AppKit window bg, coordinate-space integrity after ScrollView, additive transcript schema, coverage gate on new pure types, Theme.Launcher aliasing.
- Types consistent: EditorTool, WaveformPlan, CutMarkerPlan, TranscriptWord, WordCut, SilenceDetector, CleanupPlanner cross-checked between tasks.

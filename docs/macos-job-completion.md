# Mac jobs: delivery and revision gaps

Source baseline: `origin/main` a23f7ae (0.1.9). The SRT work below is a branch change;
it must not be advertised as available in the public DMG until a release includes it.

| Job | Existing source-backed workflow | Gap / next acceptance criterion |
| --- | --- | --- |
| Record a lesson and deliver video with separate subtitles | Local transcript, word cuts, burned-in captions, MP4 export. This change adds a separate SRT save action. | Review ASR text and delivery in an actual target player. Sound descriptions/speaker labels are not generated; this is not automatic accessibility compliance. |
| Maintain a client video instruction | Append clips, rerecord a segment, replace screen while keeping audio, voiceover while keeping video. | Add **Duplicate / Save As** in the project library: edits to the revision must not modify the original bundle. No such action was found in the current library/editor UI. Until then, duplicate the complete `.qreataproj` bundle in Finder before editing. |
| Correct voice/picture after recording | Screen freezes, track-specific non-destructive media edits, voiceover for a selected range. | Voiceover uses the system microphone; add input selection, level preview and an explicit input name. Transcript refresh currently reads the original/materialized recorded microphone, not `trackMediaEdits`; recognize the replaced mix and persist a reliable transcript revision before allowing its SRT. |
| Upload a lesson/instruction into Notion or another destination | MP4 export follows project geometry; `ExportRequest` carries project, edit state, manifest and destination. | Add a smaller-file export preset and estimated/actual size. Verify the destination's limits and a real upload instead of claiming a special integration. |
| Deliver a consistent revision package | MP4 and SRT can be saved manually to the same folder. | Later: one action producing MP4 + SRT + a revision manifest. Include an edit/transcript version or digest, detect stale sidecars, and test cancellation without a misleading partly completed package. |
| Review a client video in the cloud | Cloud upload/review code exists in the project. | End-to-end validation of the live service, playback, comments and views remains a validation gap; absence of validation is not evidence that the feature is absent. |

## SRT behavior in this change

Open **Script** and choose **Export subtitles (.srt)** / **Экспорт субтитров (.srt)**.
The native macOS save panel writes a local UTF-8 file atomically. Cancel does not write.
MP4 export remains a separate action. Use the same edit for both files; editing after
saving subtitles requires saving them again. The SRT action does not emit the app's
successful movie-export milestone. It neither transcribes nor contacts a service.

The mapper works in session time and walks each edit occurrence in output order.
It accounts for removed source ranges, segment speed, repeated/reordered ranges,
microphone mute/zero gain and muted segments. Captions remain independent of the
burned-in captions toggle. Source microphone lead-in has already been applied by
`TranscriptionViewModel` before it exposes a completed transcript.

Word-timed transcripts select retained words by midpoint, matching word editing;
cue edges clip to the retained source range. This does not provide phoneme-level
precision. Screen freezes preserve the audio and its source timestamps; only the
picture holds, so they do not add time to the sidecar. Consecutive words are grouped, breaking
after eight words, four output seconds, eighty characters or a long pause. Adjacent
cue overlaps are shortened, equal starts merged, and empty millisecond intervals
omitted. Unicode text is retained; whitespace/control separators are flattened and
literal `<`, `>` and `&` escaped so they cannot create SRT blocks or styling tags.

Safety boundaries are explicit:

- A phrase-only older transcript can be exported when the entire phrase remains.
  Cutting through that phrase requires refreshing to obtain word timings.
- A retained, audible microphone replacement/silencing range is rejected because
  its original transcript no longer describes the audio. Refresh is not presented
  as a workaround for this unsupported mix. Screen-only replacements are allowed.
- Unknown microphone/session alignment, invalid timestamps, no retained transcribed
  speech and file-writing failures produce visible messages. There is no fallback
  to stale text. System audio is not automatically transcribed by this action.

## Verification

Automated tests cover output times after cuts, quarter/double/quadruple speed,
reordered/repeated ranges, trim-boundary words, Unicode/markup/block separators,
hour rollover, malformed timestamps, muted/removed/replaced microphone speech,
phrase-only compatibility, empty input, save cancellation, failed writes/retry,
and an actual UTF-8 file round trip.

Verified on 2026-10-31:

- `swift test`: 981 tests, 3 opt-in media/demo tests skipped, 0 failures; includes
  18 new subtitle mapper/save tests.
- `swift build -c release --product QreataApp`: passed. EN/RU strings pass `plutil`.
- Separate packaged QA app, unique bundle ID and fixture-only library: actual
  RU button → native save panel → Cancel, then save → visible success. The saved
  UTF-8 bytes match the expected sidecar. EN/RU labels fit the regular 280pt
  Script panel; SRT works with burned-in captions off. No new TCC grants.
- Ordinary native MP4 export completes. The 5.75-second edit produces 173 video
  frames (5.766667 s at 30 fps), AAC 5.788333 s including encoder padding.
- `ffprobe` recognizes the saved file as `subrip`. Target-player playback is
  **not verified**. The local FFmpeg lacks the subtitles/libass rendering filter,
  and its ASS conversion retains escaped HTML entities as text. Check literal
  `<`, `>` and `&` rendering in the intended SRT player before distribution.

### Reproduce the native smoke check

The disposable copy is `/tmp/qreata-subtitles-qa/SRT-synthetic.qreataproj`.
Its screen is fictional test footage copied from the measurement fixture; audio
is a quiet generated tone, and `transcript.json` is explicitly synthetic timing
data (this does not test speech recognition). Source words are `First` at
0.5–1 s, `Removed` at 1.5–2 s, and `Последний 👩‍💻 & <sample>` at 3–4 s.
The edit keeps 0–1.5 s at 2×, then 2.5–5 s at 0.5×. A screen freeze at
0.6–1 s preserves audio timing.

1. Open `/tmp/QreataSubtitleQA.app` (isolated QA ID
   `ru.qreata.studio.subtitleqa20261031`, library `/tmp/qreata-subtitles-qa`).
   Do not use or change the real app's library. Choose the synthetic project.
2. In Script, leave **Captions in video** off. Choose **Export subtitles (.srt)**,
   cancel once, then save `/tmp/qreata-subtitles-qa/native-subtitles.srt`.
3. Expect two cues: 00:00:00,250–00:00:00,500 (`First`), and
   00:00:01,750–00:00:03,750 (Unicode sample, with `<>&` escaped in the file).
   `Removed` must be absent. Compare with `/tmp/qreata-subtitles-qa/expected.srt`.
4. Actions → Export → save `matching-edit.mp4` in the same folder. Confirm Done.
   Import the sidecar in the intended target player and check cue timing and
   literal symbol rendering; that playback check remains outstanding.

Local evidence: `/tmp/qreata-subtitles-qa/script-en.png`,
`native-subtitles.srt`, `matching-edit.mp4`; logs
`/tmp/qreata-jobs-full-tests.log`, `/tmp/qreata-jobs-release.log`, and
`/tmp/qreata-jobs-package.log`. The QA bundle has no bundled Whisper model and
was tested only with the saved synthetic transcript; it is not a release DMG.

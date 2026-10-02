# 4K recording diagnostics — 2 October 2026

## Before capture priority changes

Real screen + camera + microphone + system audio recording, 2160p at 30 fps.

| Duration | Saved resolution | Saved duration | Maximum recorder RSS | Result |
| --- | --- | --- | --- | --- |
| 60 seconds | 3456×2160 | 60.174 seconds | 75.8 MB | FAIL: shortened microphone and system audio chunks |
| 300 seconds | 3456×2160 | 300.270 seconds | 93.8 MB | FAIL: shortened screen/audio chunks and a 267 ms camera gap |

The one-minute run overlapped a Swift build. The five-minute run did not.
Neither run restarted its screen stream. The host was heavily loaded (load
average around 40 on an M1 Mac); at least 30 GB disk space remained. These
observations do not establish that 4K is stable on a normally loaded machine.

The saved file resolution confirms that the 4K setting is applied. The failing
checks concern capture continuity, not a fallback to 1080p. Existing proportions
are preserved rather than forcing a 16:9 crop.

The harness now checks saved media duration and resolution, and treats stream
restart/degradation as failure. Synthetic harness fixtures confirmed rejection
of a five-second recording requested as 60 seconds and rejection of 1080p;
a valid 2160p profile passed the profile gate. These fixtures are not recording
acceptance results.

## Follow-up

Capture queues now have user-initiated priority. The 2160p screen encoder requires
hardware acceleration and disables frame reordering. Real follow-up capture
results are required before claiming extended 4K reliability.

### Queue priority follow-up — PASS

A second 300-second recording with only the queue priority change passed
`validate` and chunk-aware `sync-check`: 3456×2160, duration 300.278 seconds,
maximum recorder RSS 91.1 MB, minimum disk space 31.6 GB. Maximum inter-chunk gaps:
screen 0 ms, system audio 0 ms, microphone 0 ms, camera 33 ms. No capture restarts
or shortened chunks. This is a five-minute result, not a one-hour acceptance.

The old stop-time log incorrectly compared the first five-second chunk with the
whole recording duration. That diagnostic now defers to chunk-aware validation
for rolling media; it does not claim that unprobed chunks passed.

### Hardware encoder follow-up — PASS

A 60-second real capture with the priority and encoder changes passed both
checks: 3456×2160, duration 60.072 seconds, maximum recorder RSS 63.8 MB. `ffprobe`
confirmed `has_b_frames=0` in the saved screen video. Microphone and system audio
reported zero dropped buffers. This shorter test checks encoder compatibility;
it does not replace the five-minute priority test or the outstanding one-hour run.

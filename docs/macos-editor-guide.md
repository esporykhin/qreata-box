# Editor instructions

## Rerecord a segment

Select a fragment on the timeline, open **Segment**, then choose **Rerecord**.
This feature is referred to as “Replace Take” in older specifications; the button
in the English interface is **Rerecord**.

To replace only the screen recording, choose **Rerecord video · keep audio**.
To replace narration, choose **Record voiceover · keep video**. The selected
fragment determines the interval to replace.

## Find filler words

The editor detects Russian and English fillers in the transcript. Short segments
containing only vocal hesitations (for example, Russian “эээ” or English “um” and
“uh”) can be removed automatically. Words such as “like”, “well”, and phrases such
as “you know” can carry meaning; review them before removing. Candidates use word
timestamps where available and otherwise cover the transcript segment. Detection
requires the word to be present in the transcript.

## Recording quality

Choose **4K** for a screen recording with a height of 2160 pixels. The original
screen proportions are preserved. Quality is selected before recording; no frame
rate setting is needed. Extended 4K reliability is tracked separately in the
[recording acceptance reports](acceptance/).

## Separate subtitles

In **Script**, choose **Export subtitles (.srt)** to save a local UTF-8 sidecar for
the current edit. Review the recognized words, then export the matching MP4
separately. After changing the edit, save a new SRT. The burned-in captions toggle
does not control this separate file.

An older phrase-only transcript needs a refresh if a cut crosses a phrase.
Replaced/silenced microphone ranges are not supported for sidecar export yet:
their transcript still describes the original voice. See the
[job completion notes](macos-job-completion.md) for scope and remaining checks.

# Qreata macOS Launcher and Settings Usability

## Problem

The recorder launcher currently changes its own window geometry when the user changes the
recorded camera self-view shape or size. At the persisted `square` / `medium` setting the
installed build exposes a 320 pt content width. Shape controls and device controls exceed
that width, are clipped on both sides, and make basic configuration hard to understand.
The launcher also substitutes decorative traffic lights for a dependable close control,
while device menus do not expose a consistent close action or bounded scrolling.

## Product Direction

The launcher is a stable recorder control surface. Camera shape and size configure the
self-view that appears in a recording; they must not reshape the launcher itself. Keep the
camera-first full-bleed preview, but place every control in a predictable, bounded layout
that remains usable with long device names and device lists.

## Requirements

1. Use a stable rectangular launcher window of at least 360 by 500 pt. Persist its position,
   but do not persist or restore a stale content size.
2. Keep the live camera preview full-bleed with legible overlays and clear visual hierarchy.
3. Provide an explicit `xmark` close button with a hit target of at least 28 pt. It must hide
   the launcher through an explicit callback, not through `NSApp.keyWindow`.
4. Treat self-view shape and size as recording settings only. All options must fit inside
   the launcher without horizontal clipping.
5. Keep microphone, camera, and display controls within the available width. Long labels
   must truncate without changing the layout.
6. Every settings surface must close with an explicit `xmark`, an outside click, and Escape.
7. Device lists must scroll within a bounded height. No menu may extend outside the launcher.
8. The record button and settings controls must never overlap at supported content sizes.
9. Preserve the existing recording resilience behavior: power assertion, stream-death
   continuation, partial-success stop, and disk-full camera retry protection.
10. Add focused tests for pure window/layout policy and run the complete Swift test suite.

## Acceptance

- A window-only screenshot contains no horizontally clipped controls or text.
- Close, advanced settings, and all three device menus expose a visible close affordance.
- Long device names and lists remain usable through truncation and scrolling.
- Changing camera shape or size does not resize or remask the launcher window.
- The complete Swift test suite passes.
- The app is rebuilt, installed at `/Applications/Qreata.app`, relaunched, and visually
  checked from the installed binary.

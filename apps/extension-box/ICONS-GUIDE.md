# Qreata Extension Icons Guide

## Where To Place Icons

All icons should be stored in: `apps/extension-box/assets/`

## Required Icons

### 1. Main Extension Icons

These icons are shown by Chrome and should be provided in **PNG** or **SVG** format:

Files:

- `icon-16.png` or `icon-16.svg` - 16x16 pixels
- `icon-32.png` or `icon-32.svg` - 32x32 pixels
- `icon-48.png` or `icon-48.svg` - 48x48 pixels
- `icon-128.png` or `icon-128.svg` - 128x128 pixels

Where they are used:

- **16px** - browser toolbar
- **32px** - toolbar on Retina displays
- **48px** - extensions management page (`chrome://extensions/`)
- **128px** - installation flow and Chrome Web Store

Paths:

```text
apps/extension-box/assets/icon-16.png
apps/extension-box/assets/icon-16.svg
apps/extension-box/assets/icon-32.png
apps/extension-box/assets/icon-32.svg
apps/extension-box/assets/icon-48.png
apps/extension-box/assets/icon-48.svg
apps/extension-box/assets/icon-128.png
apps/extension-box/assets/icon-128.svg
```

### 2. Recording State Icons

These icons are shown while screen recording is active:

Files:

- `icon-recording-16.svg` - 16x16 pixels
- `icon-recording-32.svg` - 32x32 pixels
- `icon-recording-48.svg` - 48x48 pixels
- `icon-recording-128.svg` - 128x128 pixels

Paths:

```text
apps/extension-box/assets/icon-recording-16.svg
apps/extension-box/assets/icon-recording-32.svg
apps/extension-box/assets/icon-recording-48.svg
apps/extension-box/assets/icon-recording-128.svg
```

## Icon Design Recommendations

### Main Icon

- should reflect the Qreata brand
- should stay simple and recognizable
- should remain readable at 16px
- should use Qreata brand colors when possible

### Recording Icon

- should look visually different from the main icon
- usually includes a red dot or red accent
- should clearly signal active recording
- a common pattern is the main icon with a red circle in one corner

## File Formats

### PNG

- supported everywhere
- useful for photo-realistic artwork
- may look less crisp on Retina displays
- recommendation: export at higher physical resolution if needed

### SVG

- scales without quality loss
- ideal for Retina displays
- usually smaller in file size
- does not fit every advanced effect
- recommendation: preferred format for extension icons

## Current Manifest Configuration

```json
{
  "icons": {
    "16": "assets/icon-16.svg",
    "32": "assets/icon-32.svg",
    "48": "assets/icon-48.svg",
    "128": "assets/icon-128.svg"
  },
  "action": {
    "default_icon": {
      "16": "assets/icon-16.svg",
      "32": "assets/icon-32.svg",
      "48": "assets/icon-48.svg",
      "128": "assets/icon-128.svg"
    }
  }
}
```

## How To Replace Icons

1. Prepare the Qreata icons in the required sizes.
2. Save them into `apps/extension-box/assets/`.
3. Use the exact file names listed above.
4. Rebuild the extension with `npm run build`.
5. Reload the extension in Chrome.

## Helpful Tools

- **Figma** for design
- **SVGOMG** ([jakearchibald.github.io/svgomg](https://jakearchibald.github.io/svgomg/)) for SVG optimization
- **ImageOptim** for PNG compression on macOS
- **TinyPNG** ([tinypng.com](https://tinypng.com/)) for online PNG compression

## Icon Checklist

After replacing the icons, verify:

1. the toolbar icon in the browser at 16px and 32px
2. the icon on `chrome://extensions/` at 48px
3. the extension popup
4. the recording-state icon, if you use `icon-recording-*`

## Notes

- the repository already includes SVG icons, but they may still be placeholders
- replace them with final Qreata brand assets
- make sure the icons are readable on both light and dark backgrounds
- for Chrome Web Store distribution you will also need:
  - a 440x280 promotional image
  - screenshots at 1280x800 or 640x400

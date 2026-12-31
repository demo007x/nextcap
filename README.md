<div align="center">

# ⛳️ NextCap

**Screenshots, scrolling captures, and screen recording in one menu bar icon**

Frame, annotate, copy — in one motion. Stitch long pages by scrolling, and record motion demos as looping GIFs or MP4 video.
Pure AppKit + SwiftUI, zero third-party dependencies, fully offline.

[Install](#-install) · [Features](#-features) · [Testing](#-testing) · [Changelog](CHANGELOG.log) · [License](#-license)

[![Release](https://img.shields.io/github/v/release/demo007x/nextcap?label=release&color=4c8dff)](https://github.com/demo007x/nextcap/releases)
[![Downloads](https://img.shields.io/github/downloads/demo007x/nextcap/total?label=downloads&color=4c8dff)](https://github.com/demo007x/nextcap/releases)
[![Build](https://github.com/demo007x/nextcap/actions/workflows/build.yml/badge.svg)](https://github.com/demo007x/nextcap/actions/workflows/build.yml)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20arm64%20%2B%20x86__64-black?logo=apple&logoColor=white)](#-install)
[![License](https://img.shields.io/badge/license-GPL--3.0--or--later-green)](LICENSE)
[![Stars](https://img.shields.io/github/stars/demo007x/nextcap?label=stars&color=4c8dff)](https://github.com/demo007x/nextcap/stargazers)

[中文](README.zh-CN.md) · **English**

<img src="docs/assets/editor-window.png" alt="The NextCap editor: a tool rail on the left, the capture in the middle, and color, width and background options along the bottom"/>

*The full editor — tool rail, canvas, and the options row. Annotations are drawn by the same renderer that writes the exported file.*

</div>

---

## 🤔 Why NextCap

Most screenshot tools are either bloated subscription suites, or charge separately for long captures, GIFs, and annotations. NextCap puts the three most frequent jobs behind one free menu bar icon:

- **Fast**: freeze the screen → frame → annotate on release, with no window pop-up in between
- **Complete**: scrolling stitch, screen recording with GIF and MP4 export, OCR, pins, and a 15-language UI, all done locally
- **Light**: a single executable, zero dependencies, zero subscriptions, zero telemetry

> NextCap is extracted from the capture core of [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) (about 17,500 lines), decoupled from a dozen feature modules, and continues as a standalone single-purpose app.

## ✨ Features

### Capture

- **Region capture.** Freeze the screen, then frame the area, with window snapping, a pixel magnifier at the cursor, and a color picker.
- **Window and full-screen capture.** A window is read from its own buffer, so its corners stay round and neighboring windows never leak in.
- **Repeat a region.** The menu bar repeats the last captured region in one step and opens the inline editor, ready to annotate.
- **Offline OCR.** Recognize text and QR codes with Vision, entirely on device.

### Annotate and edit

- **Inline annotation.** Releasing the mouse captures nothing: the frame stays over the untouched screen and a pill toolbar floats along its edge — 15 tools, inline color / width / style, and the scroll / record buttons that start those sessions with the same region. The picture is taken when you press ✓ (or Return), which copies it and records it in history; ✕ drops the frame without capturing anything. Picking the recording or scrolling-capture tool needs no confirm step: their session starts as soon as the frame is drawn.
- **Eyedropper.** The pipette at the end of the color row reads a color from the capture: a pixel loupe beside the cursor shows HEX / RGB, dragging previews live, release applies the color and stays in picking mode, `C` copies the HEX value, `⇧C` copies `rgb(...)`, and `Esc` or right-click leaves. The picked color is kept as a custom swatch.
- **Words and panning.** With the select tool, click or drag recognized text to select words and `⌘C` copies the text instead of the image; drag empty canvas to pan, any drag pans once the canvas is zoomed, and `⌥` keeps word selection there. The `1` button returns to 100% (`⌘1`), and the select tool's second-level row carries the zoom slider inline. Dragging any edge or corner of the pinned region resizes it live (each side moves on its own, clamped to the screen); with the select tool, dragging empty canvas at fit slides the whole frame over the frozen screen and re-crops to where it landed, with marks riding along.
- **Full editor.** Arrows, shapes, freehand, text, mosaic and blur, crop, watermark, and background, with undo / redo and per-tool shortcuts.
- **Pins and history.** Keep a capture on screen as a pin, or reopen any recent capture from history. A dedicated shortcut picks a local image (PNG, JPEG, HEIC, TIFF, GIF, BMP, WebP) from disk and opens it in the full editor.

### Scrolling and recording

- **Scrolling capture.** Scroll automatically or by hand; frames are compared and stitched into one long image, fixed headers and footers are deduped, and a live preview shows the stitched height. If the match is lost for a moment it re-anchors and keeps going instead of aborting.
- **GIF recording.** Record after a countdown, pause and resume, trim head and tail, pick a size (540 / 800 / 1200) and smoothness (8 / 12 / 15 fps), and export a looping GIF. Paused time never enters the result, and the temporary mp4 is deleted right after.
- **One recorder, two exports.** After recording, the editor switches between GIF and MP4 before saving; recording carries no sound.

### Share and system

- **Sharing.** Copy to the clipboard, save to a file, or hand off to the system share sheet.
- **Global shortcuts.** Registered with Carbon and recordable in Settings, one row per action.
- **App pane.** Appearance (system / light / dark), interface language (15 languages or follow the system), launch at login, and Screen Recording / Accessibility status with request and System Settings shortcuts.
- **15 languages.** Fully offline string tables.

<div align="center">

| Light | Dark |
|---|---|
| ![Settings · light](docs/assets/settings-light.png) | ![Settings · dark](docs/assets/settings-dark.png) |

*A native-style preferences window with a five-category sidebar; appearance and language follow the system by default and can be overridden in App.*

</div>

## 📥 Install

1. Download the latest `NextCap-<version>-universal.dmg` from [Releases](https://github.com/demo007x/nextcap/releases/latest).
2. Open the dmg and drag NextCap into Applications.
3. Launch it and click the menu bar icon to start.

The app is ad-hoc signed and not notarized, so Gatekeeper blocks the first launch. **Right-click the icon in Applications → Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/NextCap.app
```

**Requirements**: macOS 14 Sonoma or newer, on Apple Silicon or Intel.

## 🔨 Build from source

```sh
git clone https://github.com/demo007x/nextcap.git
cd NextCap
./build.sh             # debug
./build.sh -c release  # release
.build/debug/NextCap
```

Xcode Command Line Tools are the only requirement.

> `build.sh` builds `arm64` and `x86_64` together and links them into a universal binary by default; pass `--arch` to build a single slice. The script pins the SDK explicitly: with Command Line Tools only, a newer SDK lacks the SwiftUI macro plugin (`SwiftUIMacros`), which the script already works around. With a full Xcode installed, plain `swift build` works too.

## 🧪 Testing

```sh
./selftest.sh   # headless self-test, results in .build/selftest/selftest_results.log
```

Covers the inline toolbar against real laid-out coordinates, shortcut switching, undo/redo, pixel-exact inline export, and other core paths. The self-test runs in a temporary HOME and never touches your preferences or clipboard.

<details>
<summary><strong>🪝 Debug hooks (environment variables, <code>Support/DebugHooks.swift</code>)</strong></summary>

Editor / selection:

| Variable | Effect |
|---|---|
| `NEXTCAP_SELFTEST=1` | Run the self-test and exit (relaunches itself in a temporary HOME) |
| `NEXTCAP_DEMO_INLINE=1` | Open the inline editor with a synthetic screenshot |
| `NEXTCAP_DEMO_WINDOWED=1` | Open the full editor window |
| `NEXTCAP_DEMO_POS=bottom` | Selection hugging the bottom edge (verifies the toolbar flips up) |
| `NEXTCAP_DEMO_REGION=x,y,w,h` | Set the selection (global Cocoa coordinates) |
| `NEXTCAP_DEMO_TOOL=arrow,text,…` | Preselect tools (multiple allowed) |
| `NEXTCAP_DEMO_TEXT=x,y,text` | Create a text annotation and enter editing; `_COMMIT=1` commits immediately, `_KEYS=1` types it with synthetic key events |
| `NEXTCAP_SELECT_RECT=x,y,w,h` | With `NEXTCAP_DEMO_REAL`: confirm programmatically as a scrolling capture to verify the hand-off |
| `NEXTCAP_SELECT_CAPTURE=x,y,w,h` | Same, confirmed as a normal capture |
| `NEXTCAP_DEMO_REAL=1` | Open the real selection panel (full orchestration path); `NEXTCAP_DEMO_REAL_TOOL=recording\|scrolling` preselects a tool |

Window / settings:

| Variable | Effect |
|---|---|
| `NEXTCAP_SNAPSHOT=/path/x.png` | Render a window offscreen to PNG and exit — works with the display asleep or locked |
| `NEXTCAP_OPEN_SETTINGS=1` | Open the settings window |
| `NEXTCAP_OPEN_SETTINGS_TAB=shortcuts\|save\|editor` | Open one category only |
| `NEXTCAP_SNAPSHOT_SETTINGS=/path/x.png` | Show the settings window, wait for its first draw, then render it to a file and exit — needs an awake display (`_TAB` picks a page; light by default, `_DARK=1` renders dark) |
| `NEXTCAP_OPEN_RECENT=1` | Open the recent-capture window |

Recording probes:

| Variable | Effect |
|---|---|
| `NEXTCAP_RECORD_AUTOEXPORT=/path/x.gif\|mp4` | Export right after a real recording (headless quality check) |
| `NEXTCAP_GUIDE_PROBE=1` | Show the recording-region outline alone |
| `NEXTCAP_RECORD_PROBE=1` | Build an animated window → real capture → GIF and MP4 export → read-back check |

Scrolling probes:

| Variable | Effect |
|---|---|
| `NEXTCAP_SCROLL_PROBE=down\|up\|up-header` | Run the real stitching flow downward/upward and verify pixel by pixel, printing `RESULT MATCH` |
| `NEXTCAP_SCROLL_PROBE_PREVIEW=1` / `_EDITOR=1` | Capture the scrolling preview / the edit card after completion |
| `NEXTCAP_SCROLL_PROBE_WHEEL=1` / `_PAN=middle\|space` / `_SLIDER=1` | Verify wheel scrolling, canvas panning, and the zoom slider |

Synthetic captures carry a `synthetic` marker and never enter recent-capture history.

</details>

## 🔐 Privacy

NextCap is fully offline: no account, no analytics, no telemetry, and no network requests at all. Captures, OCR, and scrolling stitching run on this Mac.

## 🔒 Permissions

| Permission | Why |
|---|---|
| 🖥️ Screen Recording | Requested by the system on the first capture |
| ♿ Accessibility (optional) | Window snapping confirmation and keyboard scrolling in scrolling capture |

## 🗑 Uninstall

Quit NextCap from the menu bar and drag it from Applications to the Trash. To remove its data as well:

```sh
rm -rf ~/Library/Application\ Support/com.nextcap.app
```

## 📁 Project layout

```
Sources/NextCap/
├── App/            Menu bar entry (MenuBarExtra + Settings)
├── Core/           Shortcut roles, preference keys, localization (15 full string tables)
├── Services/       Capture engine, region selection, scrolling stitch, editor, renderer, sharing, OCR, recording, GIF/video export
├── UI/             Editor views, native-style settings window, history window
└── Support/        Self-test, debug hooks, and probes
```

## 🗺 Scope & trade-offs

What this project deliberately does not do:

- No audio recording — screen recording writes video only, as a looping GIF or an MP4
- No cloud sync, accounts, or subscriptions
- No standalone color picker, Dynamic Island, or file shelf (those call sites fall back to equivalent simpler behavior)

## 📚 Documentation

| Document | Content |
|---|---|
| `README.md` / `README.zh-CN.md` | User guide in English / Chinese |
| `AGENTS.md` | Development rules and hard constraints |
| `docs/capture-handoff.md` | Capture hand-off flicker: problem, cause, solution |
| `CHANGELOG.log` | Per-release notes; the GitHub release body is cut from here |
| `release/` | Development notes for each version |

## 🤝 Contributing

Issues and PRs are welcome. Read [AGENTS.md](AGENTS.md) first — it defines the build gate (`./build.sh` + `./selftest.sh`), the no-flicker hand-off constraint, and requires real-device confirmation for UI changes.

## 🙏 Acknowledgements

The capture core began as part of [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) by [Vorssaint](https://github.com/vorssaint), and is reused here under the same license.

## 📄 License

[GPL-3.0-or-later](LICENSE). The original screenshot implementation is copyright Vorssaint; this project's adaptation and trimming are released under the same license.

<div align="center">

**If NextCap saves you time, a star is appreciated ⭐️**

</div>

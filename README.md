<div align="center">

[中文](README.zh-CN.md) · **English**

# ⛳️ NextCap

**Screenshots, scrolling captures, and GIF recording in one menu bar icon**

Frame, annotate, copy — in one motion. Stitch long pages by scrolling; turn motion demos into looping GIFs.
Pure AppKit + SwiftUI, zero third-party dependencies, fully offline.

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black?logo=apple&logoColor=white)](#-getting-started)
[![Arch](https://img.shields.io/badge/arch-arm64%20%2B%20x86__64-orange?logo=apple&logoColor=white)](#-getting-started)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](Package.swift)
[![Dependencies](https://img.shields.io/badge/dependencies-0-success)](#-project-layout)
[![i18n](https://img.shields.io/badge/languages-15-lightgrey)](#-features)
[![Tests](https://img.shields.io/badge/selftest-passing-brightgreen?logo=githubactions&logoColor=white)](#-testing)
[![License](https://img.shields.io/badge/license-GPL--3.0--or--later-green)](#-license)

<img src="docs/assets/editor-inline-arrow.png" alt="NextCap inline annotation: the selection stays pinned and the pill toolbar floats along its edge" width="720"/>

*The selection stays pinned once you release — 15 annotation tools with inline color and width, one click on ✓ to copy.*

</div>

---

## 🤔 Why NextCap

Most screenshot tools are either bloated subscription suites, or charge separately for long captures, GIFs, and annotations. NextCap puts the three most frequent jobs into one free menu bar icon:

- **Fast**: freeze the screen → frame → annotate on release, with no window pop-up in between
- **Complete**: scrolling stitch, GIF recording, OCR, pins, and a 15-language UI, all done locally
- **Light**: a single executable, zero dependencies, zero subscriptions, zero telemetry

> NextCap is extracted from the capture core of [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) (about 17,500 lines), decoupled from a dozen feature modules, and continues as a standalone single-purpose app.

## ✨ Features

| | Feature | In one line |
|---|---|---|
| 📸 | **Region capture** | Freeze the screen → frame, with window snapping, a pixel magnifier, and a color picker |
| 🪟 | **Window / full-screen capture** | Captures the window's own buffer, so corners stay round and neighbors never leak in |
| 🧵 | **Scrolling capture** | Automatic or manual scrolling, stitched frame by frame into a long image, both directions |
| 🎥 | **GIF recording** | Frame a region, record after a countdown, trim, and export a looping GIF (≤ 60 s) |
| 🖍️ | **Inline annotation** | The selection stays pinned, the pill toolbar floats along its edge, copy straight from there |
| ✏️ | **Full editing** | Arrows, shapes, freehand, text, mosaic/blur, crop, watermark, background |
| 📌 | **Pins & history** | Pin to screen, quick preview, recent-capture window |
| 🔗 | **Sharing** | Copy to clipboard, save to file, system share sheet |
| 🔍 | **OCR** | Offline Vision text recognition plus QR detection |
| ⌨️ | **Global shortcuts** | Registered with Carbon, customizable by recording in Settings |
| 🌐 | **Localization** | 15 languages, offline string tables |

<details open>
<summary><strong>🖍️ Inline annotation — the default path</strong></summary>

- Pill toolbar: undo / 15 annotation tools / overflow menu (save, pin, share) / one-click switch to "Record" and "Scrolling capture" (reusing the current selection) / ✕ cancel / ✓ copy and finish
- Context row: color, width, style; the toolbar flips above the selection when it hugs the bottom of the screen
- With auto-copy / auto-save on, the action still runs first and shows a brief confirmation toast; later re-edits (pin context menu, edit latest capture, clipboard/file import) go through the full editor window

</details>

<details>
<summary><strong>🧵 Scrolling capture — a long page in one shot</strong></summary>

- Frame-by-frame diff stitching with automatic dedup of fixed headers and footers; a temporarily lost match re-anchors and continues
- Live stitched-progress preview to the left of the selection; a dark control pill shows the stitched height
- When finished, the long image opens in a centered edit card: scroll inside, pinch to zoom, zoom slider, space or middle-button pan

</details>

<details>
<summary><strong>🎥 GIF recording — motion demos, straight to a file</strong></summary>

- Recording starts after a 3-second countdown (cancellable); the region outline stays and clicks pass through
- Floating pill for pause/resume, restart, stop, and delete; paused time is excluded from the result
- Preview editor: trim head and tail, size (540/800/1200) × smoothness (8/12/15 fps), export as an endless loop
- The temporary mp4 is deleted right after use; no audio, no video export, and free disk space is checked before recording starts

</details>

<div align="center">

| Light | Dark |
|---|---|
| ![Settings · light](docs/assets/settings-light.png) | ![Settings · dark](docs/assets/settings-dark.png) |

*A native-style preferences window with a five-category sidebar that follows the system appearance.*

</div>

## 🚀 Getting Started

**Install from the release**

1. Download the latest `NextCap-<version>-universal.dmg` from [Releases](https://github.com/demo007x/nextcap/releases)
2. Open the dmg and drag NextCap into Applications
3. The app is ad-hoc signed and not notarized, so Gatekeeper blocks the first launch: **right-click the icon in Applications → Open**, or run
   `xattr -dr com.apple.quarantine /Applications/NextCap.app`

**Build from source**: macOS 14+ · Apple Silicon and Intel (universal binary) · Xcode Command Line Tools

```sh
git clone https://github.com/demo007x/nextcap.git
cd NextCap
./build.sh             # debug
./build.sh -c release  # release
.build/debug/NextCap
```

It lives in the menu bar after launch; click the icon to start. The first capture triggers the system screen-recording prompt.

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
| `NEXTCAP_OPEN_SETTINGS_TAB=shortcuts\|save\|editor\|share` | Open one category only |
| `NEXTCAP_SNAPSHOT_SETTINGS=/path/x.png` | Render the settings window offscreen (`_TAB` picks a page, `_DARK=1` forces dark) |
| `NEXTCAP_OPEN_RECENT=1` | Open the recent-capture window |

Recording probes:

| Variable | Effect |
|---|---|
| `NEXTCAP_RECORD_AUTOEXPORT=/path/x.gif` | Export right after a real recording (headless quality check) |
| `NEXTCAP_GUIDE_PROBE=1` | Show the recording-region outline alone |
| `NEXTCAP_RECORD_PROBE=1` | Build an animated window → real capture → GIF export → read-back check |

Scrolling probes:

| Variable | Effect |
|---|---|
| `NEXTCAP_SCROLL_PROBE=down\|up\|up-header` | Run the real stitching flow downward/upward and verify pixel by pixel, printing `RESULT MATCH` |
| `NEXTCAP_SCROLL_PROBE_PREVIEW=1` / `_EDITOR=1` | Capture the scrolling preview / the edit card after completion |
| `NEXTCAP_SCROLL_PROBE_WHEEL=1` / `_PAN=middle\|space` / `_SLIDER=1` | Verify wheel scrolling, canvas panning, and the zoom slider |

Synthetic captures carry a `synthetic` marker and never enter recent-capture history.

</details>

## 🔐 Permissions

| Permission | Why |
|---|---|
| 🖥️ Screen Recording | Requested by the system on the first capture |
| ♿ Accessibility (optional) | Window snapping confirmation and keyboard scrolling in scrolling capture |

## 📁 Project Layout

```
Sources/NextCap/
├── App/            Menu bar entry (MenuBarExtra + Settings)
├── Core/           Shortcut roles, preference keys, localization (15 full string tables)
├── Services/       Capture engine, region selection, scrolling stitch, editor, renderer, sharing, OCR, recording/GIF export
├── UI/             Editor views, native-style settings window, history window
└── Support/        Self-test, debug hooks, and probes
```

| Document | Content |
|---|---|
| `AGENTS.md` | Development rules and hard constraints |
| `docs/capture-handoff.md` | Capture hand-off flicker: problem, cause, solution |

## 🗺 Scope & trade-offs

What this project deliberately does not do:

- No audio recording or video export — GIF is the only recording output
- No cloud sync, accounts, or subscriptions
- No standalone color picker, Dynamic Island, or file shelf (those call sites fall back to equivalent simpler behavior)

## 🤝 Contributing

Issues and PRs are welcome. Read [AGENTS.md](AGENTS.md) first — it defines the build gate (`./build.sh` + `./selftest.sh`), the no-flicker hand-off constraint, and requires real-device confirmation for UI changes.

## 📄 License

[GPL-3.0-or-later](LICENSE), same as upstream. The original screenshot implementation is copyright [Vorssaint](https://github.com/vorssaint/vorssaint-utils); this project's adaptation and trimming are likewise released under GPL-3.0.

<div align="center">

**If NextCap saves you time, a star is appreciated ⭐️**

</div>

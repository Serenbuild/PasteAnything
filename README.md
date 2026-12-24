# PasteAnything

[![Release](https://img.shields.io/github/v/release/Serenbuild/PasteAnything?include_prereleases&style=flat&label=release)](https://github.com/Serenbuild/PasteAnything/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green?style=flat)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-30383c?style=flat&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-arm64-456a76?style=flat)
![Swift · AppKit](https://img.shields.io/badge/Swift-AppKit-e05a35?style=flat&logo=swift&logoColor=white)
![Rust · SQLite](https://img.shields.io/badge/Rust-SQLite-327b94?style=flat&logo=rust&logoColor=white)

A quiet menu-bar clipboard for Apple Silicon Macs. Press **⌃⌥V**, type a few characters and press **Return** to copy the selection. Use **⌘V** to paste, or enable **Paste on Selection** for one-step pasting.

**English** · [简体中文](README.zh-CN.md) · [Apple Silicon builds](https://github.com/Serenbuild/PasteAnything/actions/workflows/mac.yml)

<p align="center">
  <img src="docs/images/home-en.png" width="336" alt="PasteAnything clipboard panel listing five sample entries">
  <br>
  <sub>Clipboard panel with sample data</sub>
</p>

## First launch

1. On macOS 14 or newer, drag the app from the DMG to Applications and launch it. Development builds are ad-hoc signed and have no Apple notarization.
2. Look for the clipboard in the menu bar. No Dock icon, account, network client or startup wizard. If macOS requests clipboard access, allow it to enable history.
3. Copy a new item. PasteAnything starts with your next copy and leaves your existing clipboard and Maccy library alone.

| Operation | Key or control |
| --- | --- |
| Show or dismiss | ⌃⌥V, configurable from the menu |
| Search | Start typing. Chinese substring and ASCII case-insensitive matching |
| Select | ↑ ↓, scroll, or click |
| Choose visible entry | ⌘1 through ⌘5 |
| Pin or unpin | ☆ or ⌘P |
| Delete one | ⌘⌫ |
| Dismiss | Esc |

Choose **Shortcut → Customize…**, press a combination such as **⌃⇧B**, then press Return to save. Esc cancels. Select the default preset to restore ⌃⌥V. Use Control, Option or Command with a key, optionally adding Shift. F1–F20 work alone if the keyboard sends function keys. Cut, copy, paste and quit are reserved. A detected conflict leaves the previous shortcut intact. macOS and other apps may intercept some combinations. Existing presets carry over on upgrade. Recording is local to the shortcut window and requires no Input Monitoring permission.

All settings live in the menu. Automatic pasting is opt-in and requires Accessibility. If the destination changes, the app leaves the selection on the clipboard without sending a key. Pausing skips new copies. Clearing history preserves pins. Lowering the retention limit removes excess unpinned entries immediately.

## Data and limits

- Plain UTF-8 text and up to 128 local file references per entry. File contents stay in place. HTML and formatting are discarded. Optional small PNGs are stored as bytes with a size label, without full-resolution rendering.
- 512 KiB per stored item. 200 recent entries by default, selectable from 50, 200 or 1,000, plus up to 25 pins. The combined payload budget is 64 MiB. SQLite overhead and previously allocated free pages can make the file larger.
- Private local directory at `~/Library/Application Support/PasteAnything/`. The database is **not encrypted**. The app filters known sensitive pasteboard markers and some password-manager bundle IDs. Other apps can put unmarked secrets on the clipboard. Pause before copying confidential data. Frontmost-app exclusions are best effort.
- Capture checks for changes approximately every 450 ms. Very rapid copies can coalesce. Changing the history limit or disabling PNG capture does not remove pinned entries.
- The Rust library stores payloads separately from list metadata, hashes each entry, bounds the SQLite page cache and returns five visible summaries with four additional results for page detection. Storage runs on a serial queue. Swift owns AppKit, the system pasteboard and shortcut handling.

## Build and measure

Use Apple Silicon, Xcode Command Line Tools and stable Rust. From the checkout run

```sh
cargo test --locked --release
bash scripts/build.sh
build/PasteAnything.app/Contents/MacOS/PasteAnything --self-test
```

The test uses a unique pasteboard and temporary database. It exercises 1,000 text records, search, sensitive markers, multi-file references, a synthetic PNG payload and repeated panel rendering. **20,000,000 bytes** is the engineering target for lifetime peak physical footprint. The About menu displays the live process count and high-water mark. CI reports measured values in `footprint.txt`. A failure blocks a release. If functional checks pass but a memory scenario exceeds the limit, CI retains a labeled development preview for diagnosis. In CI a separate copy source also supplies 32 MiB text and PNG-typed byte buffers to test rejection without decoding.

AppKit and pasteboard providers can allocate memory before the app sees a payload's size. A passing synthetic run cannot guarantee the ceiling for arbitrary data, macOS versions, input methods or screen scales. Validate on the target Mac with real traffic and check the peak again after opening settings and pasting.

# Bubilator88

[日本語](README.md) | English

<p align="center">
  <img src="docs/AppIcon.png" alt="Bubilator88" width="128" height="128">
</p>


NEC PC-8801 emulator for macOS</br>

https://bubio.github.io/Bubilator88/

[![Latest Release](https://img.shields.io/github/v/release/bubio/Bubilator88)](https://github.com/bubio/Bubilator88/releases/latest)
[![License](https://img.shields.io/github/license/bubio/Bubilator88)](https://github.com/bubio/Bubilator88/blob/main/LICENSE)
[![Downloads](https://img.shields.io/github/downloads/bubio/Bubilator88/total.svg)](https://github.com/bubio/Bubilator88/releases/latest)
[![CodeQL](https://github.com/bubio/Bubilator88/actions/workflows/codeql.yml/badge.svg)](https://github.com/bubio/Bubilator88/actions/workflows/codeql.yml)

## About

Bubilator88 is a native macOS emulator of the NEC PC-8801 personal computer.

**Nearly all of the code in this project was written by AI (Claude, Codex).**

<p align="center">
  <img src="docs/Screenshot.png" alt="Bubilator88 Screenhot">
</p>


Development began in February 2026, out of curiosity: could AI build an emulator from scratch? Back then, it was still quite a struggle.

AI building an emulator is no longer unusual. The aim now is to keep making the emulation more accurate, by checking it against hardware documentation and testing it over and over, and to make it a pleasure to play on a Mac.

There is also a Windows version. The [feature list](FEATURES.md) (in Japanese) shows how the two differ.

https://github.com/bubio/Bubilator88/releases/tag/win-v1.5.0

## Core Features

- Native on Apple Silicon
- T-state-accurate emulation
- N88-BASIC V2 / V1H / V1S and N-BASIC
- Sound Board II (YM2608) and PCG-8800
- Disks (D88 / D77 / 2D / 2HD), tapes (T88 / CMT) and CD-ROMs (cue / ccd)
- Disks and tapes open straight from archives (ZIP / LZH / CAB / RAR / 7z)
- Multi-disk titles open together from a playlist (M3U)
- 30 save-state slots, audio and video recording
- Fast screen rendering with Metal
- Low-latency sound output with AVAudioEngine

## Special Features

### Screen Filters

Several screen filters, implemented as Metal shaders.

- **Linear / Bicubic** — Smoothing with bilinear or bicubic interpolation
- **CRT** — CRT monitor scanlines and phosphor afterglow
- **xBRZ** — An edge-detecting scaler made for pixel art
- **Enhanced** — xBRZ combined with a filter of our own

### AI Upscale

Runs super-resolution models on CoreML to upscale the PC-8801 screen in real time. In practice it needs at least an M4 Pro.

### Immersive Audio

Spatial audio that follows head tracking on AirPods and similar headphones. The FM, SSG, Rhythm and ADPCM channels can each be placed anywhere in 3D space, and the sound changes as your head moves.

### Pseudo Stereo

Adds a slight delay difference between left and right to the mono sound output, giving it a stereo spread.

### Real-time Translation Overlay

Uses Apple Vision OCR and the Translation framework to recognise and translate Japanese text on the screen in real time, overlaid on the display.

### Haptic Feedback

Uses the vibration of game controllers, giving haptic feedback in step with SSG sound effects.

### Control Zones

Clicking a zone on the screen types the keys registered for it, so keyboard-only games can be played with a mouse or a game controller.

### Automation

Fast-forwards by itself while a disk loads. It can also read on-screen requests such as "Please set V2 mode" or "Insert disk B in drive 2", then switch the mode or clock, or swap the disk, for you.

Tapes can start just by being opened, too. With Tape › Auto Boot on, Bubilator88 resets into V1S mode at 4 MHz, then types `LOAD "CAS:"` and `RUN` for you.

### Rewind

Hold ⌘Z and the game runs backwards, up to the last 30 seconds. Release the key to resume from there.

### Instant Replay

Keeps the last 30 or 60 seconds of play, so you can press ⌥⌘S after a good moment and save it as an H.264 video. Turn it on in Settings › Save › Instant Replay.

### Cheats

Supports 88PAR cheat codes (.pat), with a bundled code list covering 69 games.

### Quick Look

See what is in a file from Finder, without opening the app.

- **Disks (.d88)** — the icon shows the disk's boot screen (needs `N88.ROM`)
- **Save states (.b88s)** — the icon shows the screen as it was saved, and the space bar shows the details
- **VGM / VGZ** — press the space bar to open and play YM2203 / YM2608 music

### Text Copy & Paste

Copy the emulator's screen text to the macOS clipboard, or feed clipboard text in as simulated key presses. BASIC listings with half-width kana and sample code can be transcribed or pasted without typing them by hand.

### Control from AI Tools (MCP)

AI tools that support the [Model Context Protocol](https://modelcontextprotocol.io) can operate and inspect the running emulator. See Settings › Integrations › AI Tool Control (MCP) for how to register it.

## System Requirements

- macOS 26.0 (Tahoe) or later
- Apple Silicon Mac

## Install

### Homebrew

```bash
brew install --cask bubio/bubilator88/bubilator88
```

### Manual Download

Download the latest version from the [Releases](https://github.com/bubio/Bubilator88/releases) page.

> **Note**: The app is not notarized by Apple, so Gatekeeper may block it the first time you open it. Either of the following gets around this:
>
> **Option 1: Remove the quarantine flag in Terminal**
> ```bash
> xattr -cr /Applications/Bubilator88.app
> ```
>
> **Option 2: Allow it in System Settings**
> 1. Try to open the app and let it be blocked
> 2. Open System Settings → Privacy & Security
> 3. Click "Open Anyway" next to the message saying "Bubilator88" was blocked

### Build from Source

See [the build guide](docs/BUILDING.en.md).

## ROM Files

Booting a PC-8801 needs ROM files from real hardware (they are not included in this project). The rhythm WAV files are optional: without them, bundled substitute sounds play. The kanji ROMs are optional too: without them, bundled substitutes made from the [Shinonome fonts](http://openlab.ring.gr.jp/efont/shinonome/) draw the kanji.

Place them in *~/Library/Application Support/Bubilator88/*.

```
~/Library/Application Support/Bubilator88/
├── N88.ROM          N88-BASIC ROM (required)
├── N80.ROM          N-BASIC ROM
├── FONT.ROM         Font ROM *optional; built-in font otherwise
├── KANJI1.ROM       Kanji ROM (level 1) *optional; bundled substitute otherwise
├── KANJI2.ROM       Kanji ROM (level 2)
├── JISYO.ROM        Dictionary ROM (kana-kanji conversion)
├── DISK.ROM         Sub CPU firmware (8KB)
├── N88_0.ROM        N88 extension ROM bank 0
├── N88_1.ROM        N88 extension ROM bank 1
├── N88_2.ROM        N88 extension ROM bank 2
├── N88_3.ROM        N88 extension ROM bank 3
├── 2608_BD.WAV      YM2608 rhythm (bass drum) *optional; bundled substitute otherwise
├── 2608_SD.WAV      YM2608 rhythm (snare)
├── 2608_TOP.WAV     YM2608 rhythm (cymbal)
├── 2608_HH.WAV      YM2608 rhythm (hi-hat)
├── 2608_TOM.WAV     YM2608 rhythm (tom)
└── 2608_RIM.WAV     YM2608 rhythm (rim shot)
```

### Without Real ROMs: pbios (Substitute BIOS)

Place `n88.rom` and `disk.rom` from cisc's boot-only substitute BIOS
[pbios](http://retropc.net/cisc/m88/download.html) as `N88.ROM` and `DISK.ROM`,
and some software that does not use BASIC boots.

## Credits

- **FM synthesis**: [fmgen](http://retropc.net/cisc/sound/) by cisc — ported to Swift
  (for its terms see `Sources/FMSynthesis/fmgen-readme.txt` in
  [Bubilator88Core](https://github.com/bubio/Bubilator88Core); the changes are in `fmgen-changes.md` in the same directory)
- **Reference emulator**: [QUASI88](https://www.eonet.ne.jp/~showtime/quasi88/) by S.Fukunaga — consulted as the behavioural reference
- **Reference emulator**: [common source code project](https://takeda-toshiya.my.coocan.jp/common/index.html) by Takeda Toshiya — consulted as BubiC-8801MA
- **Reference emulator**: [X88000](https://quagma.sakura.ne.jp/manuke/x88000.html) by Manuke — reference for undocumented Z80 instructions and implementation details
- **Reference emulator**: [YM2608-LLE](https://github.com/nukeykt/YM2608-LLE) by nukeykt — reference for SSG-EG, CSM and the sound mix
- **Technical documentation**: [PC-8801についてのページ](http://www.maroon.dti.ne.jp/youkan/pc88/) by youkan — hardware specification reference
- **Technical documentation**: [PC-8801 VRAM情報](http://mydocuments.g2.xrea.com/html/p8/vraminfo.html) — VRAM access specification reference
- **Scaling algorithm**: [xBRZ](https://sourceforge.net/projects/xbrz/) by Zenju — basis of the Enhanced filter
- **AI model**: [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN) — CoreML model for super-resolution upscaling
- **AI coding**: [Claude Code](https://claude.ai/code) (Anthropic) — generated nearly all of the code

## License

[GNU General Public License v2.0](LICENSE)

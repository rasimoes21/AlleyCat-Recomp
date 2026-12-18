# Alley Cat (1984) — Native macOS 27 Port

Native Apple Silicon (`arm64`) macOS 27 port of **AlleyCat-Recomp** (Bill Williams' 1984 IBM PC classic), built directly against the **macOS 27.3 SDK** without DOSBox or SDL2.

## macOS 27 SDK Architecture & Features

- **C11 Native 8086 Core (`CAlleyCatCore`)**: All 260 hand-written C routines from `src/game/`, the NEC V30/8086 CPU core, and the minimal IBM PC 5150/XT hardware model compiled natively for `arm64-apple-macos27.0` with zero copyrighted game data included.
- **Metal 4 GPU Renderer (`Metal4CGARenderer`)**:
  - Uses `MTL4CommandQueue`, `MTL4Compiler`, `MTL4RenderPipelineDescriptor`, 3-frame `MTL4CommandAllocator` ring, `MTL4ArgumentTable`, `MTLResidencySet` (including `CAMetalLayer.residencySet`), and `MTLSharedEvent` synchronization (with automatic Metal 3 fallback).
  - Supports 3 live shader modes compiled with `-std=metal4.0`: **Nítido 4:3** (subpixel-aware sharp CGA sampling), **CRT 1984** (IBM 5153 curvature, 200 scanlines, phosphor bloom, vignette), and **Pixel Inteiro**.
- **SwiftUI Liquid Glass & AppKit 27 (`AlleyCatApp`)**:
  - Floating HUD using `GlassEffectContainer` and `.glassEffect(_:in:)`, responsive to `@Environment(\.appearsActive)`.
  - `CAMetalLayer` host view driven by `CADisplayLink`, supporting drag-and-drop of `CAT.EXE` and fullscreen **`.disableScreenCornerInteractions`** (macOS 27 SDK) to prevent hot corners from interrupting play.
  - Declares `LSSupportsGameMode = true` and `GCSupportsControllerUserInteraction = true` in `Info.plist`.
- **PC Speaker Audio (`PCSpeakerAudioEngine`)**: `AVAudioEngine` + `AVAudioSourceNode` using the macOS 27 `connectNode(_:to:format:)` API and a `Synchronization.Mutex`-backed 44.1 kHz ring buffer.
- **Telemetry (`GameStateTelemetry`)**: Uses macOS 27 `StateReporting` (`@ReportableMetadata` + `StateReporter`) and `OSLog` to track session transitions (`onboarding`, `playing`, `paused`, `fullscreen`).

## Requirements

- macOS 27 (Apple Silicon `arm64`) with Xcode 27.3 (`macosx27.3` SDK)
- Homebrew Python 3.10+ (for `tools/hand_entries.py`)
- Your own legal copy of the original 1984 DOS **`CAT.EXE`** (55,067 bytes, SHA-256 verified)

## Building & Testing

```bash
# Run unit & Metal 4 GPU rendering tests
swift test

# Build build/AlleyCat.app and headless build/cat_test_release
./macos/build_app.sh

# Launch the app
open build/AlleyCat.app
```

You can also pass the path to your `CAT.EXE` on launch, drag it onto the window, or pick it via `⌘O` (persisted via Security-Scoped Bookmarks).

## Controls

| Action | macOS Keyboard | Gamepad |
|---|---|---|
| Move / climb / jump | Arrow keys | D-Pad / Left Stick |
| Special action (lap milk, drop gift, enter holes) | `Option` (`Alt`) | `A` |
| Pause ("paws") | `Esc` or `⌘P` | `Menu` / `Start` |
| Mute / Unmute sound | `Ctrl+S` or `⌘M` | — |
| Restart game | `Ctrl+R` or `⌘R` | — |
| Video mode (Crisp 4:3 / CRT 1984 / Integer) | `⌘1` / `⌘2` / `⌘3` | — |
| Screenshot (PNG) | `⌘⇧S` | — |
| Toggle floating HUD | `⌘H` | — |

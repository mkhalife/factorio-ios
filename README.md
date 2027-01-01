# factorio-ios

A first-principles native **iOS & iPadOS** wrapper that runs the unmodified **macOS ARM64 Factorio 2.1** binary natively on Apple Silicon iPhones and iPads — **zero `__text` patches**, native Metal rendering, native SDL 3.4.18 UIKit/CoreAudio backend, custom touch controls, iCloud Drive cross-save, and optional Tailscale OTA installation.

> **No game files are included in this repository.** You must supply your own legal copy of macOS `Factorio.app` (tested against **Factorio 2.1.28 ARM64**). All build outputs, game data, IPAs, provisioning profiles, logs, and personal identifiers are gitignored.

---

## Architecture Highlights

- **Zero `__text` patches (`tools/macho.py`, `runtime/EntryPoint.m`):**
  - Extracts the ARM64 slice, retargets the Mach-O platform to iOS, and injects **one single 16-byte `LC_MAIN` trampoline** (0 edits across Factorio's `46 MB` of `__text`).
  - Sets `SDL3_DYNAMIC_API` inside an early `__attribute__((constructor))` before Factorio's C++ static initializers run, redirecting all 1,270 SDL3 entry points directly into a native iOS `libSDL3.dylib` (SDL `3.4.18`).
- **Native Metal & Thermal Management (`runtime/MetalThermalCompat.m`):**
  - Factorio 2.1's own `GraphicsInterfaceMetal` and `.metal` shaders run directly on the iPhone/iPad GPU (including hardware BC texture compression and GPU-accelerated texture/mipmap compression).
  - Swizzles `MTLCommandBuffer` presentation for steady **60 FPS** pacing on 120 Hz ProMotion displays (`CADisplayLink` frame-rate range + tuned presentation lead).
  - **Background Metal Commit Guard:** pauses background command-buffer submission and drains in-flight buffers on `DidEnterBackground` so switching apps or locking the screen won't trigger an iOS GPU kill.
  - **Auto Thermal Guard:** monitors `NSProcessInfo.thermalState` and scales the `CAMetalLayer` render resolution with hysteresis to sustain long play sessions comfortably.
- **Fast Startup & Low-Overhead Shims:**
  - `runtime/BitmapCompat.m`: `NSColorSpace` / `NSBitmapImageRep` backed by **Accelerate `vImage`** for direct SIMD straight-alpha sRGB PNG decoding.
  - Auto-scales `max-sprite-loading-threads` to hardware core count (clamped `[2..8]`).
  - `runtime/PlatformStubs.m`: clean absence responses for macOS-only OpenCL and Steam APIs.
- **Universal iPhone & iPad Support:**
  - Full-screen edge-to-edge layout on iPad (`UIUserInterfaceIdiomPad` disables corner inset by default).
  - Foldable/dual-orientation support with `UIHingeInteraction` crease awareness when partially folded.
  - Signed with `com.apple.developer.kernel.increased-memory-limit` and `com.apple.developer.kernel.extended-virtual-addressing` entitlements (`FactorioIOS.entitlements`).

---

## Controls

Switch seamlessly between **4 live touch control schemes** from the top pill or Quick Settings drawer:

1. **Direct** — tap to click/build, drag to hold LMB (paint belts/drag boxes), long-press (`0.32s`) or `Mine-Lock` toggle to mine (RMB), pinch to zoom.
2. **Precise** — quick tap to click, **drag to hover-aim** the cursor/ghost with a smooth `26 pt` upward offset (no accidental placement), double-tap-and-drag to paint belts/boxes, plus a 1-tap **`Paint`** toggle in landscape and portrait.
3. **Twin-Stick** — dedicated movement stick + smooth `dt`-curved relative aim stick with configurable Aim Speed (`Slow` / `Med` / `Fast`).
4. **Trackpad** — velocity-accelerated laptop-style cursor glide across the screen.

- **Landscape:** full-screen game with translucent auto-fading floating controls.
- **Portrait:** unobstructed game above a compact solid **Gamepad Deck** with WASD stick, `Use` / `Mine` / `Rot` / `Pick` diamond, and utility bar.
- **Native iOS Keyboard:** shortcut accessory bar for Factorio keys (`Esc`, `E`, `M`, `T`, `Alt`, `Shift`, `Ctrl`, etc.).
- **Hardware Auto-Hide:** connecting an external Bluetooth keyboard, mouse/trackpad, or extended controller hides touch controls automatically.

---

## Cross-Save & Optional Tailscale OTA

- **iCloud Drive Cross-Save (`runtime/SaveSyncManager.m`, `tools/setup_mac_sync.py`):**
  - Local-first bidirectional sync between Factorio's fast container directory and a user-picked `iCloud Drive/Factorio/saves` folder (using a security-scoped bookmark + `NSFileCoordinator`), with automatic flush on backgrounding and clean Quit.
  - On macOS, run `python tools/setup_mac_sync.py` to symlink `~/Library/Application Support/factorio/saves` to `iCloud Drive/Factorio/saves`.
- **Self-Hosted Tailscale OTA (`tools/publish_ota.py`, `tools/ota_server.py`):**
  - Serves `itms-services://` manifests and Range-request-capable IPAs over HTTPS on your private Tailscale host.
  - Includes a self-hosted Apple Profile Service `.mobileconfig` endpoint (`/udid.mobileconfig` → `/udid-callback`) to capture new device UDIDs (e.g., an iPad) without third-party services.

---

## Prerequisites

- macOS with **Xcode** (tested with iOS 26/27 SDK) and an Apple Developer team (paid account recommended for `increased-memory-limit` & `extended-virtual-addressing`)
- Legal copy of macOS **`/Applications/Factorio.app`** (2.1.28 ARM64)
- **Python 3.12+**, **`cmake`**, **`ninja`**, and **`xcodegen`**

---

## Setup & Build

1. **Create a local config (gitignored):**
   ```bash
   cp .local-config.example.json .local-config.json
   ```
   Fill in your `device_udid`, `team_id`, `bundle_id`, and (optionally) `ota_base_url`. Every script also accepts environment variables (`FACTORIO_DEVICE_UDID`, `FACTORIO_TEAM_ID`, `FACTORIO_BUNDLE_ID`, `FACTORIO_OTA_BASE_URL`).

2. **Install Python dependencies:**
   ```bash
   python3 -m venv .venv
   .venv/bin/pip install pyyaml
   ```

3. **Build SDL3 for iOS:**
   ```bash
   .venv/bin/python tools/build_sdl3.py --sdk iphoneos
   ```

4. **Assemble `FactorioIOS.app`:**
   ```bash
   .venv/bin/python tools/build_app.py --source /Applications/Factorio.app --sdk iphoneos
   ```

5. **Generate Xcode project, sign, and deploy:**
   ```bash
   .venv/bin/python tools/deploy.py
   ```
   (Or run `xcodegen generate --spec project.yml`, open the generated `FactorioIOS.xcodeproj`, select your Team & Bundle Identifier, and build/install from Xcode.)

6. **(Optional) Publish over Tailscale OTA:**
   ```bash
   .venv/bin/python tools/publish_ota.py --version 1 --notes "Initial build"
   .venv/bin/python tools/ota_server.py
   ```

---

## Repository Layout

| Path | Purpose |
| --- | --- |
| `runtime/` | ObjC/C runtime shims (`EntryPoint.m`, `MetalThermalCompat.m`, `BitmapCompat.m`, `PlatformStubs.m`, `SaveSyncManager.m`, `SDLBridge.c`) |
| `runtime/controls/` | Touch overlay, 4 input schemes, portrait Gamepad Deck, native keyboard bar, Quick Settings & telemetry HUD |
| `tools/macho.py` | ARM64 Mach-O retargeting, `LC_MAIN` trampoline injection, ObjC class deduplication |
| `tools/audit_sdk.py` | Audits Factorio's imported symbols against the iOS SDK `.tbd` files |
| `tools/build_sdl3.py` | Builds iOS `libSDL3.dylib` with `SDL_DYNAPI_entry` export and Duo/rotation fixes |
| `tools/build_app.py` | Compiles `FactorioCompat.dylib`, reexport facades, centered 1024 px app icon, and assembles `FactorioIOS.app` |
| `tools/render_app_icon.swift` | Centers Factorio's native 1024×1024 gear icon cleanly inside the iOS icon canvas |
| `tools/deploy.py` | Runs `xcodegen`, `xcodebuild`, verification, and `devicectl` install |
| `tools/setup_mac_sync.py` | Links macOS Factorio saves to `iCloud Drive/Factorio/saves` |
| `tools/publish_ota.py` / `tools/ota_server.py` | Packages IPAs and serves Tailscale OTA + self-hosted UDID capture |

---

## Acknowledgments

Inspired by studying [d4m14ndx/factorio-native-arm-ipad](https://github.com/d4m14ndx/factorio-native-arm-ipad). This repository is an independent first-principles implementation built around Factorio 2.1's native `SDL3_DYNAMIC_API` loader with zero `__text` modifications.

Factorio is © Wube Software. This project is unaffiliated with Wube Software.

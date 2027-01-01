# factorio-ios

A first-principles native **iOS & iPadOS** wrapper that runs the unmodified **macOS ARM64 Factorio 2.1** binary natively on Apple Silicon iPhones and iPads — **zero `__text` patches**, native Metal rendering, native SDL 3.4.18 UIKit/CoreAudio backend, custom touch controls, iCloud Drive cross-save, and optional Tailscale OTA installation.

> **No game files are included in this repository.** You must supply your own legal copy of macOS `Factorio.app` (tested against **Factorio 2.1.28 ARM64**). All build outputs, game data, IPAs, provisioning profiles, logs, and personal identifiers are gitignored.
>
> Using a coding agent? Point it at [AGENTS.md](AGENTS.md) for architectural invariants, build/verification loops, and privacy guardrails.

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

## Prerequisites

- **macOS with Xcode** signed into your Apple Account (tested with iOS 26/27 SDK)
- **Apple Developer account:** a **paid** team ($99/yr) is recommended so you can sign with `increased-memory-limit` and `extended-virtual-addressing` in `FactorioIOS.entitlements` (needed for very large bases / Space Age). Free personal teams may need those two keys removed from `FactorioIOS.entitlements`.
- **Legal copy of macOS Factorio 2.1.28 ARM64** installed at `/Applications/Factorio.app`
- **Build tools:** `cmake`, `ninja`, and `xcodegen` via Homebrew (`brew install cmake ninja xcodegen`), plus **Python 3.12+**
- **On your iPhone / iPad:** enable **Developer Mode** (`Settings → Privacy & Security → Developer Mode`, requires a reboot)

> **Targeting older iOS / iPadOS (e.g., 18.x)?** The default deployment target is `26.0`. Lower `"26.0"` in `project.yml`, `tools/build_app.py`, and `tools/build_sdl3.py` before building.

---

## Step-by-Step Setup (First Install)

### 1. Gather your signing & device info

- **Apple Team ID:** Xcode → **Settings → Accounts** → select your Apple ID → click your team (10-character ID like `ABC123DEF4`), or find it on [developer.apple.com/account](https://developer.apple.com/account).
- **Device UDID:** Plug your iPhone/iPad into your Mac and tap **Trust**, then run:
  ```bash
  xcrun devicectl list devices
  ```
  (Or select the device in **Finder**, click the gray info line beneath its name until **UDID** appears, right-click → **Copy UDID**.)
- **Unique Bundle ID:** Pick a reverse-DNS ID unique to you (e.g., `com.yourname.factorio`).

### 2. Configure local settings (gitignored)

```bash
cp .local-config.example.json .local-config.json
```

Edit `.local-config.json`:

```json
{
  "device_udid": "YOUR_DEVICE_UDID",
  "team_id": "YOUR_APPLE_TEAM_ID",
  "bundle_id": "com.yourname.factorio",
  "ota_base_url": "https://your-host.ts.net/factorio"
}
```

All scripts check `FACTORIO_DEVICE_UDID`, `FACTORIO_TEAM_ID`, `FACTORIO_BUNDLE_ID`, and `FACTORIO_OTA_BASE_URL` environment variables first, then `.local-config.json`.

### 3. Install Python dependencies

```bash
python3 -m venv .venv
.venv/bin/pip install pyyaml
```

### 4. Build SDL3 for iOS

Downloads SDL `3.4.18` (verified SHA-256) and compiles `libSDL3.dylib` with the dynapi export shim and iOS rotation fixes:

```bash
.venv/bin/python tools/build_sdl3.py --sdk iphoneos
```

### 5. Assemble `FactorioIOS.app`

Pass `--source` if your `Factorio.app` lives somewhere other than `/Applications/Factorio.app`:

```bash
.venv/bin/python tools/build_app.py --source /Applications/Factorio.app --sdk iphoneos
```

### 6. Sign & install on your iPhone / iPad

```bash
.venv/bin/python tools/deploy.py
```

This runs `xcodegen`, builds and signs `FactorioIOS.app` with `FactorioIOS.entitlements`, verifies the signature, installs it onto your connected device, and launches it. (Pass `--no-launch` to skip launching or `--build-only` to only build and verify.)

Alternatively, generate the Xcode project and run from Xcode's UI (especially handy the first time to register your explicit App ID and download the provisioning profile):

```bash
xcodegen generate --spec project.yml
open FactorioIOS.xcodeproj
```

Select the **FactorioIOS** target → **Signing & Capabilities** → choose your **Team** and **Bundle Identifier** → press **Run**.

On first launch, if iOS says the developer is untrusted, open **Settings → General → VPN & Device Management**, tap your developer profile, and tap **Trust**.

---

## Setting Up iCloud Drive Cross-Save

Saves sync bidirectionally between your Mac and iPhone/iPad via a standard folder in iCloud Drive — Factorio writes locally at full speed and syncs on save debounce, backgrounding, and clean Quit.

1. **On macOS:** run once to symlink `~/Library/Application Support/factorio/saves` → `iCloud Drive/Factorio/saves` (existing Mac saves are copied over and backed up safely):
   ```bash
   .venv/bin/python tools/setup_mac_sync.py
   ```
2. **On iPhone / iPad:** open Factorio → tap the **top pill** (settings gauge icon) → tap **iCloud Folder** → choose **`iCloud Drive/Factorio/saves`** once.

---

## Optional: Self-Hosted Tailscale OTA + Adding an iPad / Second Device

Install updates wirelessly over your private Tailscale network instead of plugging in a cable:

1. **Expose the local OTA server over HTTPS via Tailscale Serve:**
   ```bash
   tailscale serve --bg --set-path /factorio http://127.0.0.1:8766
   ```
   Set `"ota_base_url"` in `.local-config.json` to your Tailscale HTTPS URL (e.g., `https://your-mac.your-tailnet.ts.net/factorio`).

2. **Package an OTA build and start the server:**
   ```bash
   .venv/bin/python tools/publish_ota.py --app build/Xcode/Build/Products/Release-iphoneos/FactorioIOS.app --version 1 --notes "Initial build"
   .venv/bin/python tools/ota_server.py
   ```
   Open your `ota_base_url` in Safari on your iPhone/iPad with Tailscale connected and tap **Install**.

3. **Adding an iPad or second device without a cable:**
   - Open your OTA page in Safari on the new device → tap **Get This Device's UDID** → allow and install the temporary profile in **Settings** (nothing stays installed; it redirects straight back to Safari with the UDID and saves it to `build/ota/serve/.devices.json` on your Mac).
   - Register that UDID at [developer.apple.com/account/resources/devices/add](https://developer.apple.com/account/resources/devices/add).
   - Delete the old cached `.mobileprovision` for your bundle ID in `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` and re-run `tools/deploy.py --build-only` so Xcode pulls a refreshed profile covering both devices, then publish a new OTA version.

---

## Troubleshooting

- **`Keychain ... -25308 "User interaction is not allowed"` during `xcodebuild -allowProvisioningUpdates`:** Happens when running from a non-GUI/SSH shell. Run the `xcodebuild` command once in a local Terminal session (or open `FactorioIOS.xcodeproj` in Xcode and build) so Keychain can allow Xcode to fetch and cache your provisioning profile.
- **"Unable to Install / integrity could not be verified" on OTA:** The target device's UDID isn't in the embedded provisioning profile yet. Add the UDID on Apple Developer, refresh the `.mobileprovision`, re-sign, and republish.
- **Inspecting Factorio logs from a device:**
  ```bash
  xcrun devicectl device copy from \
    --device YOUR_DEVICE_UDID \
    --domain-type appDataContainer \
    --domain-identifier com.yourname.factorio \
    --source Documents/Factorio/user/factorio-current.log \
    --destination /tmp/factorio-current.log
  ```

---

## Repository Layout

| Path | Purpose |
| --- | --- |
| `AGENTS.md` | Agent invariants, build/sign/verify loop, and repo hygiene rules |
| `runtime/` | ObjC/C runtime shims (`EntryPoint.m`, `MetalThermalCompat.m`, `BitmapCompat.m`, `PlatformStubs.m`, `SaveSyncManager.m`, `SDLBridge.c`) |
| `runtime/controls/` | Touch overlay, 4 input schemes, portrait Gamepad Deck, native keyboard bar, Quick Settings & telemetry HUD |
| `tools/macho.py` | ARM64 Mach-O retargeting, `LC_MAIN` trampoline injection, ObjC class deduplication |
| `tools/audit_sdk.py` | Audits Factorio's imported symbols against the iOS SDK `.tbd` files |
| `tools/build_sdl3.py` | Builds iOS `libSDL3.dylib` with `SDL_DYNAPI_entry` export and rotation fixes |
| `tools/build_app.py` | Compiles `FactorioCompat.dylib`, reexport facades, centered 1024 px app icon, and assembles `FactorioIOS.app` |
| `tools/render_app_icon.swift` | Centers Factorio's native 1024×1024 gear icon cleanly inside the iOS icon canvas |
| `tools/deploy.py` | Runs `xcodegen`, `xcodebuild`, verification, and `devicectl` install |
| `tools/local_config.py` | Loads personal signing/device/OTA config from env vars or `.local-config.json` |
| `tools/setup_mac_sync.py` | Links macOS Factorio saves to `iCloud Drive/Factorio/saves` |
| `tools/publish_ota.py` / `tools/ota_server.py` | Packages IPAs and serves Tailscale OTA + self-hosted UDID capture |

---

## Acknowledgments

Inspired by studying [d4m14ndx/factorio-native-arm-ipad](https://github.com/d4m14ndx/factorio-native-arm-ipad). This repository is an independent first-principles implementation built around Factorio 2.1's native `SDL3_DYNAMIC_API` loader with zero `__text` modifications.

Factorio is © Wube Software. This project is unaffiliated with Wube Software.

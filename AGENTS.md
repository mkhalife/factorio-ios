# AGENTS.md

Operational invariants, build/verification loops, and privacy guardrails for coding agents working in this repo. See [README.md](README.md) for architecture and human setup.

## Architectural Invariants

These are unwritten constraints learned on physical iOS hardware; breaking any of them causes silent crashes, ABI mismatches, or regressions.

- **Zero `__text` patches:** `tools/macho.py` extracts the ARM64 slice and injects one 16-byte `LC_MAIN` trampoline to `_FactorioIOSMain`. Set `SDL3_DYNAMIC_API` inside `__attribute__((constructor)) FIOSPreInitDynamicSDL` (`runtime/EntryPoint.m`) so Factorio's `SDL_DYNAPI` loader resolves our iOS `libSDL3.dylib` *before* Factorio's `__mod_init_func` C++ static initializers run.
- **SDL 3.4.18 dynapi ABI:** `tools/build_sdl3.py` compiles SDL with `SDL_DYNAMIC_API 0` internally while exporting a non-weak `SDL_DYNAPI_entry(2, table, 10160)`. Keep `#undef SDL_DYNAPI_PROC_NO_VARARGS` in the generated export file; the `_Static_assert` checks the exact 1,270-entry / 10,160-byte table against Factorio 2.1.28. Re-run `tools/build_sdl3.py` whenever editing `tools/build_sdl3.py` or `runtime/SDLBridge.c`.
- **Scoped ObjC deduplication (`tools/build_app.py`):** Keep `dedupe_objc_classes` scoped to `prefixes=("SDL",)` on `libSDL3.dylib`, and rename only `NSColor -> FPColor` on `FactorioCompat.dylib`. Broader renaming breaks `NSObject`, `NSColorSpace`, or `NSBitmapImageRep`.
- **ProMotion 60 FPS pacing (`runtime/MetalThermalCompat.m`):** Keep the `4 ms` lead (`1.0 / cap - 0.004`) on `presentDrawable:afterMinimumDuration:`. Tighter leads miss the 2nd vblank on 120 Hz ProMotion panels and snap down to 40 FPS.
- **Background Metal commit guard (`runtime/MetalThermalCompat.m`):** Factorio's macOS render loop keeps running when iOS backgrounds the app, which causes an immediate GPU `SIGKILL`. Keep `MTLCommandBuffer.commit` swizzled to block worker threads on `g_bg_cond`, drop main-thread background commits, drain `g_inflight_cbs` on `DidEnterBackground`, and broadcast on `WillEnterForeground`/`DidBecomeActive`.
- **`config.ini` quirks (`runtime/EntryPoint.m`):**
  - `max-sprite-loading-threads=0` disables parallel sprite loading in Factorio (keep it `>= 2`, currently clamped `[2..8]` to `processorCount`).
  - `cache-sprite-atlas=true` misses on reload on iOS and wastes ~918 MB (`atlas-cache.dat`).
  - Existing installs keep their previous `config.ini`; change defaults for existing users behind a one-time `NSUserDefaults` migration flag in `EnsureMobileConfig`.
- **Controls & hardware input (`runtime/FactorioRuntime.h`, `runtime/controls/`):**
  - Append new `FIOSControlScheme` enum cases at the end (`0=Direct, 1=TwinStick, 2=Trackpad, 3=DirectAim`) so persisted `NSUserDefaults` values keep their meaning.
  - Detect external hardware strictly via explicit `DidConnect` notifications, `GCMouse.mice`, and extended `GCController` instances. Treat `GCKeyboard.coalescedKeyboard` as unreliable on iOS 27 (it can report non-nil with no keyboard attached).
  - Read live `event.allTouches` in `CanvasGestures.m` instead of caching touch sets across rotations.
  - Only snap the portrait `GamepadDeck` to `UIHingeInteraction`'s division region when `hingeStatus == UIHingeStatusPartiallyOpen` and `region.isActive` is true.
- **Save sync (`runtime/SaveSyncManager.m`):** Keep local-first container writes synced via security-scoped bookmark + `NSFileCoordinator`, and preserve `FIOSSaveSyncFlushSync()` on `atexit` and after `SDL_RunApp` returns.

## Build, Sign & Verify Loop

Always use the repo `.venv/bin/python`. Source paths use `/Applications/Factorio.app` unless the user specifies another location.

1. **SDL3 (only when editing `tools/build_sdl3.py` or `runtime/SDLBridge.c`):**
   ```bash
   .venv/bin/python tools/build_sdl3.py --sdk iphoneos
   ```
2. **App assembly (fast loop for `runtime/` edits):**
   ```bash
   .venv/bin/python tools/build_app.py --source /Applications/Factorio.app --sdk iphoneos --skip-data
   ```
   Omit `--skip-data` (or APFS-clone `cp -cR /Applications/Factorio.app/Contents/data <app>/data`) before signing/installing.
3. **Sign & deploy:**
   ```bash
   .venv/bin/python tools/deploy.py --no-launch
   ```
   - Supports `--build-only` and `--no-launch` (never auto-launch if the user asks to leave the app closed).
   - If `xcodebuild -allowProvisioningUpdates` fails with Keychain `-25308 ("User interaction is not allowed")` in a non-GUI shell, ask the user to run the `xcodebuild` command or open `FactorioIOS.xcodeproj` once interactively to generate the explicit `.mobileprovision` in `~/Library/Developer/Xcode/UserData/Provisioning Profiles/`, then re-sign embedded `Frameworks/*.dylib` and the `.app` directly with `codesign` using that profile.
4. **Optional Tailscale OTA publish:**
   ```bash
   .venv/bin/python tools/publish_ota.py --version <N> --notes "<summary>"
   ```
   Verify `manifest-v<N>.plist` returns `200` and `FactorioIOS-v<N>.ipa` responds `206 Partial Content` to a `Range: bytes=0-15` request.

### Completion Criteria

- **Every build:** `codesign --verify --deep --strict <app>` exits `0`; `codesign -d --entitlements - <app>` lists expected entitlements (`increased-memory-limit` and `extended-virtual-addressing` when signed with an explicit profile).
- **Mach-O / SDL3 / entry changes:** Run `--probe-core` and `--probe-benchmark` on device and confirm the 120-tick checksum matches macOS Factorio 2.1.28 bit-for-bit.
- **On-device diagnostics:** Pull `Documents/Factorio/user/factorio-current.log` via `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier <bundle_id> --source Documents/Factorio/user/factorio-current.log --destination <tmp>`.

## Repo Hygiene & Privacy Guardrails

- Store personal values (`device_udid`, `team_id`, `bundle_id`, `ota_base_url`) exclusively in gitignored `.local-config.json` or `FACTORIO_*` env vars read through `tools/local_config.py`.
- Keep Factorio binaries, `data/`, IPAs, `.mobileprovision`, signing keys, `FactorioIOS.xcodeproj/`, `build/`, and `reports/` untracked (see `.gitignore`).
- Before every commit, check `git status` and run a grep across tracked files for device UDIDs, serial numbers, Apple Team IDs, Tailscale hostnames, emails, and local home-directory paths; commit only when the scan returns zero matches.

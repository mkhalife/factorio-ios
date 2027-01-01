#!/usr/bin/env python3
"""Assemble FactorioIOS.app from a local macOS Factorio.app with ZERO __text patches."""
from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import shutil
import subprocess
from pathlib import Path

from audit_sdk import mobile_path, run_audit, sdk_path
from local_config import get_setting
from macho import MachO, PLATFORM_IOS, PLATFORM_IOS_SIMULATOR, dedupe_objc_classes, inject_main_trampoline

ROOT = Path(__file__).resolve().parents[1]


def build_app_icon(source_app: Path, app_bundle: Path, sdk: str) -> dict:
    high_res_png = source_app / "Contents/data/core/graphics/factorio.icon/Assets/factorio.png"
    icns = source_app / "Contents/Resources/factorio.icns"
    icon_src = high_res_png if high_res_png.exists() else icns
    if not icon_src.exists():
        return {}
    work = ROOT / "build" / f"app-icon-{sdk}"
    catalog = work / "Assets.xcassets"
    iconset = catalog / "AppIcon.appiconset"
    iconset.mkdir(parents=True, exist_ok=True)
    converter = work / "render-app-icon"
    subprocess.run(
        [
            "xcrun", "--sdk", "macosx", "swiftc",
            "-sdk", str(sdk_path("macosx")),
            "-module-cache-path", str(ROOT / "build/ModuleCache"),
            str(ROOT / "tools/render_app_icon.swift"),
            "-o", str(converter),
        ],
        check=True,
    )
    subprocess.run([str(converter), str(icon_src), str(iconset / "Factorio.png")], check=True)
    (iconset / "Contents.json").write_text(
        json.dumps(
            {
                "images": [{"filename": "Factorio.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n"
    )
    partial_plist = work / "icon-info.plist"
    subprocess.run(
        [
            "xcrun", "actool", str(catalog),
            "--compile", str(app_bundle),
            "--platform", sdk,
            "--minimum-deployment-target", "26.0",
            "--target-device", "iphone",
            "--target-device", "ipad",
            "--app-icon", "AppIcon",
            "--output-partial-info-plist", str(partial_plist),
        ],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    return plistlib.loads(partial_plist.read_bytes())


def generate_missing_stubs(audit: dict, out_m: Path) -> None:
    missing = {s["name"] for lib in audit["libraries"] for s in lib["missing"]}
    # Symbols supplied by our runtime shims or libSystem on iOS
    for provided in (
        "_nan",
        "_clGetPlatformIDs",
        "_clGetDeviceIDs",
        "_clGetDeviceInfo",
        "_SteamAPI_RestartAppIfNecessary",
        "_SteamAPI_Init",
        "_SteamInternal_SteamAPI_Init",
    ):
        missing.discard(provided)

    classes = sorted({s.split("$_")[1] for s in missing if s.startswith("_OBJC_")})
    classes = [c for c in classes if c not in ("NSColorSpace", "NSBitmapImageRep")]

    lines = [
        "#import <Foundation/Foundation.h>",
        "#include <execinfo.h>",
        "#include <stdio.h>",
        "#include <stdlib.h>",
        "",
        "__attribute__((noreturn)) static void fios_unimplemented(const char *sym) {",
        '    fprintf(stderr, "FIOS_UNIMPLEMENTED: %s\\n", sym);',
        "    void *bt[32]; int n = backtrace(bt, 32); backtrace_symbols_fd(bt, n, 2);",
        "    fflush(stderr); abort();",
        "}",
        "",
    ]
    for cls in classes:
        lines += [
            f"@interface {cls} : NSObject @end",
            f"@implementation {cls}",
            "- (void)doesNotRecognizeSelector:(SEL)s { fios_unimplemented(sel_getName(s)); }",
            "+ (void)doesNotRecognizeSelector:(SEL)s { fios_unimplemented(sel_getName(s)); }",
            "@end",
            "",
        ]
    for i, sym in enumerate(sorted(missing)):
        if sym.startswith("_OBJC_"):
            continue
        if sym == "_NSApp":
            lines.append("id NSApp = nil;")
        elif sym == "_NSAppKitVersionNumber":
            lines.append("double NSAppKitVersionNumber = 0;")
        elif sym.startswith("_k") or (sym.startswith("_NS") and sym != "_NSRectFill"):
            lines.append(f'NSString * const {sym[1:]} = @"{sym[1:]}";')
        else:
            lines += [
                f'void fios_trap_{i}(void) __asm__("{sym}");',
                f'void fios_trap_{i}(void) {{ fios_unimplemented("{sym}"); }}',
            ]
    out_m.write_text("\n".join(lines) + "\n")


def build_compat_and_facades(
    audit: dict,
    app_bundle: Path,
    factorio_macho: MachO,
    sdk: str,
    original_main_offset: int,
) -> dict[str, str]:
    frameworks = app_bundle / "Frameworks"
    frameworks.mkdir(parents=True, exist_ok=True)

    gen_dir = ROOT / "build" / f"generated-{sdk}"
    gen_dir.mkdir(parents=True, exist_ok=True)
    stubs_m = gen_dir / "MissingStubs.m"
    generate_missing_stubs(audit, stubs_m)

    # Copy & dedupe ObjC class names in libSDL3.dylib
    sdl_src = ROOT / "build" / f"sdl3-{sdk}" / "libSDL3.0.dylib"
    if not sdl_src.exists():
        raise FileNotFoundError(f"Built libSDL3.0.dylib missing: {sdl_src}. Run tools/build_sdl3.py first.")
    sdl_dst = frameworks / "libSDL3.dylib"
    shutil.copyfile(sdl_src, sdl_dst)
    subprocess.run(["install_name_tool", "-id", "@executable_path/Frameworks/libSDL3.dylib", str(sdl_dst)], check=True)
    renames = dedupe_objc_classes(sdl_dst, factorio_macho, prefixes=("SDL",))
    if renames:
        print(f"Deduped {len(renames)} colliding ObjC class names in libSDL3.dylib: {renames}")
    subprocess.run(["codesign", "--force", "--sign", "-", str(sdl_dst)], check=True, capture_output=True)

    # Compile FactorioCompat.dylib (all runtime + multi-scheme controls + stubs)
    target_triple = "arm64-apple-ios26.0" + ("-simulator" if sdk == "iphonesimulator" else "")
    sdk_root = str(sdk_path(sdk))
    compat_sources = [
        stubs_m,
        ROOT / "runtime/EntryPoint.m",
        ROOT / "runtime/MetalThermalCompat.m",
        ROOT / "runtime/BitmapCompat.m",
        ROOT / "runtime/PlatformStubs.m",
        ROOT / "runtime/SaveSyncManager.m",
        ROOT / "runtime/controls/VirtualStick.m",
        ROOT / "runtime/controls/CanvasGestures.m",
        ROOT / "runtime/controls/NativeKeyboard.m",
        ROOT / "runtime/controls/GamepadDeck.m",
        ROOT / "runtime/controls/PerfOverlay.m",
        ROOT / "runtime/controls/TouchOverlay.m",
    ]
    compat_dylib = frameworks / "FactorioCompat.dylib"
    cmd = [
        "xcrun", "--sdk", sdk, "clang",
        "-target", target_triple,
        "-isysroot", sdk_root,
        "-dynamiclib",
        "-fobjc-arc",
        "-O2",
        "-Wno-deprecated-declarations",
        "-I" + str(ROOT / "runtime"),
        f"-DORIGINAL_MAIN_OFFSET={original_main_offset}",
        *[str(s) for s in compat_sources],
        "-framework", "Accelerate",
        "-framework", "Foundation",
        "-framework", "UIKit",
        "-framework", "Metal",
        "-framework", "QuartzCore",
        "-framework", "CoreGraphics",
        "-framework", "ImageIO",
        "-framework", "GameController",
        "-framework", "UniformTypeIdentifiers",
        "-Wl,-reexport-lSystem",
        "-Wl,-reexport-lobjc",
        "-Wl,-reexport-lresolv",
        "-install_name", "@executable_path/Frameworks/FactorioCompat.dylib",
        "-o", str(compat_dylib),
    ]
    for lib in audit["libraries"]:
        if ".framework/" in lib["mobile"] and lib["sdk_has_exports"]:
            fw_name = Path(lib["mobile"]).name
            cmd.append(f"-Wl,-reexport_framework,{fw_name}")

    subprocess.run(cmd, check=True)
    # Unconditionally rename our local NSColor stub -> FPColor so UIKitCore's NSColor never warns on iOS 27.3
    cm = MachO(compat_dylib)
    for off, name in cm.objc_class_names():
        if name == "NSColor":
            cm.data[off : off + 7] = b"FPColor"
            compat_dylib.write_bytes(cm.data)
            print("Renamed FactorioCompat ObjC class NSColor -> FPColor")
            break
    subprocess.run(["codesign", "--force", "--sign", "-", str(compat_dylib)], check=True, capture_output=True)

    # Create thin distinct reexporting facade dylibs preserving original dyld ordinals
    facade_c = gen_dir / "Facade.c"
    facade_c.write_text("/* Reexports FactorioCompat.dylib preserving original Mach-O library ordinal. */\n")
    replacements: dict[str, str] = {}
    for i, lib in enumerate(audit["libraries"]):
        if ".framework/" not in lib["original"] and "libsteam_api" not in lib["original"]:
            continue
        name = f"P{i:02d}.dylib"
        out_path = frameworks / name
        install_name = f"@executable_path/Frameworks/{name}"
        subprocess.run(
            [
                "xcrun", "--sdk", sdk, "clang",
                "-target", target_triple,
                "-isysroot", sdk_root,
                "-dynamiclib", str(facade_c),
                "-install_name", install_name,
                "-Wl,-reexport_library," + str(compat_dylib),
                "-o", str(out_path),
            ],
            check=True,
        )
        subprocess.run(["codesign", "--force", "--sign", "-", str(out_path)], check=True, capture_output=True)
        replacements[lib["original"]] = install_name
    return replacements


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=Path("/Applications/Factorio.app"))
    parser.add_argument("--sdk", choices=["iphoneos", "iphonesimulator"], default="iphoneos")
    parser.add_argument("--bundle-id", default=get_setting("bundle_id", "FACTORIO_BUNDLE_ID", "com.example.factorio"))
    parser.add_argument("--out", type=Path, default=None)
    parser.add_argument("--skip-data", action="store_true")
    args = parser.parse_args()

    out_app = args.out or (ROOT / "build" / args.sdk / "FactorioIOS.app")
    if out_app.exists():
        shutil.rmtree(out_app)
    out_app.mkdir(parents=True, exist_ok=True)

    audit_path = ROOT / "reports" / f"audit-{args.sdk}.json"
    audit = run_audit(args.source, args.sdk, audit_path)

    src_bin = args.source / "Contents/MacOS/factorio"
    factorio_macho = MachO(src_bin)
    orig_main_off = factorio_macho.main_entry_offset()

    replacements = {lib: mobile_path(lib) for lib in factorio_macho.libraries}
    replacements.update(build_compat_and_facades(audit, out_app, factorio_macho, args.sdk, orig_main_off))

    sdk_ver = subprocess.check_output(["xcrun", "--sdk", args.sdk, "--show-sdk-version"], text=True).strip()
    exe_path = out_app / "FactorioIOS"
    platform = PLATFORM_IOS if args.sdk == "iphoneos" else PLATFORM_IOS_SIMULATOR
    factorio_macho.retarget(exe_path, platform, "26.0", sdk_ver, replacements)

    # Inject ONE single 16-byte LC_MAIN trampoline (ZERO edits to Factorio's __text!)
    # Ordinal 1 is the first LC_LOAD_DYLIB (P00.dylib -> FactorioCompat.dylib -> _FactorioIOSMain)
    patch_info = inject_main_trampoline(exe_path, target_symbol="_FactorioIOSMain", dylib_ordinal=1)
    patch_info["source_sha256"] = audit["sha256"]
    patch_info["version"] = audit["version"]
    patch_info["build"] = audit["build"]
    patch_info["zero_text_patches"] = True
    (ROOT / f"reports/trampoline-{args.sdk}.json").write_text(json.dumps(patch_info, indent=2) + "\n")
    print(f"Injected single LC_MAIN trampoline (orig=0x{orig_main_off:x} -> stub=0x{patch_info['entry_stub_offset']:x})")

    src_info = plistlib.loads((args.source / "Contents/Info.plist").read_bytes())
    info = {
        "CFBundleExecutable": "FactorioIOS",
        "CFBundleIdentifier": args.bundle_id,
        "CFBundleName": "Factorio",
        "CFBundleDisplayName": "Factorio",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": src_info.get("CFBundleVersion", "1"),
        "CFBundleShortVersionString": src_info.get("CFBundleShortVersionString", "2.1.28"),
        "CFBundleSupportedPlatforms": ["iPhoneOS" if args.sdk == "iphoneos" else "iPhoneSimulator"],
        "MinimumOSVersion": "26.0",
        "UIDeviceFamily": [1, 2],
        "LSRequiresIPhoneOS": True,
        "UILaunchScreen": {},
        "UIRequiresFullScreen": True,
        "UIStatusBarHidden": True,
        "UIViewControllerBasedStatusBarAppearance": False,
        "UIApplicationSupportsIndirectInputEvents": True,
        "UIFileSharingEnabled": True,
        "LSSupportsOpeningDocumentsInPlace": True,
        "LSSupportsGameMode": True,
        "GCSupportsGameMode": True,
        "CADisableMinimumFrameDurationOnPhone": True,
        "GCSupportsControllerUserInteraction": True,
        "GCSupportedGameControllers": [{"ProfileName": "ExtendedGamepad"}],
        "LSApplicationCategoryType": "public.app-category.strategy-games",
        "UISupportedInterfaceOrientations": [
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
            "UIInterfaceOrientationPortrait",
        ],
    }
    info.update(build_app_icon(args.source, out_app, args.sdk))
    (out_app / "Info.plist").write_bytes(plistlib.dumps(info))

    if not args.skip_data:
        print("Cloning Factorio game data (APFS clonefile)...")
        data_dst = out_app / "data"
        try:
            subprocess.run(["cp", "-cR", str(args.source / "Contents/data"), str(data_dst)], check=True)
        except subprocess.CalledProcessError:
            shutil.copytree(args.source / "Contents/data", data_dst, dirs_exist_ok=True)

    subprocess.run(["codesign", "--force", "--sign", "-", str(out_app)], check=True)
    print(f"Built app bundle: {out_app}")


if __name__ == "__main__":
    main()

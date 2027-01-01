#!/usr/bin/env python3
"""Audit Factorio's ARM64 imported symbols against the installed iPhoneOS SDK .tbd files."""
from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import re
import subprocess
from pathlib import Path

import yaml

from macho import MachO

IOS_ARM64_TARGETS = {"arm64-ios", "arm64e-ios", "arm64e.x1-ios", "arm64-ios-simulator"}


class TBDLoader(yaml.SafeLoader):
    pass


TBDLoader.add_constructor("!tapi-tbd", lambda loader, node: loader.construct_mapping(node, deep=True))
TBDLoader.add_constructor("!tapi-tbd-v3", lambda loader, node: loader.construct_mapping(node, deep=True))


def sdk_path(sdk: str) -> Path:
    return Path(subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip())


def mobile_path(path: str) -> str:
    return re.sub(r"/Versions/[^/]+/", "/", path)


def sdk_exports(sdk: Path, install_name: str, seen: set[str] | None = None) -> set[str]:
    if seen is None:
        seen = set()
    if install_name in seen:
        return set()
    seen.add(install_name)
    stem = sdk / install_name.lstrip("/")
    tbd = stem.with_suffix(".tbd") if stem.suffix == ".dylib" else Path(str(stem) + ".tbd")
    if not tbd.exists():
        return set()
    exports: set[str] = set()
    for doc in yaml.load_all(tbd.read_text(), Loader=TBDLoader):
        if not doc:
            continue
        for group in doc.get("exports", []) + doc.get("reexports", []):
            targets = group.get("targets", [])
            if targets and not IOS_ARM64_TARGETS.intersection(targets):
                continue
            exports.update(group.get("symbols", []))
            exports.update(group.get("weak-symbols", []))
            exports.update(group.get("thread-local-symbols", []))
            for cls in group.get("objc-classes", []):
                exports.update((f"_OBJC_CLASS_$_{cls}", f"_OBJC_METACLASS_$_{cls}"))
            for ivar in group.get("objc-ivars", []):
                exports.add(f"_OBJC_IVAR_$_{ivar}")
            for eh in group.get("objc-eh-types", []):
                exports.add(f"_OBJC_EHTYPE_$_{eh}")
        for group in doc.get("reexported-libraries", []):
            targets = group.get("targets", ["arm64-ios"])
            if not IOS_ARM64_TARGETS.intersection(targets):
                continue
            for lib in group.get("libraries", []):
                exports.update(sdk_exports(sdk, lib, seen))
    return exports


def run_audit(app_path: Path, sdk_name: str = "iphoneos", report_path: Path | None = None) -> dict:
    binary = app_path / "Contents/MacOS/factorio"
    if not binary.exists():
        raise FileNotFoundError(f"Factorio executable not found at {binary}")
    macho = MachO(binary)
    symbols = macho.symbols()
    imports = [s for s in symbols if "library" in s]
    sdk = sdk_path(sdk_name)
    libraries = []
    for lib in macho.libraries:
        dest = mobile_path(lib)
        exports = sdk_exports(sdk, dest)
        required = [s for s in imports if s["library"] == lib]
        missing = [s for s in required if s["name"] not in exports]
        libraries.append(
            dict(
                original=lib,
                mobile=dest,
                sdk_has_exports=bool(exports),
                import_count=len(required),
                missing=missing,
            )
        )
    info = plistlib.loads((app_path / "Contents/Info.plist").read_bytes())
    result = dict(
        source=str(binary),
        sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
        version=info.get("CFBundleShortVersionString", "unknown"),
        build=info.get("CFBundleVersion", "unknown"),
        sdk=str(sdk),
        original_entry_offset=macho.main_entry_offset(),
        total_imports=len(imports),
        libraries=libraries,
    )
    if report_path:
        report_path.parent.mkdir(parents=True, exist_ok=True)
        report_path.write_text(json.dumps(result, indent=2) + "\n")
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, default=Path("/Applications/Factorio.app"))
    parser.add_argument("--sdk", choices=["iphoneos", "iphonesimulator"], default="iphoneos")
    parser.add_argument("--out", type=Path, default=Path("reports/audit-iphoneos.json"))
    args = parser.parse_args()
    res = run_audit(args.app, args.sdk, args.out)
    print(f"Factorio {res['version']} (build {res['build']}), SHA-256 {res['sha256'][:16]}...")
    print(f"LC_MAIN entryoff: 0x{res['original_entry_offset']:x}, total imports: {res['total_imports']}")
    for lib in res["libraries"]:
        if lib["missing"] or not lib["sdk_has_exports"]:
            print(
                f"  {Path(lib['original']).name:26s} imports={lib['import_count']:3d} "
                f"missing={len(lib['missing']):3d} sdk_tbd={lib['sdk_has_exports']}"
            )


if __name__ == "__main__":
    main()

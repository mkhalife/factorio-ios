#!/usr/bin/env python3
"""Build, sign, verify, install, and optionally launch FactorioIOS on physical iPhone Duo."""
from __future__ import annotations

import argparse
import subprocess
from pathlib import Path

from local_config import get_setting

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DEVICE = get_setting("device_udid", "FACTORIO_DEVICE_UDID", "")
DEFAULT_BUNDLE_ID = get_setting("bundle_id", "FACTORIO_BUNDLE_ID", "com.example.factorio")
DEFAULT_TEAM = get_setting("team_id", "FACTORIO_TEAM_ID", "")


def run(cmd: list[str]) -> None:
    print("+", " ".join(cmd))
    subprocess.run(cmd, check=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", default=DEFAULT_DEVICE)
    parser.add_argument("--bundle-id", default=DEFAULT_BUNDLE_ID)
    parser.add_argument("--team", default=DEFAULT_TEAM)
    parser.add_argument("--build-only", action="store_true")
    parser.add_argument("--no-launch", action="store_true")
    args = parser.parse_args()

    if not args.team:
        raise SystemExit("Missing Apple Team ID. Set team_id in .local-config.json, pass --team, or set FACTORIO_TEAM_ID.")
    if not args.build_only and not args.device:
        raise SystemExit("Missing device UDID. Set device_udid in .local-config.json, pass --device, or set FACTORIO_DEVICE_UDID.")

    run(["xcodegen", "generate", "--spec", str(ROOT / "project.yml")])
    derived = ROOT / "build" / "Xcode"
    run([
        "xcodebuild",
        "-project", str(ROOT / "FactorioIOS.xcodeproj"),
        "-scheme", "FactorioIOS",
        "-configuration", "Release",
        "-sdk", "iphoneos",
        "-destination", "generic/platform=iOS",
        "-derivedDataPath", str(derived),
        f"DEVELOPMENT_TEAM={args.team}",
        f"PRODUCT_BUNDLE_IDENTIFIER={args.bundle_id}",
        "-allowProvisioningUpdates",
        "build",
    ])

    app = derived / "Build/Products/Release-iphoneos/FactorioIOS.app"
    run(["codesign", "--verify", "--deep", "--strict", str(app)])
    print("=== Entitlements ===")
    subprocess.run(["codesign", "-d", "--entitlements", "-", str(app)], check=False)

    if args.build_only:
        print(f"Verified signed app: {app}")
        return

    run(["xcrun", "devicectl", "device", "install", "app", "--device", args.device, str(app)])
    if not args.no_launch:
        run(["xcrun", "devicectl", "device", "process", "launch", "--device", args.device, args.bundle_id])


if __name__ == "__main__":
    main()

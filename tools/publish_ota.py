#!/usr/bin/env python3
"""Package signed FactorioIOS.app into an IPA + OTA manifest + index.html for Tailscale serve."""
from __future__ import annotations

import argparse
import html
import json
import shutil
import subprocess
import urllib.parse
from datetime import datetime
from pathlib import Path

from local_config import get_setting

ROOT = Path(__file__).resolve().parents[1]
SERVE_DIR = ROOT / "build" / "ota" / "serve"
BASE_URL = get_setting("ota_base_url", "FACTORIO_OTA_BASE_URL", "https://your-host.ts.net/factorio").rstrip("/")
BUNDLE_ID = get_setting("bundle_id", "FACTORIO_BUNDLE_ID", "com.example.factorio")
BUILDS_DB = SERVE_DIR / ".builds.json"


def build_manifest(ipa_name: str, version: str, title: str) -> str:
    ipa_url = f"{BASE_URL}/{urllib.parse.quote(ipa_name)}"
    icon_url = f"{BASE_URL}/icon.png"
    bundle_ver = f"2.1.28.{version}"
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key>
          <string>software-package</string>
          <key>url</key>
          <string>{html.escape(ipa_url)}</string>
        </dict>
        <dict>
          <key>kind</key>
          <string>display-image</string>
          <key>url</key>
          <string>{html.escape(icon_url)}</string>
        </dict>
        <dict>
          <key>kind</key>
          <string>full-size-image</string>
          <key>url</key>
          <string>{html.escape(icon_url)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key>
        <string>{BUNDLE_ID}</string>
        <key>bundle-version</key>
        <string>{bundle_ver}</string>
        <key>kind</key>
        <string>software</string>
        <key>title</key>
        <string>{html.escape(title)}</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
"""


def render_index(builds: list[dict]) -> str:
    cards = []
    for i, b in enumerate(builds):
        manifest_url = f"{BASE_URL}/{b['manifest']}"
        itms_href = "itms-services://?action=download-manifest&url=" + urllib.parse.quote(manifest_url, safe="")
        badge = '<span class="badge">LATEST</span>' if i == 0 else ""
        notes_html = html.escape(b.get("notes", ""))
        cards.append(
            f"""
    <div class="build">
      <div class="build-head">
        <span class="ver">Factorio v{html.escape(b['version'])} {badge}</span>
        <span class="meta">{html.escape(b['size'])} &middot; {html.escape(b['date'])}</span>
      </div>
      <p class="notes">{notes_html}</p>
      <a class="btn" href="{html.escape(itms_href)}">Install v{html.escape(b['version'])}</a>
    </div>"""
        )

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Factorio iOS — OTA Builds</title>
<style>
  body {{
    margin: 0;
    padding: 28px 16px;
    background: #111114;
    color: #eceae4;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
    line-height: 1.5;
  }}
  .card {{
    max-width: 480px;
    margin: 0 auto;
    background: #1b1b21;
    border: 1px solid #2e2e38;
    border-radius: 18px;
    padding: 26px 22px;
    text-align: center;
  }}
  img.icon {{
    width: 84px;
    height: 84px;
    border-radius: 20px;
    margin-bottom: 12px;
    border: 1px solid #353542;
  }}
  h1 {{ margin: 0 0 6px; font-size: 22px; font-weight: 700; }}
  p.sub {{ margin: 0 0 20px; font-size: 14px; color: #a6a39a; }}
  .build {{
    text-align: left;
    background: #23232c;
    border: 1px solid #353542;
    border-radius: 12px;
    padding: 14px 16px;
    margin-bottom: 12px;
  }}
  .build-head {{
    display: flex;
    justify-content: space-between;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
    margin-bottom: 6px;
  }}
  .ver {{ font-size: 16px; font-weight: 700; }}
  .meta {{ font-size: 12px; color: #9c9990; }}
  .badge {{
    display: inline-block;
    margin-left: 6px;
    padding: 2px 6px;
    font-size: 10px;
    font-weight: 700;
    border-radius: 6px;
    background: #f5a028;
    color: #111114;
    vertical-align: middle;
  }}
  .notes {{ margin: 0 0 12px; font-size: 13px; color: #cbc7be; }}
  a.btn {{
    display: block;
    text-align: center;
    padding: 12px 16px;
    border-radius: 10px;
    background: #f5a028;
    color: #111114;
    text-decoration: none;
    font-weight: 700;
    font-size: 15px;
  }}
  a.btn:active {{ opacity: 0.82; }}
  a.btn.secondary {{
    background: #2c2c38;
    color: #eceae4;
    border: 1px solid #444456;
    margin-top: 8px;
  }}
  .hint {{ margin-top: 16px; font-size: 12px; color: #8c8980; text-align: left; }}
</style>
</head>
<body>
  <div class="card">
    <img class="icon" src="icon.png" alt="Factorio">
    <h1>Factorio iOS</h1>
    <p class="sub">Factorio 2.1.28 Native &middot; Tailscale OTA Builds</p>
    {''.join(cards)}
    <a class="btn secondary" href="udid.mobileconfig">Get This Device’s UDID (for iPad / new device)</a>
    <p class="hint">
      Keep Tailscale connected during download (~1.5 GB). After tapping Install,
      accept the prompt and check your Home Screen — your saves are preserved when updating in place.
    </p>
  </div>
</body>
</html>
"""


def main() -> None:
    global BASE_URL, BUNDLE_ID
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, default=ROOT / "build/iphoneos/FactorioIOS.app")
    parser.add_argument("--version", required=True, help="Short build version label, e.g. 2")
    parser.add_argument("--notes", default="")
    parser.add_argument("--base-url", default=BASE_URL)
    parser.add_argument("--bundle-id", default=BUNDLE_ID)
    args = parser.parse_args()
    BASE_URL = args.base_url.rstrip("/")
    BUNDLE_ID = args.bundle_id

    app = args.app.resolve()
    if not app.exists():
        raise FileNotFoundError(f"App bundle not found: {app}")

    # Verify signature before publishing
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)

    SERVE_DIR.mkdir(parents=True, exist_ok=True)

    # Generate 512x512 icon.png if available
    icon_src = ROOT / "build/app-icon-iphoneos/Assets.xcassets/AppIcon.appiconset/Factorio.png"
    icon_dst = SERVE_DIR / "icon.png"
    if icon_src.exists():
        subprocess.run(["sips", "-z", "512", "512", str(icon_src), "--out", str(icon_dst)], check=True, stdout=subprocess.DEVNULL)

    ipa_name = f"FactorioIOS-v{args.version}.ipa"
    ipa_path = SERVE_DIR / ipa_name
    stage = ROOT / "build" / "ota" / "stage"
    if stage.exists():
        shutil.rmtree(stage)
    payload = stage / "Payload"
    payload.mkdir(parents=True)
    # APFS clonefile makes staging near-instant!
    subprocess.run(["cp", "-cR", str(app), str(payload / "FactorioIOS.app")], check=True)

    if ipa_path.exists():
        ipa_path.unlink()
    # Store mode (-0) avoids wasting CPU re-compressing PNG/OGG assets & speeds up packaging massively
    subprocess.run(["zip", "-0", "-r", "-q", "-y", str(ipa_path), "Payload"], cwd=stage, check=True)
    shutil.rmtree(stage)

    size_mb = ipa_path.stat().st_size / (1024 * 1024)
    size_str = f"{size_mb / 1024:.2f} GB" if size_mb >= 1000 else f"{size_mb:.0f} MB"

    manifest_name = f"manifest-v{args.version}.plist"
    manifest_xml = build_manifest(ipa_name, args.version, f"Factorio v{args.version}")
    (SERVE_DIR / manifest_name).write_text(manifest_xml)
    (SERVE_DIR / "manifest.plist").write_text(manifest_xml)

    builds: list[dict] = json.loads(BUILDS_DB.read_text()) if BUILDS_DB.exists() else []
    builds = [b for b in builds if b.get("version") != args.version]
    builds.insert(
        0,
        {
            "version": args.version,
            "ipa": ipa_name,
            "manifest": manifest_name,
            "size": size_str,
            "date": datetime.now().strftime("%b %d %H:%M"),
            "notes": args.notes,
        },
    )
    BUILDS_DB.write_text(json.dumps(builds, indent=2) + "\n")
    (SERVE_DIR / "index.html").write_text(render_index(builds))

    print(f"Published {ipa_path} ({size_str})")
    print(f"Manifest: {BASE_URL}/{manifest_name}")
    print(f"Install page: {BASE_URL}/")


if __name__ == "__main__":
    main()

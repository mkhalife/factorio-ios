#!/usr/bin/env python3
"""Threaded HTTP OTA server with Range request support + self-hosted Apple UDID lookup."""
from __future__ import annotations

import html
import http.server
import json
import os
import plistlib
import re
import socketserver
import urllib.parse
from datetime import datetime
from pathlib import Path

from local_config import get_setting

ROOT = Path(__file__).resolve().parents[1] / "build" / "ota" / "serve"
HOST = "127.0.0.1"
PORT = int(os.environ.get("FACTORIO_OTA_PORT", "8766"))
BASE_URL = get_setting("ota_base_url", "FACTORIO_OTA_BASE_URL", "https://your-host.ts.net/factorio").rstrip("/")
BUNDLE_ID = get_setting("bundle_id", "FACTORIO_BUNDLE_ID", "com.example.factorio")
DEVICES_DB = ROOT / ".devices.json"

MIME = {
    ".plist": "application/xml",
    ".ipa": "application/octet-stream",
    ".html": "text/html; charset=utf-8",
    ".png": "image/png",
    ".mobileconfig": "application/x-apple-aspen-config",
}

RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")


def build_udid_mobileconfig() -> bytes:
    payload = {
        "PayloadContent": {
            "URL": f"{BASE_URL}/udid-callback",
            "DeviceAttributes": ["UDID", "PRODUCT", "VERSION", "SERIAL"],
        },
        "PayloadOrganization": "Factorio iOS OTA",
        "PayloadDisplayName": "Factorio iOS — Get Device UDID",
        "PayloadVersion": 1,
        "PayloadUUID": "7F3A1D2C-9E4B-4F8A-B6C5-1D2E3F4A5B6C",
        "PayloadIdentifier": f"{BUNDLE_ID}.udid-profile",
        "PayloadDescription": (
            "Temporarily sends this device's UDID, model, OS version, and serial "
            "directly to your Mac mini over Tailscale so it can be added to your "
            "Factorio provisioning profile. Nothing stays installed."
        ),
        "PayloadType": "Profile Service",
    }
    return plistlib.dumps(payload, fmt=plistlib.FMT_XML)


def render_udid_result(udid: str, product: str, version: str, serial: str) -> bytes:
    u = html.escape(udid)
    p = html.escape(product or "Unknown")
    v = html.escape(version or "Unknown")
    s = html.escape(serial or "Unknown")
    doc = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Factorio iOS — Device UDID</title>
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
  h1 {{ margin: 0 0 8px; font-size: 22px; font-weight: 700; }}
  p.sub {{ margin: 0 0 18px; font-size: 14px; color: #a6a39a; }}
  .udid-box {{
    background: #111114;
    border: 1px solid #3c3c4c;
    border-radius: 12px;
    padding: 14px 12px;
    font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    font-size: 14px;
    font-weight: 600;
    color: #f5a028;
    word-break: break-all;
    user-select: all;
    -webkit-user-select: all;
    margin-bottom: 14px;
  }}
  .meta {{
    text-align: left;
    background: #23232c;
    border: 1px solid #353542;
    border-radius: 12px;
    padding: 12px 14px;
    font-size: 13px;
    color: #cbc7be;
    margin-bottom: 16px;
  }}
  .meta div {{ display: flex; justify-content: space-between; padding: 2px 0; }}
  .meta span.lbl {{ color: #9c9990; }}
  button.btn, a.btn {{
    display: block;
    width: 100%;
    box-sizing: border-box;
    text-align: center;
    padding: 12px 16px;
    border: none;
    border-radius: 10px;
    background: #f5a028;
    color: #111114;
    text-decoration: none;
    font-weight: 700;
    font-size: 15px;
    cursor: pointer;
    margin-bottom: 10px;
  }}
  a.btn.secondary {{
    background: #2c2c38;
    color: #eceae4;
    border: 1px solid #444456;
  }}
  .hint {{ margin-top: 8px; font-size: 12px; color: #8c8980; }}
</style>
</head>
<body>
  <div class="card">
    <h1>Device UDID Captured</h1>
    <p class="sub">Saved straight to your Mac mini over Tailscale.</p>
    <div class="udid-box" id="udid">{u}</div>
    <div class="meta">
      <div><span class="lbl">Model</span><span>{p}</span></div>
      <div><span class="lbl">OS Version</span><span>{v}</span></div>
      <div><span class="lbl">Serial</span><span>{s}</span></div>
    </div>
    <button class="btn" id="copyBtn" onclick="copyUdid()">Copy UDID</button>
    <a class="btn secondary" href="./">Back to Factorio OTA</a>
    <p class="hint">No profile was permanently installed on this device.</p>
  </div>
<script>
function copyUdid() {{
  var text = document.getElementById('udid').innerText.trim();
  var btn = document.getElementById('copyBtn');
  if (navigator.clipboard && navigator.clipboard.writeText) {{
    navigator.clipboard.writeText(text).then(function() {{
      btn.textContent = 'Copied!';
      setTimeout(function() {{ btn.textContent = 'Copy UDID'; }}, 1800);
    }}).catch(fallback);
  }} else {{
    fallback();
  }}
  function fallback() {{
    var range = document.createRange();
    range.selectNodeContents(document.getElementById('udid'));
    var sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(range);
    try {{ document.execCommand('copy'); btn.textContent = 'Copied!'; }} catch (e) {{}}
  }}
}}
</script>
</body>
</html>
"""
    return doc.encode("utf-8")


def record_device(udid: str, product: str, version: str, serial: str) -> None:
    ROOT.mkdir(parents=True, exist_ok=True)
    db: dict[str, dict] = {}
    if DEVICES_DB.exists():
        try:
            db = json.loads(DEVICES_DB.read_text())
        except Exception:
            db = {}
    db[udid] = {
        "udid": udid,
        "product": product,
        "version": version,
        "serial": serial,
        "seen": datetime.now().isoformat(timespec="seconds"),
    }
    DEVICES_DB.write_text(json.dumps(db, indent=2) + "\n")
    print(f"UDID captured: {udid} (product={product}, version={version}, serial={serial})", flush=True)


class OTAHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT), **kwargs)

    def guess_type(self, path: str) -> str:
        _, ext = os.path.splitext(path)
        return MIME.get(ext.lower(), super().guess_type(path))

    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        self.send_header("Accept-Ranges", "bytes")
        super().end_headers()

    def _read_request_body(self) -> bytes:
        cl = self.headers.get("Content-Length")
        if cl is not None:
            return self.rfile.read(int(cl))
        te = (self.headers.get("Transfer-Encoding") or "").lower()
        if "chunked" in te:
            chunks: list[bytes] = []
            while True:
                line = self.rfile.readline().strip()
                if not line:
                    break
                size = int(line.split(b";", 1)[0], 16)
                if size == 0:
                    self.rfile.readline()
                    break
                chunks.append(self.rfile.read(size))
                self.rfile.readline()
            return b"".join(chunks)
        return b""

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        route = parsed.path

        if route == "/udid.mobileconfig":
            data = build_udid_mobileconfig()
            self.send_response(200)
            self.send_header("Content-Type", "application/x-apple-aspen-config")
            self.send_header("Content-Disposition", 'attachment; filename="factorio-udid.mobileconfig"')
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return

        if route == "/udid-result":
            qs = urllib.parse.parse_qs(parsed.query)
            udid = qs.get("udid", ["Unknown"])[0]
            product = qs.get("product", [""])[0]
            version = qs.get("version", [""])[0]
            serial = qs.get("serial", [""])[0]
            data = render_udid_result(udid, product, version, serial)
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return

        return super().do_GET()

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path != "/udid-callback":
            self.send_error(404, "Not found")
            return

        body = self._read_request_body()
        start = body.find(b"<?xml")
        if start < 0:
            start = body.find(b"<plist")
        end = body.rfind(b"</plist>")
        if start < 0 or end < 0:
            self.send_error(400, "No plist payload found in callback")
            return

        plist_bytes = body[start : end + len(b"</plist>")]
        try:
            info = plistlib.loads(plist_bytes)
        except Exception as exc:
            self.send_error(400, f"Invalid plist payload: {exc}")
            return

        udid = str(info.get("UDID", "")).strip()
        product = str(info.get("PRODUCT", "")).strip()
        version = str(info.get("VERSION", "")).strip()
        serial = str(info.get("SERIAL", "")).strip()
        if not udid:
            self.send_error(400, "Missing UDID in plist payload")
            return

        record_device(udid, product, version, serial)
        query = urllib.parse.urlencode(
            {"udid": udid, "product": product, "version": version, "serial": serial}
        )
        location = f"{BASE_URL}/udid-result?{query}"
        self.send_response(301)
        self.send_header("Location", location)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def send_head(self):
        path = self.translate_path(self.path)
        if os.path.isdir(path):
            return super().send_head()
        if not os.path.isfile(path):
            self.send_error(404, "File not found")
            return None

        range_header = self.headers.get("Range")
        if not range_header:
            return super().send_head()

        m = RANGE_RE.match(range_header.strip())
        if not m:
            return super().send_head()

        size = os.path.getsize(path)
        start_s, end_s = m.groups()
        if start_s == "" and end_s == "":
            return super().send_head()

        if start_s == "":
            length = int(end_s)
            start = max(0, size - length)
            end = size - 1
        else:
            start = int(start_s)
            end = int(end_s) if end_s != "" else size - 1
            end = min(end, size - 1)

        if start > end or start >= size:
            self.send_response(416)
            self.send_header("Content-Range", f"bytes */{size}")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return None

        f = open(path, "rb")
        f.seek(start)
        content_len = end - start + 1
        ctype = self.guess_type(path)
        self.send_response(206)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Content-Length", str(content_len))
        self.end_headers()
        self._range_remaining = content_len
        return f

    def copyfile(self, source, outputfile) -> None:
        remaining = getattr(self, "_range_remaining", None)
        if remaining is None:
            return super().copyfile(source, outputfile)
        del self._range_remaining
        buf_size = 64 * 1024
        while remaining > 0:
            chunk = source.read(min(buf_size, remaining))
            if not chunk:
                break
            try:
                outputfile.write(chunk)
            except (BrokenPipeError, ConnectionResetError):
                break
            remaining -= len(chunk)


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main() -> None:
    ROOT.mkdir(parents=True, exist_ok=True)
    with ThreadingHTTPServer((HOST, PORT), OTAHandler) as srv:
        print(f"Factorio OTA server listening on http://{HOST}:{PORT} serving {ROOT}", flush=True)
        srv.serve_forever()


if __name__ == "__main__":
    main()

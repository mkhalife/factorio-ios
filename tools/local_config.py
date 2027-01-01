"""Load personal signing/device/OTA settings from env vars or gitignored .local-config.json."""
from __future__ import annotations

import json
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG_PATH = ROOT / ".local-config.json"


def _load_local_config() -> dict[str, str]:
    if not CONFIG_PATH.exists():
        return {}
    try:
        data = json.loads(CONFIG_PATH.read_text())
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def get_setting(key: str, env_var: str, default: str = "") -> str:
    env_val = os.environ.get(env_var, "").strip()
    if env_val:
        return env_val
    file_val = _load_local_config().get(key, "")
    if isinstance(file_val, str) and file_val.strip():
        return file_val.strip()
    return default

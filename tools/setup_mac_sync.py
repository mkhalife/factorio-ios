#!/usr/bin/env python3
"""Configure macOS Factorio saves to sync directly with iCloud Drive/Factorio/saves."""
from __future__ import annotations

import shutil
from datetime import datetime
from pathlib import Path

ICLOUD_SAVES = Path.home() / "Library/Mobile Documents/com~apple~CloudDocs/Factorio/saves"
MAC_FACTORIO_DIR = Path.home() / "Library/Application Support/factorio"
MAC_SAVES = MAC_FACTORIO_DIR / "saves"


def main() -> None:
    ICLOUD_SAVES.mkdir(parents=True, exist_ok=True)
    MAC_FACTORIO_DIR.mkdir(parents=True, exist_ok=True)

    if MAC_SAVES.is_symlink():
        current = MAC_SAVES.resolve()
        if current == ICLOUD_SAVES.resolve():
            print(f"Already linked: {MAC_SAVES} -> {ICLOUD_SAVES}")
            return
        print(f"Updating existing symlink ({current}) -> {ICLOUD_SAVES}")
        MAC_SAVES.unlink()
    elif MAC_SAVES.exists():
        # Copy any existing Mac saves into iCloud Drive first, then back up original folder.
        for item in MAC_SAVES.iterdir():
            if item.suffix.lower() == ".zip":
                dst = ICLOUD_SAVES / item.name
                if not dst.exists():
                    shutil.copy2(item, dst)
                    print(f"Migrated save to iCloud Drive: {item.name}")
        backup = MAC_FACTORIO_DIR / f"saves.backup-{datetime.now().strftime('%Y%m%d-%H%M%S')}"
        MAC_SAVES.rename(backup)
        print(f"Backed up previous saves folder to: {backup}")

    MAC_SAVES.symlink_to(ICLOUD_SAVES)
    print(f"Linked Mac Factorio saves -> {ICLOUD_SAVES}")
    print("On iPhone Duo: open Factorio -> Settings pill -> 'iCloud Folder' -> pick iCloud Drive/Factorio/saves once.")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Writes the SermonEdit app icon: Resources/AppIcon.icns and a 1024 px AppIcon.png.

The icon is the navy emblem from scripts/make-emblem.py (a cross over a video frame
with a play button, in a cream badge), matching the SermonRecord brand family.
Requires Pillow:  python3 scripts/make-icon.py
"""
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("emblem", ROOT / "scripts" / "make-emblem.py")
emblem = importlib.util.module_from_spec(spec)
spec.loader.exec_module(emblem)

icon = emblem.app_icon(1024)
out = ROOT / "Resources"
icon.save(out / "AppIcon.png")
icon.save(out / "AppIcon.icns",
          sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
print("wrote", out / "AppIcon.png", "and", out / "AppIcon.icns")

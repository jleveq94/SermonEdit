#!/usr/bin/env python3
"""Turns Resources/AppIcon.png (from scripts/make-icon.js) into Resources/AppIcon.icns.
Requires Pillow:  python3 scripts/make-icns.py"""
from pathlib import Path
from PIL import Image

res = Path(__file__).resolve().parent.parent / "Resources"
Image.open(res / "AppIcon.png").convert("RGBA").save(
    res / "AppIcon.icns", sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
print("wrote", res / "AppIcon.icns")

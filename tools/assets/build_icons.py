#!/usr/bin/env python3
"""Build pixel-preserving PNG sizes, a Windows ICO and a macOS ICNS.

Artwork is generated separately. This script only packages committed sources.
The ICNS step requires macOS's iconutil; PNG and ICO builds work everywhere.
"""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BRANDING = ROOT / "asset" / "branding"
STAGING = ROOT / "builds" / "branding"
SIZES = (16, 24, 32, 48, 64, 128, 256, 512, 1024)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=os.environ.get("GODOT_BIN", "godot"))
    args = parser.parse_args()
    result = subprocess.run([args.godot, "--headless", "--path", str(ROOT), "--script",
                             "tools/assets/build_icons.gd"], cwd=ROOT, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    print(result.stdout, end="", flush=True)
    result.check_returncode()
    # Godot can return zero for script parse errors. Never package stale PNGs.
    if "ICON_SIZES_RESULT: PASS" not in result.stdout or "ERROR:" in result.stdout:
        raise RuntimeError("Godot icon conversion did not complete successfully")

    rasters = {}
    for size in SIZES:
        data = (STAGING / f"endless-warfare-{size}.png").read_bytes()
        if data[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", data[16:24]) != (size, size):
            raise RuntimeError(f"Invalid {size}px PNG")
        rasters[size] = data

    (BRANDING / "endless-warfare-256.png").write_bytes(rasters[256])

    # Modern Windows supports lossless RGBA PNG entries in ICO containers.
    ico_sizes = (16, 24, 32, 48, 64, 128, 256)
    offset = 6 + 16 * len(ico_sizes)
    directory = bytearray(struct.pack("<HHH", 0, 1, len(ico_sizes)))
    for size in ico_sizes:
        data = rasters[size]
        edge = size if size < 256 else 0
        directory.extend(struct.pack("<BBBBHHII", edge, edge, 0, 0, 1, 32,
                                     len(data), offset))
        offset += len(data)
    ico = BRANDING / "endless-warfare.ico"
    ico.write_bytes(directory + b"".join(rasters[size] for size in ico_sizes))
    print("ICON_ICO_RESULT: PASS (7 RGBA PNG entries, 16–256px)", flush=True)

    iconutil = shutil.which("iconutil")
    if iconutil:
        subprocess.run([iconutil, "--convert", "icns", "--output",
                        str(BRANDING / "endless-warfare.icns"),
                        str(STAGING / "EndlessWarfare.iconset")], check=True)
        print("ICON_ICNS_RESULT: PASS (16–1024px, standard and Retina)", flush=True)
    else:
        print("ICNS unchanged: rebuilding it requires macOS iconutil.", flush=True)


if __name__ == "__main__":
    main()

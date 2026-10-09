#!/usr/bin/env python3
"""Compile the built-in Godot tile table into native command rules."""
from pathlib import Path
import re
import sys
root = Path(__file__).resolve().parents[1]
source = (root / 'core/world/tile_catalog.gd').read_text()
records = re.findall(r'\["([A-Z0-9_]+)",\s*(\d+),\s*(-?\d+)', source)
enum = re.search(r'enum Tile\s*\{([^}]+)', (root / 'core/world/world_types.gd').read_text(), re.S)[1]
names = [n.strip() for n in enum.split(',') if n.strip()]
if [r[0] for r in records] != names:
    raise SystemExit('TileCatalog and WorldTypes disagree; update both before building')
header = '#pragma once\n#include <array>\nnamespace ew {\nenum class Tile : int {\n'
header += ',\n'.join('    '+name+'='+str(i) for i,name in enumerate(names))
header += '\n};\ninline constexpr std::array<int, '+str(len(names))+'> TileLayers = {'+','.join(r[1] for r in records)+'};\n}\n'
target = Path(sys.argv[1])
target.parent.mkdir(parents=True, exist_ok=True)
if not target.exists() or target.read_text() != header:
    target.write_text(header)

#!/usr/bin/env python3
"""Snap a transparent sprite sheet into a new layered Aseprite draft."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
BUILD = ROOT / 'builds' / 'art-pipelines'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_recipe(path):
    data = json.loads(path.read_text(encoding='utf8'))
    if not isinstance(data, dict):
        raise ValueError('expected one recipe object')
    for field in ('source', 'prompt'):
        if field == 'prompt' and field not in data:
            continue
        if not isinstance(data.get(field), str) or not (path.parent / data[field]).is_file():
            raise ValueError(f'{field} must point to a file relative to {path}')
    if not isinstance(data.get('even_width', True), bool):
        raise ValueError('even_width must be true or false')
    names = data['ids']
    cols = data['columns']
    if not isinstance(names, list) or not names or not all(
        isinstance(s, str) and re.fullmatch('[a-z0-9][a-z0-9-]*', s) for s in names
    ) or len(set(names)) != len(names):
        raise ValueError('ids must be unique lower-case slice names')
    if type(cols) is not int or cols < 1 or len(names) % cols:
        raise ValueError('columns must divide the number of ids')
    if type(data['colors']) is not int or not 1 <= data['colors'] <= 255:
        raise ValueError('colors must be an integer from 1 to 255')
    overrides = data.get('pitch', {})
    if not isinstance(overrides, dict) or not overrides.keys() <= set(names):
        raise ValueError('pitch must map known slice ids to source pixel spacing')
    if any(type(v) not in (int, float) or not 4 <= v <= 64 for v in overrides.values()):
        raise ValueError('pitch overrides must be between 4 and 64')
    return data


def run(path):
    if path.is_dir():
        path = path / 'recipe.json'
    recipe = load_recipe(path)
    expected = recipe.pop('expected_sha256', None)
    aseprite = shutil.which(os.environ.get('ASEPRITE_BIN') or 'aseprite')
    if not aseprite and not os.environ.get('ASEPRITE_BIN'):
        aseprite = shutil.which('/Applications/Aseprite.app/Contents/MacOS/aseprite')
    if not aseprite:
        raise ValueError('Set ASEPRITE_BIN to an Aseprite executable')
    aseprite = Path(aseprite).resolve()
    target = BUILD / 'cargo'
    subprocess.run(['cargo', 'build', '--locked', '--release', '--quiet', '-j', '2',
                    '--manifest-path', HERE / 'Cargo.toml', '--target-dir', target],
                   cwd=ROOT, check=True)
    snap = target / 'release' / ('island-snap.exe' if os.name == 'nt' else 'island-snap')
    with tempfile.TemporaryDirectory(dir=BUILD) as temp:
        stage = Path(temp)
        inputs = [stage / 'recipe.json']
        for field, name in [('source', 'source.png'), ('prompt', 'prompt.txt')]:
            if field in recipe:
                shutil.copyfile(path.parent / recipe[field], stage / name)
                recipe[field] = name
                inputs.append(stage / name)
        (stage / 'recipe.json').write_bytes((json.dumps(recipe, indent=2) + '\n').encode('utf8'))
        pitches = [str(recipe.get('pitch', {}).get(name, 0)) for name in recipe['ids']]
        subprocess.run([snap, 'source.png', str(recipe['columns']), str(recipe['colors']),
                        *pitches], cwd=stage, check=True)
        inputs.extend((stage / 'parts').glob('*.png'))
        hashes = {p.relative_to(stage).as_posix(): digest(p) for p in inputs}
        signature = hashlib.sha256(json.dumps(hashes, sort_keys=True).encode()).hexdigest()
        if expected is not None and expected != signature:
            raise ValueError('inputs or snapped pixels differ from the approved recipe')
        subprocess.run([aseprite, '-b', '--script', HERE / 'pack.lua'], cwd=stage, check=True)
        if not (stage / 'slices.json').is_file():
            raise ValueError('Aseprite did not finish verification. See the script output above.')
        receipt = json.loads((stage / 'slices.json').read_text(encoding='utf8'))
        receipt['sha256'] = hashes
        receipt['signature'] = signature
        (stage / 'slices.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf8')
        # A unique new folder protects manual edits on repeat runs.
        label = path.parent.name if path.name == 'recipe.json' else path.stem
        destination = Path(tempfile.mkdtemp(prefix=label + '-', dir=BUILD))
        stage.rename(destination / 'draft')
        print(f"Verified {len(receipt['slices'])} sprites, {receipt['colors']} colors.")
        print(destination / 'draft' / 'sheet.aseprite')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('recipe', type=Path, help='pipeline directory or recipe JSON file')
    try:
        run(parser.parse_args().recipe.resolve())
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f'Snapper: {error}\n')

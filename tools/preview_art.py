#!/usr/bin/env python3
"""Show saved Aseprite edits in the file:// catalogue. Never run the game exporter."""
import argparse
import base64
from datetime import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

import export_art as art

CACHE = art.ROOT / 'builds' / 'art-preview'


def render(source, temp, registration):
    # Work from a snapshot so Aseprite never touches the artist's document.
    sheet = temp / 'draft.aseprite'
    sheet.write_bytes(source)
    subprocess.run([art.aseprite_bin(), '-b', '--script-param', f'source={sheet}',
                    '--script-param', f'temp={temp}', '--script-param', f'registration={json.dumps(registration)}',
                    '--script', 'tools/art/preview.lua'],
                   cwd=art.ROOT, check=True, timeout=45)
    info = json.loads((temp / 'sheet.json').read_text())
    info['image'] = 'data:image/png;base64,' + base64.b64encode((temp / 'sheet.png').read_bytes()).decode()
    return info


def publish(drafts):
    # file:// pages may load a companion script, but cannot fetch local JSON.
    # Write the entire snapshot in one rename, away from the game and masters.
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=CACHE) as work:
        target = Path(work) / 'saved.js'
        target.write_text('window.savedDrafts=' + json.dumps(drafts, separators=(',', ':')) + ';\n')
        target.replace(CACHE / target.name)


def update(drafts, registry, receipt):
    changed = {}
    for key in registry['families']:
        path = art.master(key)
        file = art.ROOT / path
        paint = file.read_bytes()
        stamp = hashlib.sha256(paint).hexdigest()
        if receipt['masters'].get(path) == stamp:
            continue
        family = registry['families'][key]
        registration = {k: family[k] for k in ('source_offset', 'margin_marks') if k in family}
        if drafts.get(key, {}).get('stamp') == stamp and drafts[key].get('registration') == registration:
            changed[key] = drafts[key]
            continue
        with tempfile.TemporaryDirectory(prefix='ew-preview-') as folder:
            item = render(paint, Path(folder), registration)
        item['registration'] = registration
        item['stamp'] = stamp
        item['saved'] = datetime.fromtimestamp(file.stat().st_mtime).strftime('%H:%M:%S')
        changed[key] = item
        print(f"{key} saved at {item['saved']}, {item['outside']} pixels outside slices", flush=True)
    return changed


def open_catalogue():
    import webbrowser
    url = (art.ROOT / 'art/catalogue.html').as_uri()
    keys = art.read(art.REGISTRY)['families']
    latest = max(keys, key=lambda key: (art.ROOT / art.master(key)).stat().st_mtime_ns)
    webbrowser.open(url + '#' + latest)


def watch(once, launch=False):
    registry_file = art.ROOT / art.REGISTRY
    registry_time = previous = drafts = None
    if not once:
        print('Previewing saved changes. Press Refresh in art/catalogue.html or Ctrl+C here to stop.', flush=True)
    while True:
        try:
            revision = registry_file.stat().st_mtime_ns
            if revision != registry_time:
                registry = art.read(art.REGISTRY)
                paths = [registry_file, art.ROOT / art.RECEIPT]
                paths.extend(art.ROOT / art.master(k) for k in registry['families'])
                registry_time = revision
            # Aseprite may replace a file during a save. Read only settled files.
            state = [path.stat().st_mtime_ns for path in paths]
            if state != previous:
                next_drafts = update(drafts or {}, registry, art.read(art.RECEIPT))
                if state != [path.stat().st_mtime_ns for path in paths]:
                    continue
                if next_drafts != drafts:
                    publish(next_drafts)
                if previous is None and launch:
                    open_catalogue()
                previous, drafts = state, next_drafts
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            if once:
                raise
            print(f'Cannot read saved draft. Retrying. {error}', flush=True)
            time.sleep(3)
        if once:
            return
        time.sleep(0.3)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--once', action='store_true', help='Render the current saved drafts and exit')
    parser.add_argument('--open', action='store_true', help='Open the most recently saved family')
    args = parser.parse_args()
    os.nice(10)
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / 'preview.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if args.open:
                open_catalogue()
            print('A preview is already running. Refresh the open catalogue.')
            return
        watch(args.once, args.open)


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        pass

#!/usr/bin/env python3
"""Host the maintained native Godot world preview on loopback."""
import argparse
from contextlib import contextmanager
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import tempfile
import threading
import time

import macos_render
from cluster import ROOT, godot


@contextmanager
def native_preview(output: Path, port: int):
    """The background renderer shares no window or preferences with the editor."""
    command = [godot(), '--path', str(ROOT), '--minimized', '--resolution', '960x600',
               '--script', 'res://tools/preview/world.gd', '--', str(port)]
    log = output / 'native.log'
    with tempfile.TemporaryDirectory(prefix='EW-preview-') as folder, log.open('w') as stream:
        home = Path(folder)
        heartbeat = home / 'host' if macos_render.is_bundle(command[0]) else None
        if heartbeat:
            macos_render.prepare(ROOT, home / 'render')
            argv = macos_render.launch(command, home, log, output / 'native-error.log')
            # Launch Services owns the Metal process. Removing this private
            # marker requests a clean exit. Expiry also covers a crashed host.
            heartbeat.touch()
            argv.append(str(heartbeat))
        else:
            argv = command
        process = subprocess.Popen(argv, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                   start_new_session=bool(heartbeat))
        try:
            pid = process.pid
            if heartbeat:
                ready = home / 'render/builds/preview/server.json'
                deadline = time.monotonic() + 90
                while not ready.is_file() or not ready.stat().st_size:
                    if process.poll() is not None or time.monotonic() >= deadline:
                        raise RuntimeError(f'Preview did not start. See {log} and native-error.log')
                    time.sleep(0.05)
                info = ready.read_text()
                pid = json.loads(info)['pid']
                (output / 'server.json').write_text(info)
            yield process, pid, heartbeat
        finally:
            if process.poll() is None:
                if heartbeat:
                    heartbeat.unlink(missing_ok=True)
                else:
                    process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--http-port', type=int, default=18780)
    parser.add_argument('--ws-port', type=int, default=18781)
    args = parser.parse_args()
    if not all(1024 <= port <= 65535 for port in (args.http_port, args.ws_port)):
        parser.error('ports must be between 1024 and 65535')
    if args.http_port == args.ws_port:
        parser.error('HTTP and native WebSocket ports must differ')
    output = ROOT / 'builds/preview'
    output.mkdir(parents=True, exist_ok=True)
    handler = partial(SimpleHTTPRequestHandler, directory=str(ROOT / 'tools/preview'))
    server = ThreadingHTTPServer(('127.0.0.1', args.http_port), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    try:
        with native_preview(output, args.ws_port) as (process, pid, heartbeat):
            thread.start()
            url = f'http://127.0.0.1:{args.http_port}/index.html?ws-port={args.ws_port}'
            (output / 'host.json').write_text(json.dumps({'url': url, 'native_pid': pid}, indent=2) + '\n')
            print(f'WORLD_PREVIEW: {url}\nNative log: {output / "native.log"}\nCtrl-C stops this preview.', flush=True)
            while process.poll() is None:
                if heartbeat:
                    heartbeat.touch()
                time.sleep(1.0)
            return process.returncode
    except KeyboardInterrupt:
        return 0
    finally:
        if thread.is_alive():
            server.shutdown()
        server.server_close()


if __name__ == '__main__':
    raise SystemExit(main())

"""Private, single-player host for the macOS game bundle."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import traceback

from cluster import Cluster, WorldBuildMismatch, free_port
from local_map import MapInUse


def serve(parent: int, save: Path, game: Path, postgres: Path):
    status = save / f'launch-{parent}.json'
    stopping = False

    def stop(*_):
        nonlocal stopping
        stopping = True

    def cancelled():
        # When the window process exits, macOS reparents this child even if
        # a wrapper has not yet reaped the game's PID or drained its output.
        return stopping or os.getppid() != parent

    def report(stage, **fields):
        tmp = status.with_suffix('.tmp')
        tmp.write_text(json.dumps(dict(stage=stage, **fields)))
        tmp.replace(status)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    try:
        # A second double-click just after quitting can overlap pg_ctl stop.
        deadline = time.monotonic() + 12
        while (save / 'running.json').exists() and time.monotonic() < deadline:
            if cancelled():
                return
            time.sleep(.2)
        with Cluster(save, hosts=1, port=free_port(), workers=1, packaged_game=game,
                     postgres_bin=postgres, on_progress=report, cancelled=cancelled) as cluster:
            report('ready', port=cluster.port)
            while not cancelled():
                if any(p.poll() is not None for p in cluster.processes.values()):
                    raise RuntimeError('A local server stopped unexpectedly')
                time.sleep(.25)
    except InterruptedError:
        pass
    except WorldBuildMismatch:
        report('error', message='This world needs a different game version. Your save has been kept.')
    except MapInUse:
        report('error', message='This world is open in another game. Close it and try again.')
    except Exception as error:
        with (save / 'launcher.log').open('a') as log:
            traceback.print_exc(file=log)
        if isinstance(error, subprocess.CalledProcessError) and Path(error.cmd[0]).name == 'pg_ctl':
            report('error', message='Local database failed to start. Check postgres.log in the save folder.')
        else:
            report('error', message='Local world failed to start. Check launcher.log in the save folder.')
    finally:
        if cancelled():
            status.unlink(missing_ok=True)


if __name__ == '__main__':
    os.umask(0o077)
    # Finder may supply no locale. Give the private helper and PostgreSQL a
    # fixed locale before startup, leaving the game's own environment alone.
    os.environ['LC_ALL'] = 'C'
    # Use the private database even when launched from a developer shell.
    for key in list(os.environ):
        if key.startswith('PG'):
            del os.environ[key]
    root = Path(sys.executable).resolve().parent.parent
    serve(int(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), root / 'Database/bin')

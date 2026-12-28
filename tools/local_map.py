"""Local world metadata and deletion, coordinated with the launcher's lock."""
from __future__ import annotations

import fcntl
import json
import os
from pathlib import Path
import secrets
import shutil

ROOT = Path(__file__).resolve().parents[1]


class MapInUse(RuntimeError):
    """Another launcher holds the save directory's lock."""


def acquire_map_lock(directory: Path):
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    lock = (directory / 'launcher.lock').open('a')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        lock.close()
        raise MapInUse(f'Another launcher is using {directory}; stop it first') from None
    return lock


def map_info(directory: Path) -> dict:
    info = {'exists': (directory / 'postgres/PG_VERSION').is_file(), 'directory': str(directory)}
    if info['exists']:
        try:
            value = json.loads((directory / 'map.json').read_text())
            if type(value.get('seed')) is int:
                info['seed'] = value['seed']
        except (OSError, ValueError, AttributeError):
            pass
    return info


def record_map(directory: Path, seed: int):
    # Launch/display metadata; PostgreSQL validates the full manifest. Write
    # after gateway readiness, including when an upgrade replaced the old world.
    temporary = directory / 'map.tmp'
    temporary.write_text(json.dumps({'seed': seed}) + '\n')
    temporary.chmod(0o600)
    temporary.replace(directory / 'map.json')


def _removable_directory(directory: Path) -> Path:
    base = ROOT / '.cluster'
    requested = Path(os.path.abspath(directory))
    if requested == base or not requested.is_relative_to(base):
        raise RuntimeError('Map removal is limited to a private world inside this project’s .cluster folder')
    current = requested
    while current != ROOT:
        if current.is_symlink():
            raise RuntimeError('Map removal cannot follow a symlink')
        current = current.parent
    return requested


def remove_map(directory: Path) -> bool:
    directory = _removable_directory(directory)
    # Never unlink the lock itself: existing contenders must use the same inode.
    with acquire_map_lock(directory):
        pgdata = directory / 'postgres'
        if pgdata.is_symlink():
            raise RuntimeError('Map removal cannot follow a PostgreSQL symlink')
        if (pgdata / 'postmaster.pid').exists():
            raise RuntimeError('PostgreSQL is still using this map; stop its servers before removing it')
        if not pgdata.exists():
            (directory / 'map.json').unlink(missing_ok=True)
            return False
        if not (pgdata / 'PG_VERSION').is_file() or not (directory / 'database.json').is_file():
            raise RuntimeError('This directory is not a recognized private local map')
        # Detach the complete database atomically before the potentially slow
        # recursive cleanup. An interrupted removal cannot expose half a save.
        trash = directory / ('.removed-map-' + secrets.token_hex(8))
        pgdata.rename(trash)
        (directory / 'map.json').unlink(missing_ok=True)
        (directory / 'running.json').unlink(missing_ok=True)
        try:
            shutil.rmtree(trash)
        except OSError as error:
            raise RuntimeError(f'Map detached, but its files could not be cleared from {trash}: {error}') from error
        return True

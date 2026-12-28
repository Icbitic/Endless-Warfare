#!/usr/bin/env python3
"""Run the real gateway + simulation hosts against a private development PG."""
from __future__ import annotations
import argparse
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import socket
import subprocess
import tempfile
import time

from local_map import acquire_map_lock, map_info, record_map

ROOT = Path(__file__).resolve().parents[1]
PROTOCOL = json.loads((ROOT / "protocol/contracts.json").read_text())["version"]
GODOT_DEFAULT = Path.home() / 'Library/Application Support/Steam/steamapps/common/Godot Engine/Godot.app/Contents/MacOS/Godot'


class WorldBuildMismatch(RuntimeError):
    """Only the gateway's explicit manifest mismatch permits a local save reset."""


def godot() -> str:
    binary = os.environ.get('GODOT_BIN') or shutil.which('godot') or str(GODOT_DEFAULT)
    if not Path(binary).is_file():
        raise RuntimeError('Set GODOT_BIN to Godot 4.7.2')
    return binary


def pg_binary(name: str) -> str:
    config = os.environ.get('PG_CONFIG') or shutil.which('pg_config') or '/opt/homebrew/opt/postgresql@17/bin/pg_config'
    bindir = subprocess.check_output([config, '--bindir'], text=True).strip()
    return str(Path(bindir) / name)


def free_port() -> int:
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0))
        return s.getsockname()[1]


def private_json(path: Path, value):
    path.write_text(json.dumps(value, indent=2) + '\n')
    path.chmod(0o600)


class Cluster:
    def __init__(self, directory: Path, hosts=3, port=24567, workers=2, seed=12345, tls=False,
                 on_progress=None, cancelled=None, *, packaged_game=None, postgres_bin=None):
        self.directory = directory.resolve()
        self.host_count, self.port, self.workers, self.seed = hosts, port, workers, seed
        self.processes: dict[str, subprocess.Popen] = {}
        self.logs = []
        self.pg_started = False
        self.tls = tls
        self.tls_ca = None
        self.secret = ''
        self.dsn = ''
        self.configs = {}
        self.on_progress = on_progress or (lambda message: None)
        self.cancelled = cancelled or (lambda: False)
        self.packaged_game = packaged_game
        self.postgres_bin = postgres_bin
        self._lock = None
        self._region_exchange = None

    def _pg(self, name):
        return str(self.postgres_bin / name) if self.postgres_bin else pg_binary(name)

    def checkpoint(self, message=None):
        if self.cancelled():
            raise InterruptedError('Cluster startup cancelled')
        if message:
            self.on_progress(message)

    def start(self):
        self.directory.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.directory.chmod(0o700)
        self._lock = acquire_map_lock(self.directory)
        # Resolve the launch seed while holding the same lock as removal. A
        # stale editor or a second launcher cannot change a saved map's seed.
        self.seed = map_info(self.directory).get('seed', self.seed)
        self.checkpoint('Preparing private PostgreSQL')
        native = 'bin/endless_world.framework/endless_world' if os.uname().sysname == 'Darwin' else 'bin/libendless_world.so'
        if not self.packaged_game and not (ROOT / native).is_file():
            raise RuntimeError('Build the native core first: python3 tools/build_native.py')
        pgdata = self.directory / 'postgres'
        credentials = self.directory / 'database.json'
        if not credentials.exists():
            private_json(credentials, {'password': secrets.token_hex(32), 'port': free_port()})
        db = json.loads(credentials.read_text())
        self.pgport = db['port']
        self.dsn = f"host=127.0.0.1 port={self.pgport} user=endless password={db['password']} dbname=postgres connect_timeout=3"
        if not (pgdata / 'PG_VERSION').exists():
            password = self.directory / 'init.password'
            password.write_text(db['password'] + '\n')
            password.chmod(0o600)
            try:
                subprocess.run([self._pg('initdb'), '-D', str(pgdata), '-U', 'endless', '--pwfile', str(password), '--auth-host=scram-sha-256', '--auth-local=trust', '--encoding=UTF8', '--no-locale'], check=True, stdout=subprocess.DEVNULL)
            finally:
                password.unlink(missing_ok=True)
            with (pgdata / 'postgresql.conf').open('a') as f:
                f.write(f"\nlisten_addresses = '127.0.0.1'\nport = {self.pgport}\nunix_socket_directories = ''\nfsync = on\nfull_page_writes = on\nsynchronous_commit = on\n")
        if (pgdata / 'postmaster.pid').exists():
            raise RuntimeError(f'A PostgreSQL instance is already using {pgdata}; stop that cluster first')
        self.checkpoint('Starting PostgreSQL')
        subprocess.run([self._pg('pg_ctl'), '-D', str(pgdata), '-l', str(self.directory / 'postgres.log'), '-w', 'start'], check=True, stdout=subprocess.DEVNULL)
        self.pg_started = True
        secret_file = self.directory / 'cluster.secret'
        if not secret_file.exists():
            secret_file.write_text(secrets.token_hex(32))
            secret_file.chmod(0o600)
        self.secret = secret_file.read_text().strip()
        common = {'dsn': self.dsn, 'secret': self.secret, 'world': 'ocean', 'bind': '127.0.0.1', 'advertise': '127.0.0.1'}
        # Local processes in this launch can reuse the gateway's geography.
        # Never persist it inside a saved world or share across builds.
        try:
            self._region_exchange = tempfile.TemporaryDirectory(prefix='endless-regions-')
            common['region_exchange'] = self._region_exchange.name
        except OSError:
            pass  # The hosts can always generate their own regions.
        if self.tls:
            self.checkpoint('Preparing local TLS certificate')
            cert = self.directory / 'server.crt'
            key = self.directory / 'server.key'
            if not cert.exists() or not key.exists() or subprocess.run(
                    ['openssl', 'x509', '-checkend', '86400', '-noout', '-in', str(cert)],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
                subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', str(key), '-out', str(cert), '-days', '30', '-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost,IP:127.0.0.1'], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                key.chmod(0o600)
            self.tls_ca = cert
            common.update(tls_certificate=str(cert), tls_key=str(key), tls_ca=str(cert), tls_name='localhost')
        self.configs['control'] = dict(common, role='control', port=self.port, seed=self.seed, workers=1)
        env = dict(os.environ, PGHOST='127.0.0.1', PGPORT=str(self.pgport), PGUSER='endless',
                   PGPASSWORD=db['password'], PGDATABASE='postgres', PGCONNECT_TIMEOUT='3')
        try:
            self.start_process('control')
        except WorldBuildMismatch:
            if self.packaged_game:
                raise  # Only the development launcher may reset an incompatible map.
            self.checkpoint('Discarding incompatible local save and creating the current world')
            control = self.processes.pop('control')
            if control.poll() is None:
                control.terminate()
            try:
                control.wait(timeout=15)
            except subprocess.TimeoutExpired:
                control.kill()
                control.wait(timeout=5)
            # This launcher exclusively owns this private PostgreSQL instance.
            # Stop the only started server before atomically clearing its data.
            subprocess.run([self._pg('psql'), '-Xq', '--single-transaction', '-v', 'ON_ERROR_STOP=1',
                '-c', 'DROP SCHEMA public CASCADE; CREATE SCHEMA public'], env=env,
                stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, check=True)
            self.checkpoint()
            self.start_process('control')
        record_map(self.directory, self.seed)
        # A quick stop/restart must respect the same fencing as physical hosts.
        # Wait out old registrations rather than weakening their lease checks.
        previous = subprocess.check_output([self._pg('psql'), '-XAt', '-v', 'ON_ERROR_STOP=1', '-c',
            "SELECT COALESCE(EXTRACT(EPOCH FROM MAX(expires)-clock_timestamp()),0) FROM hosts WHERE world='ocean'"], env=env, text=True)
        remaining = max(0.0, float(previous.strip()))
        if remaining:
            self.checkpoint('Waiting for previous local host leases to expire')
            deadline = time.monotonic() + remaining + .1
            while time.monotonic() < deadline:
                self.checkpoint()
                time.sleep(.05)
        for i in range(self.host_count):
            name = f'host-{i+1}'
            # The standalone game runs one host with a two-thread Godot pool.
            self.configs[name] = dict(common, role='host', id=name, port=free_port(), workers=self.workers,
                generation_workers=2 if self.packaged_game else 1,
                control={'address': '127.0.0.1', 'port': self.port, 'tls': self.tls, 'tls_name': 'localhost'})
            self.start_process(name)
        private_json(self.directory / 'running.json', {'gateway': f'127.0.0.1:{self.port}', 'pids': {name: p.pid for name, p in self.processes.items()}, 'database_port': self.pgport})
        return self

    def start_process(self, name):
        self.checkpoint('Starting gateway' if name == 'control' else f'Starting {name}')
        path = self.directory / f'{name}.json'
        private_json(path, self.configs[name])
        logpath = self.directory / f'{name}.log'
        log = logpath.open('w')
        self.logs.append(log)
        command = [str(self.packaged_game)] if self.packaged_game else [godot(), '--path', str(ROOT)]
        command += ['--headless', '--log-file', str(self.directory / f'{name}-engine.log'), '--', '--server-config', str(path)]
        p = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT, cwd=self.directory if self.packaged_game else ROOT)
        self.processes[name] = p
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline:
            self.checkpoint()
            text = logpath.read_text()
            if name == 'control' and '\nWORLD_BUILD_MISMATCH\n' in text:
                raise WorldBuildMismatch('The local saved world uses a different build')
            if p.poll() is not None or 'SCRIPT ERROR:' in text or '\nERROR:' in text:
                raise RuntimeError(f'{name} failed:\n{text[-12000:]}')
            if 'CLUSTER_READY' in text:
                return
            time.sleep(.05)
        raise TimeoutError(f'{name} did not start:\n{logpath.read_text()[-12000:]}')

    def kill_host(self, name):
        self.processes[name].kill()
        self.processes[name].wait(timeout=10)

    def stop(self):
        if self._lock is None:
            return  # A failed competing launcher must never clean up the owner.
        for p in self.processes.values():
            if p.poll() is None:
                p.terminate()
        for p in self.processes.values():
            try:
                p.wait(timeout=15)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(timeout=5)
        for log in self.logs:
            log.close()
        try:
            if self.pg_started:
                subprocess.run([self._pg('pg_ctl'), '-D', str(self.directory / 'postgres'), '-m', 'fast', '-w', 'stop'], stdout=subprocess.DEVNULL, check=True)
                self.pg_started = False
        finally:
            (self.directory / 'running.json').unlink(missing_ok=True)
            self._lock.close()
            self._lock = None
            if self._region_exchange:
                self._region_exchange.cleanup()
                self._region_exchange = None

    def __enter__(self):
        try:
            return self.start()
        except BaseException:
            self.stop()
            raise

    def __exit__(self, *_):
        self.stop()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, default=ROOT / '.cluster/dev')
    parser.add_argument('--hosts', type=int, default=3)
    parser.add_argument('--workers', type=int, default=2)
    parser.add_argument('--port', type=int, default=24567)
    parser.add_argument('--client', action='store_true')
    parser.add_argument('--tls', action='store_true', help='Use verified TLS on gateway and inter-host links')
    args = parser.parse_args()
    if not 1 <= args.hosts <= 32 or not 1 <= args.workers <= 64:
        parser.error('hosts must be 1..32 and workers 1..64')
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    try:
        with Cluster(args.directory, args.hosts, args.port, args.workers, tls=args.tls) as cluster:
            print(f'Gateway 127.0.0.1:{cluster.port}; {args.hosts} simulation processes. Ctrl-C stops the cluster.', flush=True)
            if args.client:
                client_args = ['--tls-ca', str(cluster.tls_ca)] if cluster.tls_ca else []
                cluster.processes['client'] = subprocess.Popen([godot(), '--path', str(ROOT), '--', '--connect', f'127.0.0.1:{cluster.port}', *client_args], cwd=ROOT)
            while all(p.poll() is None for name, p in cluster.processes.items() if name != 'client'):
                time.sleep(.5)
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    main()

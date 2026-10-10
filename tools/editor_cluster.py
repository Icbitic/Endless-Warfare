#!/usr/bin/env python3
"""Nonblocking editor bridge. EOF on its private stdin stops all owned processes."""
from __future__ import annotations

import argparse
import contextlib
import fcntl
import json
import os
from pathlib import Path
import queue
import signal
import subprocess
import sys
import threading
import time

from cluster import Cluster, ROOT, godot, private_json
from local_map import map_info, remove_map


class EditorSupervisor:
    def __init__(self, args):
        self.args = args
        self.session = args.session.resolve()
        self.session.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.session.chmod(0o700)
        self.stopping = threading.Event()
        self.requests = queue.Queue(maxsize=32)
        self.cluster = None
        self.clients = {}
        self.client_logs = []
        self.phase = 'starting'
        self.detail = 'Preparing local servers'
        self.notice = ''
        self.build = None

    def read_requests(self):
        try:
            while not self.stopping.is_set():
                line = sys.stdin.readline(4097)
                if not line or len(line) > 4096:
                    break
                try:
                    request = json.loads(line)
                    if not isinstance(request, dict):
                        continue
                    if request.get('op') == 'stop':
                        break
                    self.requests.put_nowait(request)
                except (ValueError, queue.Full):
                    continue
        finally:
            self.stopping.set()

    def cancelled(self):
        # The pipe normally detects an editor crash; parent liveness is a fallback.
        try:
            os.kill(self.args.parent_pid, 0)
        except ProcessLookupError:
            self.stopping.set()
        except PermissionError:
            pass
        return self.stopping.is_set()

    def progress(self, message):
        self.detail = message
        print(message, flush=True)
        self.publish()

    def publish(self):
        services = []
        logs = {'Launcher': str(self.session / 'launcher.log')}
        client_args = ['--connect', f'127.0.0.1:{self.args.port}']
        if self.cluster:
            pgpid = 0
            pidfile = self.cluster.directory / 'postgres/postmaster.pid'
            if self.cluster.pg_started and pidfile.exists():
                pgpid = int(pidfile.read_text().splitlines()[0])
            services.append({'name': 'PostgreSQL', 'state': 'Ready' if pgpid else 'Stopped', 'pid': pgpid})
            logs['PostgreSQL'] = str(self.cluster.directory / 'postgres.log')
            for name in ['control'] + [f'host-{i+1}' for i in range(self.args.hosts)]:
                process = self.cluster.processes.get(name)
                state = 'Waiting' if process is None else ('Running' if process.poll() is None else f'Exited ({process.returncode})')
                label = 'Gateway' if name == 'control' else name.replace('host-', 'Host ')
                services.append({'name': label, 'state': state, 'pid': process.pid if process else 0})
                logs[label] = str(self.cluster.directory / f'{name}.log')
            if self.cluster.tls_ca:
                client_args += ['--tls-ca', str(self.cluster.tls_ca)]
        for number, process in self.clients.items():
            services.append({'name': f'Player {number}', 'state': 'Running' if process.poll() is None else 'Stopped', 'pid': process.pid})
            logs[f'Player {number}'] = str(self.session / f'client-{number}.log')
        if self.build:
            services.append({'name': 'Native build', 'state': 'Running' if self.build.poll() is None else f'Exited ({self.build.returncode})', 'pid': self.build.pid})
        value = {'phase': self.phase, 'detail': self.detail, 'notice': self.notice,
                 'services': services, 'logs': logs, 'client_args': client_args,
                 'clients': [n for n, p in self.clients.items() if p.poll() is None],
                 'map': map_info(self.args.directory)}
        temporary = self.session / 'status.tmp'
        private_json(temporary, value)
        temporary.replace(self.session / 'status.json')

    def launch_client(self):
        number = next((n for n in range(2, 9) if n not in self.clients or self.clients[n].poll() is not None), None)
        if number is None:
            self.notice = 'Eight test players are already running.'
            return
        arguments = ['--connect', f'127.0.0.1:{self.args.port}', '--identity-profile', f'editor-player-{number}']
        if self.cluster.tls_ca:
            arguments += ['--tls-ca', str(self.cluster.tls_ca)]
        log = (self.session / f'client-{number}.log').open('w')
        self.client_logs.append(log)
        command = [godot(), '--path', str(ROOT), '--resolution', '1100x700', '--log-file', str(self.session / f'client-{number}-engine.log')]
        if self.args.headless_clients:
            command.append('--headless')
        self.clients[number] = subprocess.Popen([*command, '--', *arguments], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
        self.notice = f'Opened Player {number}; its island and identity persist across runs.'

    def stop_clients(self):
        for process in self.clients.values():
            if process.poll() is None:
                process.terminate()
        for process in self.clients.values():
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=5)
        for log in self.client_logs:
            log.close()
        self.client_logs.clear()

    def run_cluster(self):
        self.cluster = Cluster(self.args.directory, self.args.hosts, self.args.port,
                               self.args.workers, seed=self.args.seed, tls=self.args.tls,
                               on_progress=self.progress, cancelled=self.cancelled)
        try:
            self.cluster.start()
            self.phase = 'ready'
            self.detail = f'Local servers ready at 127.0.0.1:{self.args.port}'
            self.progress(self.detail)
            while not self.cancelled():
                failed = [name for name, process in self.cluster.processes.items() if process.poll() is not None]
                if failed:
                    raise RuntimeError('Service exited: ' + ', '.join(failed) + '. Select its log below.')
                try:
                    request = self.requests.get(timeout=.25)
                    if request.get('op') == 'add_client':
                        self.launch_client()
                    elif request.get('op') == 'stop_clients':
                        self.stop_clients()
                        self.notice = 'Extra test clients stopped.'
                except queue.Empty:
                    pass
                self.publish()
        finally:
            self.phase = 'stopping'
            self.progress('Stopping clients and local servers; saved world stays on disk')
            self.stop_clients()
            self.cluster.stop()

    def run_remove_map(self):
        self.phase = 'removing'
        self.progress('Removing the saved local map')
        if self.cancelled():
            raise InterruptedError('Map removal cancelled')
        removed = remove_map(self.args.directory)
        self.phase = 'removed'
        self.detail = 'Local map removed. Choose a seed and run to create a new map.' if removed else 'No saved local map to remove.'
        self.notice = 'Player identities, certificates and logs are kept.'

    def run_build(self):
        self.phase = 'building'
        self.progress('Building C++ extension and running native checks')
        lockpath = ROOT / '.cluster/native-build.lock'
        lockpath.parent.mkdir(parents=True, exist_ok=True)
        with lockpath.open('a') as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise RuntimeError('Another native build is already running') from None
            self.build = subprocess.Popen([sys.executable, str(ROOT / 'tools/build_native.py'), '--skip-import'],
                                          cwd=ROOT, stdout=sys.stdout, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                while self.build.poll() is None:
                    if self.cancelled():
                        raise InterruptedError('Native build cancelled')
                    self.publish()
                    time.sleep(.25)
                if self.build.returncode:
                    raise RuntimeError(f'Native build failed (exit {self.build.returncode}); see Launcher log')
            finally:
                if self.build.poll() is None:
                    os.killpg(self.build.pid, signal.SIGTERM)
                    try:
                        self.build.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(self.build.pid, signal.SIGKILL)
                        self.build.wait(timeout=5)
        self.phase = 'built'
        self.detail = 'Native build passed. New clients use it; restart Godot to reload native code in the editor.'

    def run(self):
        threading.Thread(target=self.read_requests, daemon=True).start()
        for signum in [signal.SIGTERM, signal.SIGINT]:
            signal.signal(signum, lambda *_: self.stopping.set())
        with (self.session / 'launcher.log').open('w', buffering=1) as log:
            with contextlib.redirect_stdout(log), contextlib.redirect_stderr(log):
                try:
                    if self.args.mode == 'build':
                        self.run_build()
                    elif self.args.mode == 'remove_map':
                        self.run_remove_map()
                    else:
                        self.run_cluster()
                        self.phase = 'stopped'
                        self.detail = 'Servers stopped. The local world is saved.'
                except InterruptedError:
                    self.phase = 'stopped'
                    self.detail = 'Stopped.'
                except Exception as error:
                    self.phase = 'failed'
                    self.detail = str(error)
                    print(self.detail, flush=True)
                finally:
                    self.publish()
        return 1 if self.phase == 'failed' else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['cluster', 'build', 'remove_map'])
    parser.add_argument('--directory', type=Path, required=True)
    parser.add_argument('--session', type=Path, required=True)
    parser.add_argument('--parent-pid', type=int, required=True)
    parser.add_argument('--godot', required=True)
    parser.add_argument('--hosts', type=int, default=3)
    parser.add_argument('--workers', type=int, default=2)
    parser.add_argument('--port', type=int, default=24567)
    parser.add_argument('--seed', type=int, default=12345, help='Seed for a new map; an existing map retains its seed')
    parser.add_argument('--tls', action='store_true')
    parser.add_argument('--headless-clients', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not 1 <= args.hosts <= 32 or not 1 <= args.workers <= 64 or not 1024 <= args.port <= 65535 or not 0 <= args.seed <= 2147483647:
        parser.error('Invalid hosts, workers, port or seed')
    os.environ['GODOT_BIN'] = args.godot
    # Finder/Steam-launched macOS editors often have only /usr/bin:/bin in PATH.
    os.environ['PATH'] = os.pathsep.join([str(Path(sys.executable).parent), '/opt/homebrew/bin', '/usr/local/bin', os.environ.get('PATH', '')])
    return EditorSupervisor(args).run()


if __name__ == '__main__':
    sys.exit(main())

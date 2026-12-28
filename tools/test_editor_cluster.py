#!/usr/bin/env python3
"""Real editor supervisor: TLS clients, conflicting launchers and pipe cleanup."""
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import time

from cluster import PROTOCOL, ROOT, free_port, godot, pg_binary
from test_cluster import Peer, check


class Bridge:
    def __init__(self, directory, port, hosts=2, label='run', mode='cluster', seed=12345):
        self.directory = directory
        self.session = directory / ('test-' + label + '-' + secrets.token_hex(4))
        self.process = subprocess.Popen([sys.executable, str(ROOT / 'tools/editor_cluster.py'), mode,
            '--directory', str(directory), '--session', str(self.session), '--parent-pid', str(os.getpid()),
            '--godot', godot(), '--hosts', str(hosts), '--port', str(port), '--seed', str(seed), '--tls', '--headless-clients'],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)

    def status(self):
        path = self.session / 'status.json'
        return json.loads(path.read_text()) if path.exists() else {}

    def wait(self, predicate, timeout=90):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            status = self.status()
            if predicate(status):
                return status
            if self.process.poll() is not None:
                raise AssertionError(f'Supervisor exited: {status}; {self.process.stderr.read()}')
            time.sleep(.1)
        raise AssertionError('Timed out: ' + str(self.status()))

    def send(self, operation):
        self.process.stdin.write(json.dumps({'op': operation}) + '\n')
        self.process.stdin.flush()

    def close(self, eof=False):
        if self.process.poll() is None:
            if not eof:
                self.send('stop')
            self.process.stdin.close()
            self.process.wait(timeout=45)
        return self.status()


def not_running(pid):
    try:
        os.kill(pid, 0)
        return False
    except ProcessLookupError:
        return True


def sql(directory, statement):
    credentials = json.loads((directory / 'database.json').read_text())
    env = dict(os.environ, PGHOST='127.0.0.1', PGPORT=str(credentials['port']), PGUSER='endless',
               PGPASSWORD=credentials['password'], PGDATABASE='postgres', PGCONNECT_TIMEOUT='3')
    return subprocess.check_output([pg_binary('psql'), '-XAt', '-v', 'ON_ERROR_STOP=1', '-c', statement],
                                   env=env, text=True).strip()


def main():
    directory = ROOT / '.cluster' / ('editor-supervisor-test-' + secrets.token_hex(4))
    port = free_port()
    owner = Bridge(directory, port)
    try:
        ready = owner.wait(lambda s: s.get('phase') == 'ready')
        owned_pids = [s['pid'] for s in ready['services']]
        check(len(owned_pids) == 4, 'editor supervisor starts PostgreSQL, gateway and two hosts over TLS')
        competitor = Bridge(directory, free_port(), label='competitor')
        try:
            failed = competitor.wait(lambda s: s.get('phase') == 'failed')
            competitor.process.wait(timeout=15)
            check('Another launcher' in failed['detail'] and (directory / 'running.json').exists(), 'a competing editor cannot overwrite or stop the owner')
        finally:
            competitor.close()
        remover = Bridge(directory, free_port(), label='active-removal', mode='remove_map')
        try:
            failed = remover.wait(lambda s: s.get('phase') == 'failed')
            remover.process.wait(timeout=15)
            check('Another launcher' in failed['detail'] and all(not not_running(pid) for pid in owned_pids), 'map removal cannot interrupt an active cluster')
        finally:
            remover.close()
        owner.send('add_client')
        owner.send('add_client')
        clients = owner.wait(lambda s: len(s.get('clients', [])) == 2)
        check(clients['clients'] == [2, 3], 'extra clients use separate stable player profiles')
        # Godot resolves the project's custom user:// directory under the OS data path.
        if sys.platform == 'darwin':
            data = Path.home() / 'Library/Application Support'
        elif sys.platform == 'win32':
            data = Path(os.environ['APPDATA'])
        else:
            data = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share')
        identities = data / '.endlesswarfare' / 'identities'
        homes = []
        for number in [2, 3]:
            token_path = identities / f'editor-player-{number}.identity'
            deadline = time.monotonic() + 45
            while time.monotonic() < deadline and not token_path.exists():
                time.sleep(.1)
            token = token_path.read_text().strip()
            peer = Peer(port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': token}, ca=directory / 'server.crt')
            homes.append(peer.welcome['home'])
            peer.close()
        check(homes[0]['island'] != homes[1]['island'], 'real test players receive different permanent islands')
        admin = Peer(port, {'type': 'admin', 'secret': (directory / 'cluster.secret').read_text().strip()}, ca=directory / 'server.crt')
        admin.admin('spawn_entity', entity='removed-map-marker', position=homes[1]['center'], inventory={'wood': 3})
        admin.close()
        check(sql(directory, 'SELECT count(*) FROM entities') == '1', 'saved map includes durable simulation state before removal')
        client_pids = [s['pid'] for s in clients['services'] if s['name'].startswith('Player')]
        owner.send('stop_clients')
        owner.wait(lambda s: s.get('phase') == 'ready' and not s.get('clients'))
        check(all(not_running(pid) for pid in client_pids) and all(not not_running(pid) for pid in owned_pids), 'stopping test clients keeps all servers alive for iteration')
        stopped = owner.close(eof=True)
        check(stopped['phase'] == 'stopped' and all(not_running(pid) for pid in owned_pids), 'editor pipe EOF cleans up every server and PostgreSQL')
        check((directory / 'postgres/PG_VERSION').exists() and not (directory / 'running.json').exists(), 'shutdown preserves the world and removes live state')
    finally:
        owner.close()
    restarted = Bridge(directory, port, label='restart', seed=42)
    try:
        restarted.wait(lambda s: s.get('phase') == 'ready')
        peer = Peer(port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': token}, ca=directory / 'server.crt')
        check(peer.welcome['home'] == homes[1], 'immediate restart respects leases and preserves test-player claims')
        check(restarted.status()['map']['seed'] == 12345 and peer.welcome['manifest']['seed'] == 12345, 'restarting an existing map keeps its seed even if a stale UI requests another')
        peer.close()
        os.kill(next(s['pid'] for s in restarted.status()['services'] if s['name'] == 'Host 1'), 9)
        failed = restarted.wait(lambda s: s.get('phase') == 'failed')
        restarted.process.wait(timeout=30)
        check('Service exited' in failed['detail'] and not (directory / 'running.json').exists(), 'unexpected service failure is reported and remaining processes are cleaned up')
    finally:
        restarted.close()
    with socket.socket() as occupied:
        occupied.bind(('127.0.0.1', 0))
        occupied.listen()
        bad = Bridge(directory, occupied.getsockname()[1], label='occupied')
        try:
            failed = bad.wait(lambda s: s.get('phase') == 'failed')
            bad.process.wait(timeout=30)
            check('failed' in failed['detail'] and not (directory / 'running.json').exists(), 'occupied gateway port reports a useful failure without leaving PostgreSQL running')
        finally:
            bad.close()
    cancelled = Bridge(directory, free_port(), label='cancel')
    cancelled.close(eof=True)
    check(cancelled.status()['phase'] == 'stopped', 'closing the editor during startup cancels safely')
    preserved = {name: (directory / name).read_bytes() for name in ['cluster.secret', 'server.crt', 'database.json']}
    remover = Bridge(directory, free_port(), label='removal', mode='remove_map')
    try:
        removed = remover.wait(lambda s: s.get('phase') in ['removed', 'failed'])
        remover.process.wait(timeout=15)
        check(removed['phase'] == 'removed' and not removed['map']['exists'] and not (directory / 'postgres').exists(), 'confirmed removal deletes the complete stopped map')
        check(all((directory / name).read_bytes() == value for name, value in preserved.items()) and (owner.session / 'launcher.log').exists(), 'removal keeps local credentials, certificates and prior logs')
        check(token_path.read_text().strip() == token, 'map removal keeps the player identity outside the save')
    finally:
        remover.close()
    fresh = Bridge(directory, port, label='fresh', seed=777)
    try:
        ready = fresh.wait(lambda s: s.get('phase') == 'ready')
        check(ready['map']['seed'] == 777 and sql(directory, "SELECT manifest->>'seed' FROM worlds WHERE id='ocean'") == '777', 'next start generates a fresh world using the chosen seed')
        check(sql(directory, 'SELECT count(*) FROM players') == '0' and sql(directory, 'SELECT count(*) FROM entities') == '0', 'removed claims and entities cannot reappear in the new world')
    finally:
        fresh.close()
    print('EDITOR_CLUSTER_RESULT: PASS', flush=True)


if __name__ == '__main__':
    main()

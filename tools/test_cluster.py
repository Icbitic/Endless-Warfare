#!/usr/bin/env python3
"""Process-level cluster tests; sockets, PostgreSQL, native actors and real terrain."""
from __future__ import annotations
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import nullcontext
import json
import os
from pathlib import Path
import secrets
import socket
import ssl
import struct
import subprocess
import tempfile
import time

import macos_render
from cluster import PROTOCOL, Cluster, ROOT, free_port, godot, pg_binary


class Peer:
    def __init__(self, port, hello, host='127.0.0.1', ca=None):
        self.socket = socket.create_connection((host, port), 10)
        if ca:
            self.socket = ssl.create_default_context(cafile=str(ca)).wrap_socket(self.socket, server_hostname=host)
        self.socket.settimeout(60)
        self.events = []
        self.send(hello)
        self.welcome = self.until(lambda m: m.get('type') in ('welcome', 'authenticated', 'rejected'))
        if self.welcome['type'] == 'rejected':
            raise RuntimeError(self.welcome)

    def send(self, value):
        body = json.dumps(value, separators=(',', ':')).encode()
        self.socket.sendall(struct.pack('!I', len(body)) + body)

    def read(self):
        def exact(n):
            result = b''
            while len(result) < n:
                part = self.socket.recv(n - len(result))
                if not part:
                    raise ConnectionError('Peer closed')
                result += part
            return result
        size, = struct.unpack('!I', exact(4))
        if size > 1024 * 1024:
            raise ValueError('Oversized frame')
        return json.loads(exact(size))

    def until(self, predicate):
        for _ in range(1024):
            m = self.read()
            if predicate(m):
                return m
            self.events.append(m)
        raise AssertionError('Too many unrelated messages')

    def request(self, value):
        value = dict(value)
        value.setdefault('id', secrets.token_hex(16))
        self.send(value)
        return self.until(lambda m: m.get('type') == 'result' and m.get('id') == value['id'])

    def admin(self, op, **fields):
        result = self.request(dict(type='admin', op=op, **fields))
        if not result.get('ok'):
            raise AssertionError(result)
        return result['value']

    def close(self):
        self.socket.close()


def check(condition, message):
    if not condition:
        raise AssertionError(message)
    print('PASS:', message, flush=True)


def database_outage(cluster, a, b, admin, domain, command):
    version = admin.admin('snapshot', domain=domain)['version']
    hosts = {name: cluster.processes[name] for name in cluster.configs if name.startswith('host-')}
    data = str(cluster.directory / 'postgres')
    # Immediate shutdown exercises crash recovery, broken pooled connections,
    # and expiry of the actors' actual PostgreSQL leases.
    subprocess.run([pg_binary('pg_ctl'), '-D', data, '-m', 'immediate', '-w', 'stop'],
                   check=True, stdout=subprocess.DEVNULL)
    cluster.pg_started = False
    stopped = time.monotonic()
    try:
        result = a.request({'type': 'command', 'id': 'database-outage', 'command': command})
        check(not result.get('ok') and result.get('code') == 'unavailable' and result.get('retryable'),
              'database outage returns a retryable failure rather than acknowledging a write')
        b.send({'type': 'ping'})
        b.until(lambda m: m.get('type') == 'pong')
        check(True, 'gateway remains responsive while PostgreSQL is offline')
        deadline = stopped + 9
        while time.monotonic() < deadline:
            time.sleep(.05)
        check(all(process.poll() is not None for process in hosts.values()),
              'simulation hosts stop when they cannot renew their ownership leases')
    finally:
        subprocess.run([pg_binary('pg_ctl'), '-D', data, '-l', str(cluster.directory / 'postgres.log'),
                        '-w', 'start'], check=True, stdout=subprocess.DEVNULL)
        cluster.pg_started = True
    for host in hosts:
        cluster.start_process(host)
    recovered = admin.admin('snapshot', domain=domain)
    check(recovered['version'] == version,
          'database crash recovery preserves committed state and omits the failed command')
    retried = a.request({'type': 'command', 'id': 'database-outage', 'command': command})
    duplicate = a.request({'type': 'command', 'id': 'database-outage', 'command': command})
    check(retried.get('ok') and duplicate.get('ok') and
          admin.admin('snapshot', domain=domain)['version'] == version + 1,
          'the failed command retries exactly once after database and host recovery')


def exercise(cluster, visual=False, fps=None):
    admin = Peer(cluster.port, {'type': 'admin', 'secret': cluster.secret}, ca=cluster.tls_ca)
    tokens = [secrets.token_hex(32), secrets.token_hex(32)]
    with ThreadPoolExecutor(max_workers=1) as joining:
        first = joining.submit(Peer, cluster.port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': tokens[0]}, ca=cluster.tls_ca)
        time.sleep(.1)
        started = time.monotonic()
        admin.admin('metrics')
        check(time.monotonic() - started < 2, 'gateway responds while player island geography is discovered')
        a = first.result(timeout=60)
    b = Peer(cluster.port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': tokens[1]}, ca=cluster.tls_ca)
    homes = [a.welcome['home'], b.welcome['home']]
    for home in homes:
        home['center'] = [int(x) for x in home['center']]
    check(homes[0]['island'] != homes[1]['island'], 'two players receive different permanent home islands')
    domain_a, domain_b = ['island:' + h['island'] for h in homes]
    pa = admin.admin('ensure', domain=domain_a)
    pb = admin.admin('ensure', domain=domain_b)
    check(pa['host'] != pb['host'], 'island domains run on separate host processes')
    pos = homes[0]['center']
    coords = [pos[0] // 32, pos[1] // 32]
    started = time.monotonic()
    a.send({'type': 'chunk', 'id': 'chunk:initial', 'coords': coords})
    b.send({'type': 'ping'})
    b.until(lambda m: m.get('type') == 'pong')
    check(time.monotonic() - started < 2.0, 'gateway responds while cold domain geography is planned')
    chunk = a.until(lambda m: m.get('type') == 'chunk')
    check(chunk['domain'] == domain_a and chunk['chunk']['size'] > 4096, f'authoritative native terrain streamed in {time.monotonic()-started:.2f}s')
    metrics = admin.admin('metrics')
    check(all(h['generation']['peak'] <= h['generation']['capacity'] and 'database_queue_age' in h and all('packed_bytes' in c for c in h['caches'].values()) for h in metrics.values()), 'shared generation admission, latency and cache memory are observable')
    check(len(metrics) == 3 and all(v['simulation_workers'] == 2 for v in metrics.values()), 'worker budgets and actor residency are observable per host')
    cluster.configs['gateway-2'] = dict(cluster.configs['control'], port=free_port())
    cluster.start_process('gateway-2')
    observer = Peer(cluster.configs['gateway-2']['port'], {'type': 'hello', 'protocol': PROTOCOL, 'credential': tokens[1]}, ca=cluster.tls_ca)
    observer.send({'type': 'chunk', 'id': 'chunk:initial', 'coords': coords})
    observed = observer.until(lambda m: m.get('type') == 'chunk')
    page = {'type': 'map_page', 'step': 1, 'coords': [n // 128 for n in pos]}
    baseline = a.request(page)['value']
    check(observer.request(page)['value'] == baseline, 'two gateways deliver identical geography')
    check(not b.request(dict(page, step=3))['ok'] and not b.request(dict(page, coords=[0,999999]))['ok'],
          'unknown scales and out of band pages are rejected')
    command = {'type': 'place_tile', 'position': pos, 'tile': 5}
    result = a.request({'type': 'command', 'id': 'persistent-command', 'command': command})
    check(result.get('ok'), f'owner construction committed: {result.get("error", "ok")}')
    event = observer.until(lambda m: m.get('type') == 'event' and m.get('domain') == domain_a and m.get('version', 0) > observed['version'])
    check(event['version'] == observed['version'] + 1 and event['payload'].get('changes') == result['value']['changes'],
          'second gateway delivers the committed delta without a chunk reload')
    check(observer.request(page)['value'] == baseline, 'an edit does not invalidate immutable regional geography')
    observer.close()
    version = admin.admin('snapshot', domain=domain_a)['version']
    duplicate = a.request({'type': 'command', 'id': 'persistent-command', 'command': command})
    check(duplicate.get('ok') and admin.admin('snapshot', domain=domain_a)['version'] == version, 'repeated command ID commits only once')
    denied = b.request({'type': 'command', 'command': command})
    check(not denied.get('ok') and denied.get('code') == 'forbidden', 'another player cannot modify the claimed island')
    # Spatial maps read durable edits independently of chunk subscriptions and hosts.
    map_bounds = [pos[0]-16,pos[1]-16,32,32]
    summary = a.request({'type':'map_summary','bounds':map_bounds})
    check(summary.get('ok') and [pos[0],pos[1],2,5] in summary['value']['records'],
          'live client receives authoritative map construction outside terrain subscriptions')
    time.sleep(.06)
    unchanged = a.request({'type':'map_summary','bounds':map_bounds,'known_revision':summary['value']['revision']})
    check(unchanged.get('ok') and unchanged['value'].get('not_modified'),
          'unchanged map summaries use revision validation without resending records')
    denied = a.request({'type': 'command', 'command': {'type': 'place_tile', 'position': pos, 'tile': 0}})
    check(not denied.get('ok'), 'ordinary commands cannot alter fixed geographic ownership')
    invalid = a.request({'type': 'command', 'command': {'type': 'place_tile', 'position': [1e20, 0], 'tile': 5}})
    check(not invalid.get('ok'), 'out-of-bounds commands rejected before allocation')
    admin.admin('spawn_entity', entity='test-cargo', position=pos, inventory={'wood': 17, 'stone': 4})
    admin.admin('transfer_entity', id='cargo-transfer', source=domain_a, entity='test-cargo', position=homes[1]['center'])
    source = admin.admin('snapshot', domain=domain_a)['state']
    destination = admin.admin('snapshot', domain=domain_b)['state']
    check('test-cargo' not in source['entities'] and destination['entities']['test-cargo']['inventory'] == {'wood': 17, 'stone': 4} and not destination['entities']['test-cargo']['frozen'], 'cross-host transfer preserves cargo with one active owner')
    admin.admin('transfer_entity', id='cargo-transfer', source=domain_a, entity='test-cargo', position=homes[1]['center'])
    check('test-cargo' in admin.admin('snapshot', domain=domain_b)['state']['entities'], 'transfer retry is idempotent')
    old = admin.admin('ensure', domain=domain_a)
    target = next(h['id'] for h in admin.admin('status')['hosts'] if h['id'] != old['host'])
    migrated = admin.admin('migrate', domain=domain_a, destination_host=target)
    after = admin.admin('snapshot', domain=domain_a)
    check(migrated['epoch'] > old['epoch'] and after['state']['edits'][f'{pos[0]}:{pos[1]}:2'] == 5, 'whole-domain migration retains edits and advances ownership epoch')
    # A trusted stale host request must still be rejected by PostgreSQL fencing.
    stale = Peer(int(old['endpoint']['port']), {'type': 'internal', 'secret': cluster.secret}, ca=cluster.tls_ca)
    stale.send({'type': 'rpc', 'id': 'stale', 'request': {'domain': domain_a, 'epoch': old['epoch'], 'action': 'snapshot'}})
    rejected = stale.until(lambda m: m.get('id') == 'stale')
    check(not rejected.get('ok') and rejected.get('code') == 'fenced', 'stale actor ownership is fenced after migration')
    stale.close()
    # Kill the actual owner without shutdown; recover after its DB lease expires.
    owner = admin.admin('ensure', domain=domain_a)['host']
    admin.admin('spawn_entity', entity='recover-cargo', position=pos, inventory={'food': 9})
    prepared = admin.admin('transfer_entity', id='prepared-transfer', source=domain_a, entity='recover-cargo', position=homes[1]['center'], prepare_only=True)
    check(prepared['status'] == 'prepared', 'transfer intent is durably prepared before activation')
    cluster.kill_host(owner)
    time.sleep(8.5)
    recovered = admin.admin('ensure', domain=domain_a)
    check(recovered['host'] != owner and admin.admin('snapshot', domain=domain_a)['state']['edits'][f'{pos[0]}:{pos[1]}:2'] == 5, 'abrupt host failure recovers durable domain state on another process')
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        state = admin.admin('snapshot', domain=domain_b)['state']
        if 'recover-cargo' in state['entities']:
            break
        time.sleep(.25)
    check(state['entities'].get('recover-cargo', {}).get('inventory') == {'food': 9}, 'prepared transfer completes through recovery without losing cargo')
    a.close()
    a = Peer(cluster.port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': tokens[0]}, ca=cluster.tls_ca)
    check(a.welcome['home'] == homes[0], 'reconnection preserves the player claim')
    replay = a.request({'type': 'command', 'id': 'persistent-command', 'command': command})
    check(replay.get('ok'), 'command replay remains deduplicated after migration and host failure')
    cluster.start_process(owner)
    check(sum(h['live'] for h in admin.admin('status')['hosts']) == 3, 'a restarted simulation process registers a fresh boot identity')
    database_outage(cluster, a, b, admin, domain_a, command)
    # Gateway restart drops connections; clients reconnect without world rollback.
    for peer in (a, b, admin):
        peer.close()
    cluster.processes['control'].terminate()
    cluster.processes['control'].wait(timeout=15)
    cluster.start_process('control')
    a = Peer(cluster.port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': tokens[0]}, ca=cluster.tls_ca)
    admin = Peer(cluster.port, {'type': 'admin', 'secret': cluster.secret}, ca=cluster.tls_ca)
    check(a.welcome['home'] == homes[0] and admin.admin('snapshot', domain=domain_a)['state']['edits'][f'{pos[0]}:{pos[1]}:2'] == 5, 'gateway restart retains claims and committed construction')
    a.close()
    admin.close()
    client_args = [godot(), '--path', str(ROOT), '--minimized' if visual else '--headless']
    if fps is not None:
        client_args += ['--max-fps', str(fps), '--disable-vsync']
    client_args += ['--resolution', '1280x800', '--script', 'tests/cluster_client_test.gd', '--', str(cluster.port), str(cluster.tls_ca or ''), str(cluster.directory / 'client.png')]
    if visual and macos_render.is_bundle(client_args[0]):
        client = macos_render.run(ROOT, client_args, 180)
    else:
        client = subprocess.run(client_args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=180)
    (cluster.directory / 'client.log').write_text(client.stdout)
    check(client.returncode == 0 and 'CLIENT_RESULT: PASS' in client.stdout and 'SCRIPT ERROR:' not in client.stdout and '\nERROR:' not in client.stdout, 'production Godot client streams, edits, evicts, and reconnects: '+client.stdout[-3000:])
    # Unit + native worker stress uses this actual PostgreSQL instance.
    env = dict(os.environ, EW_TEST_DSN=cluster.dsn)
    subprocess.run(['cargo', 'test', '--locked', '-p', 'ew-server', '--', '--test-threads=1'], cwd=ROOT, env=env, check=True)
    print('CLUSTER_RESULT: PASS', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path)
    parser.add_argument('--tls', action='store_true')
    parser.add_argument('--visual', action='store_true')
    parser.add_argument('--fps', type=int, help='disable vsync and set the visual client frame limit')
    args = parser.parse_args()
    if args.fps is not None and (not args.visual or args.fps <= 0):
        parser.error('--fps needs --visual and a positive frame limit')
    # Only an explicitly supplied database should outlive the test.
    storage = nullcontext(args.directory) if args.directory else tempfile.TemporaryDirectory(prefix='EW-cluster-')
    with storage as directory:
        with Cluster(Path(directory), 3, free_port(), workers=2, tls=args.tls) as cluster:
            exercise(cluster, args.visual, args.fps)


if __name__ == '__main__':
    main()

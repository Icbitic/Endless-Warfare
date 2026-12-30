#!/usr/bin/env python3
"""Check non-destructive upgrades against real PostgreSQL and gateway processes."""
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile

from unittest.mock import patch

from cluster import PROTOCOL, Cluster, WorldBuildMismatch, free_port, pg_binary
from test_cluster import Peer, check


def sql(cluster, statement):
    credentials = json.loads((cluster.directory / 'database.json').read_text())
    env = dict(os.environ, PGHOST='127.0.0.1', PGPORT=str(cluster.pgport), PGUSER='endless',
               PGPASSWORD=credentials['password'], PGDATABASE='postgres', PGCONNECT_TIMEOUT='3')
    return subprocess.check_output([pg_binary('psql'), '-XAt', '-v', 'ON_ERROR_STOP=1', '-c', statement],
                                   env=env, text=True).strip()


def main():
    for generation, protocol, binary in [(56, 8, 'EW_PRIOR_SERVER_BIN'), (57, 9, 'EW_PORT_SERVER_BIN'),
                                         (58, 10, 'EW_REGIONAL_SERVER_BIN'), (59, 11, 'EW_SETTLED_SERVER_BIN')]:
        with tempfile.TemporaryDirectory(prefix='EW-upgrade-') as directory:
            check_upgrade(Path(directory), generation, protocol, os.environ.get(binary))
    print('CLUSTER_UPGRADE_RESULT: PASS', flush=True)


def check_upgrade(directory, generation, protocol, previous):
    credential = secrets.token_hex(32)
    hello = {'type': 'hello', 'protocol': PROTOCOL, 'credential': credential}
    launch = {'EW_SERVER_BIN': previous} if previous else {}
    with patch.dict(os.environ, launch), Cluster(directory, hosts=1, port=free_port()) as cluster:
        peer = Peer(cluster.port, dict(hello, protocol=protocol) if previous else hello)
        home = peer.welcome['home']
        center = [int(x) for x in home['center']]
        profile = peer.welcome['manifest']['profile']
        domain = 'island:' + home['island']
        command = {'type': 'command', 'id': 'upgrade-floor',
                   'command': {'type': 'place_tile', 'position': center, 'tile': 5}}
        check(peer.request(command)['ok'], 'floor committed in previous world')
        peer.close()
        admin = Peer(cluster.port, {'type': 'admin', 'secret': cluster.secret})
        admin.admin('spawn_entity', entity='old-save-marker', position=center, inventory={'wood': 3})
        admin.admin('ensure', domain='island:0:0/2')
        admin.close()
        if previous:
            check(peer.welcome['manifest']['generator'] == generation, 'using previous executable')
        else:
            # CI builds just the current release. 58 already used today's schema.
            old = json.dumps(dict(generator=generation, protocol=protocol))
            sql(cluster, f"UPDATE worlds SET manifest=manifest || '{old}'::jsonb WHERE id='ocean'")
            if generation < 58:
                sql(cluster, 'DROP TABLE original_islands' if generation == 56 else
                    'ALTER TABLE original_islands DROP COLUMN generator')
    with Cluster(directory, hosts=1, port=free_port()) as cluster:
        peer = Peer(cluster.port, hello)
        check(peer.welcome['home'] == home, 'upgrade resumes the same island claim')
        check(peer.welcome['manifest']['profile'] == profile, 'preserves the entire generation profile')
        check(peer.welcome['manifest']['generator'] == 60, 'upgrade published once')
        check(peer.welcome['manifest']['protocol'] == PROTOCOL, 'atlas payload version upgraded')
        pinned = set(sql(cluster, "SELECT island FROM original_islands WHERE world='ocean'").splitlines())
        check({home['island'], '0:0/2'} <= pinned, 'both claimed and simulated islands are pinned')
        check(sql(cluster, 'SELECT DISTINCT generator FROM original_islands') == str(generation),
              'pins retain their source generation')
        admin = Peer(cluster.port, {'type': 'admin', 'secret': cluster.secret})
        before = admin.admin('snapshot', domain=domain)
        state = before['state']
        check(state['edits'][f'{center[0]}:{center[1]}:2'] == 5, 'floor survived')
        check(state['entities']['old-save-marker']['inventory'] == {'wood': 3}, 'inventory survived')
        check(peer.request(command)['ok'] and admin.admin('snapshot', domain=domain)['version'] == before['version'],
              'command receipts remain idempotent after upgrade')
        admin.close()
        peer.close()
        second = Peer(cluster.port, dict(hello, credential=secrets.token_hex(32)))
        check(second.welcome['home']['island'] not in pinned, 'new island uses regional generation')
        second.close()
    # Ordinary startup failures must not be interpreted as permission to erase.
    with socket.socket() as occupied:
        occupied.bind(('127.0.0.1', 0))
        occupied.listen()
        try:
            with Cluster(directory, hosts=1, port=occupied.getsockname()[1]):
                raise AssertionError('Expected the occupied gateway port to fail')
        except RuntimeError as error:
            check('bind' in str(error).lower(), 'ordinary bind failure is reported without a save reset')
    with Cluster(directory, hosts=1, port=free_port()) as cluster:
        check(sql(cluster, 'SELECT count(*) FROM players') == '2', 'compatible restarts retain both claims')
        check(pinned == set(sql(cluster, 'SELECT island FROM original_islands').splitlines()),
              'restart does not revert a new claim to a previous generator')
        sql(cluster, 'UPDATE storage_version SET version=version-1')
    try:
        with Cluster(directory, hosts=1, port=free_port()):
            raise AssertionError('Expected unsupported schema to fail closed')
    except WorldBuildMismatch:
        check((directory / 'postgres/PG_VERSION').is_file(), 'unrecognized storage kept intact')
    print(f'Preserved generation {generation} through upgrade and restart', flush=True)


if __name__ == '__main__':
    main()

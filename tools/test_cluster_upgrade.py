#!/usr/bin/env python3
"""Check local save replacement against real PostgreSQL and gateway processes."""
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile

from cluster import PROTOCOL, Cluster, free_port, pg_binary
from test_cluster import Peer, check


def sql(cluster, statement):
    credentials = json.loads((cluster.directory / 'database.json').read_text())
    env = dict(os.environ, PGHOST='127.0.0.1', PGPORT=str(cluster.pgport), PGUSER='endless',
               PGPASSWORD=credentials['password'], PGDATABASE='postgres', PGCONNECT_TIMEOUT='3')
    return subprocess.check_output([pg_binary('psql'), '-XAt', '-v', 'ON_ERROR_STOP=1', '-c', statement],
                                   env=env, text=True).strip()


def main():
    with tempfile.TemporaryDirectory(prefix='EW-upgrade-') as directory:
        check_upgrade(Path(directory))


def check_upgrade(directory):
    credential = secrets.token_hex(32)
    progress = []
    with Cluster(directory, hosts=1, port=free_port(), on_progress=progress.append) as cluster:
        peer = Peer(cluster.port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': credential})
        home = peer.welcome['home']
        profile = peer.welcome['manifest']['profile']
        check('ocean_coast_complexity' in profile, 'new worlds declare their coast parameters')
        current_version = peer.welcome['manifest']['generator']
        peer.close()
        admin = Peer(cluster.port, {'type': 'admin', 'secret': cluster.secret})
        admin.admin('spawn_entity', entity='old-save-marker', position=home['center'], inventory={'wood': 3})
        admin.close()
        check(sql(cluster, "SELECT count(*) FROM players WHERE world='ocean'") == '1', 'fixture has a durable player claim')
    with Cluster(directory, hosts=1, port=free_port(), on_progress=progress.append) as cluster:
        check(sql(cluster, "SELECT count(*) FROM players WHERE world='ocean'") == '1', 'compatible startup preserves the existing save')
        peer = Peer(cluster.port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': credential})
        check(peer.welcome['home'] == home, 'compatible restart resumes the same player claim')
        check(peer.welcome['manifest']['profile'] == profile, 'compatible restart keeps the entire generation profile')
        peer.close()
        # Simulate the prior generator version in this isolated test database.
        sql(cluster, "UPDATE worlds SET manifest=jsonb_set(manifest,'{generator}',to_jsonb((manifest->>'generator')::int-1)) WHERE id='ocean'")
    progress.clear()
    with Cluster(directory, hosts=1, port=free_port(), on_progress=progress.append) as cluster:
        check(any('Discarding incompatible' in message for message in progress), 'changed world format explicitly triggers the local save reset')
        check(sql(cluster, 'SELECT count(*) FROM worlds') == '1' and sql(cluster, 'SELECT count(*) FROM players') == '0', 'upgrade removes old claims and keeps only the fresh current world')
        check(sql(cluster, 'SELECT count(*) FROM entities') == '0' and sql(cluster, 'SELECT count(*) FROM domains') == '0', 'upgrade also discards the previous simulation state')
        peer = Peer(cluster.port, {'type': 'hello', 'protocol': PROTOCOL, 'credential': credential})
        check(peer.welcome['manifest']['generator'] == current_version, 'fresh world uses the current manifest')
        peer.close()
    # Ordinary startup failures must not be interpreted as permission to erase.
    with socket.socket() as occupied:
        occupied.bind(('127.0.0.1', 0))
        occupied.listen()
        try:
            with Cluster(directory, hosts=1, port=occupied.getsockname()[1]):
                raise AssertionError('Expected the occupied gateway port to fail')
        except RuntimeError as error:
            check('bind' in str(error).lower(), 'ordinary bind failure is reported without a save reset')
    progress.clear()
    with Cluster(directory, hosts=1, port=free_port(), on_progress=progress.append) as cluster:
        check(sql(cluster, 'SELECT count(*) FROM players') == '1', 'ordinary failure leaves the compatible save intact')
        check(not any('Discarding incompatible' in message for message in progress), 'compatible restarts never discard saved data')
        sql(cluster, 'UPDATE storage_version SET version=version-1')
    progress.clear()
    with Cluster(directory, hosts=1, port=free_port(), on_progress=progress.append) as cluster:
        check(any('Discarding incompatible' in message for message in progress), 'storage architecture mismatch also resets the private world')
        check(sql(cluster, 'SELECT count(*) FROM players') == '0', 'schema upgrade retains no stale claims')
    print('CLUSTER_UPGRADE_RESULT: PASS', flush=True)


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Build and exercise the Rust workspace against a temporary, durable PostgreSQL.

No Godot installation is required. Never connects to or resets the dev database.
"""
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import tempfile
from cluster import ROOT, free_port, pg_binary


def main():
    build = ROOT / 'builds/native'
    build.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(prefix='check-', dir=ROOT/'builds/native') as directory:
        directory = Path(directory)
        password = secrets.token_hex(32)
        password_file = directory/'password'
        password_file.write_text(password+'\n')
        password_file.chmod(0o600)
        data = directory/'postgres'
        subprocess.run([pg_binary('initdb'), '-D', str(data), '-U', 'endless', '--pwfile', str(password_file), '--auth-host=scram-sha-256', '--auth-local=trust', '--encoding=UTF8', '--no-locale'], check=True, stdout=subprocess.DEVNULL)
        password_file.unlink()
        port = free_port()
        with (data/'postgresql.conf').open('a') as f:
            f.write(f"\nlisten_addresses='127.0.0.1'\nport={port}\nunix_socket_directories=''\nfsync=on\nfull_page_writes=on\nsynchronous_commit=on\n")
        subprocess.run([pg_binary('pg_ctl'), '-D', str(data), '-l', str(directory/'postgres.log'), '-w', 'start'], check=True, stdout=subprocess.DEVNULL)
        try:
            env = dict(os.environ, EW_TEST_DSN=f'host=127.0.0.1 port={port} user=endless password={password} dbname=postgres connect_timeout=3')
            subprocess.run(['cargo','test','--workspace','--locked','-j2','--','--test-threads=2'],
                           cwd=ROOT, env=env, check=True)
        finally:
            subprocess.run([pg_binary('pg_ctl'), '-D', str(data), '-m', 'fast', '-w', 'stop'],
                           check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if (directory/'postgres.log').exists():
                shutil.copyfile(directory/'postgres.log', build/'last-postgres.log')
                (build/'last-postgres.log').chmod(0o600)


if __name__ == '__main__':
    main()

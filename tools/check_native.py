#!/usr/bin/env python3
"""Build and exercise the C++ core against a temporary, durable PostgreSQL.

No Godot installation is required. Never connects to or resets the dev database.
"""
import argparse
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import tempfile
from cluster import ROOT, free_port, pg_binary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sanitizer', choices=['address', 'undefined', 'thread'], default='')
    args = parser.parse_args()
    build = ROOT / 'builds/native' / (args.sanitizer or 'standalone')
    config = ["cmake", "-S", str(ROOT / 'native'), '-B', str(build), '-G', 'Ninja',
              '-DEW_BUILD_EXTENSION=OFF', '-DEW_SANITIZER='+args.sanitizer,
              '-DCMAKE_BUILD_TYPE='+('Debug' if args.sanitizer else 'Release')]
    pg_config = os.environ.get('PG_CONFIG') or shutil.which('pg_config') or str(Path(pg_binary('initdb')).with_name('pg_config'))
    for option, flag in [('PostgreSQL_LIBRARY', '--libdir'), ('PostgreSQL_INCLUDE_DIR', '--includedir')]:
        path = subprocess.check_output([pg_config, flag], text=True).strip()
        if flag == '--libdir':
            path = str(Path(path) / ('libpq.dylib' if os.uname().sysname == 'Darwin' else 'libpq.so'))
        config.append('-D'+option+'='+path)
    subprocess.run(config, check=True)
    subprocess.run(['cmake', '--build', str(build), '-j', '4'], check=True)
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
            env = dict(os.environ, EW_TEST_DSN=f'host=127.0.0.1 port={port} user=endless password={password} dbname=postgres connect_timeout=3', TSAN_OPTIONS='halt_on_error=1', UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1', ASAN_OPTIONS='halt_on_error=1')
            with (build/'last-kernel.log').open('w') as kernel_log:
                try:
                    subprocess.run([str(build/'kernel_test')], env=env, check=True, timeout=180,
                                   stdout=kernel_log, stderr=subprocess.STDOUT)
                finally:
                    kernel_log.flush()
                    print((build/'last-kernel.log').read_text(), end='', flush=True)
        finally:
            subprocess.run([pg_binary('pg_ctl'), '-D', str(data), '-m', 'fast', '-w', 'stop'],
                           check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if (directory/'postgres.log').exists():
                shutil.copyfile(directory/'postgres.log', build/'last-postgres.log')
                (build/'last-postgres.log').chmod(0o600)


if __name__ == '__main__':
    main()

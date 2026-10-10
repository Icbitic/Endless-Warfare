#!/usr/bin/env python3
"""Deletion must stay inside a stopped private local world."""
import json
from pathlib import Path
import tempfile
import unittest

from local_map import ROOT, acquire_map_lock, map_info, record_map, remove_map


class LocalMapTest(unittest.TestCase):
    def setUp(self):
        (ROOT / '.cluster').mkdir(exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(prefix='map-management-test-', dir=ROOT / '.cluster')
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.pgdata = self.directory / 'postgres'
        self.pgdata.mkdir()
        (self.pgdata / 'PG_VERSION').write_text('17\n')
        (self.pgdata / 'saved-world').write_text('claims, entities and edits')
        (self.directory / 'database.json').write_text('{}')
        record_map(self.directory, 42)

    def test_removal_keeps_identity_and_launcher_files(self):
        for name in ['cluster.secret', 'server.crt', 'server.key', 'launcher.log']:
            (self.directory / name).write_text(name)
        (self.directory / 'sessions').mkdir()
        (self.directory / 'sessions/log').write_text('retained')
        external = self.directory / 'external-tablespace'
        external.mkdir()
        (external / 'data').write_text('not owned by this map')
        (self.pgdata / 'tablespace').symlink_to(external, target_is_directory=True)
        self.assertEqual(map_info(self.directory)['seed'], 42)
        self.assertTrue(remove_map(self.directory))
        self.assertEqual(map_info(self.directory), {'exists': False, 'directory': str(self.directory)})
        self.assertFalse((self.directory / 'map.json').exists())
        self.assertEqual((external / 'data').read_text(), 'not owned by this map')
        for name in ['database.json', 'cluster.secret', 'server.crt', 'server.key', 'launcher.log', 'sessions/log']:
            self.assertTrue((self.directory / name).is_file())
        self.assertFalse(remove_map(self.directory))

    def test_an_active_launcher_blocks_removal(self):
        with acquire_map_lock(self.directory):
            with self.assertRaisesRegex(RuntimeError, 'Another launcher'):
                remove_map(self.directory)
        self.assertTrue((self.pgdata / 'saved-world').is_file())

    def test_unmanaged_postgres_blocks_removal(self):
        (self.pgdata / 'postmaster.pid').write_text('123\n')
        with self.assertRaisesRegex(RuntimeError, 'PostgreSQL is still'):
            remove_map(self.directory)
        self.assertTrue((self.pgdata / 'saved-world').is_file())

    def test_unrecognized_data_stays_intact(self):
        (self.directory / 'database.json').unlink()
        with self.assertRaisesRegex(RuntimeError, 'not a recognized'):
            remove_map(self.directory)
        self.assertTrue((self.pgdata / 'saved-world').is_file())

    def test_scope_and_symlinks(self):
        for directory in [ROOT, ROOT / '.cluster', ROOT.parent / 'other-game']:
            with self.assertRaisesRegex(RuntimeError, 'limited to'):
                remove_map(directory)
        link = self.directory / 'linked-world'
        link.symlink_to(self.directory, target_is_directory=True)
        with self.assertRaisesRegex(RuntimeError, 'symlink'):
            remove_map(link)
        self.pgdata.rename(self.directory / 'retained-postgres')
        self.pgdata.symlink_to(self.directory / 'retained-postgres', target_is_directory=True)
        with self.assertRaisesRegex(RuntimeError, 'symlink'):
            remove_map(self.directory)
        self.assertTrue((self.directory / 'retained-postgres/saved-world').is_file())

    def test_display_metadata_is_optional_and_has_no_credentials(self):
        (self.directory / 'map.json').write_text('{unfinished')
        self.assertNotIn('seed', map_info(self.directory))
        record_map(self.directory, 99)
        self.assertEqual(json.loads((self.directory / 'map.json').read_text()), {'seed': 99})
        self.assertEqual((self.directory / 'map.json').stat().st_mode & 0o777, 0o600)


if __name__ == '__main__':
    unittest.main()

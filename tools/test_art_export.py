#!/usr/bin/env python3
"""Fast checks of the Aseprite contract, independent of a GUI or engine."""
import fcntl
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import export_art as art
import preview_art as preview


class ExportTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        patcher = patch.object(art, 'ROOT', root)
        patcher.start()
        self.addCleanup(patcher.stop)
        (root / 'art/trees').mkdir(parents=True)
        (root / 'art/.gdignore').touch()
        (root / 'art/trees/palm.aseprite').touch()
        self.spec = {'png': 'asset/palm.png', 'size': [12, 17], 'pivot': [6, 17]}
        self.family = {'frames': 1, 'slices': {'palm': self.spec}}
        self.registry = {'families': {'trees/palm': self.family}, 'atlases': {}}

    def test_builds_share_paint_but_cannot_overlap_publication(self):
        with (art.ROOT / 'art/.gdignore').open('rb') as other:
            with art.export_lock(read_only=True):
                with art.export_lock(read_only=True), self.assertRaises(BlockingIOError):
                    fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with art.export_lock(read_only=False), self.assertRaises(BlockingIOError):
                fcntl.flock(other, fcntl.LOCK_SH | fcntl.LOCK_NB)
            fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_native_rectangle_and_root_on_bottom_boundary(self):
        self.assertEqual(art.inventory(self.registry), {'asset/palm.png': self.spec})
        self.assertIn('["palm","asset/palm.png",12,17,6,17,', art.catalogue(self.registry))

    def test_tree_masks_follow_id_and_only_replace_receiver_data(self):
        root = art.ROOT
        mask = bytes([0, 1, 1, 0, 1, 1, 1, 1, 0, 2, 2, 0, 0, 2, 2, 0])
        png = self.spec['png']
        (root / 'asset').mkdir()
        (root / png).write_bytes(b'unmodified paint')
        fitting = 'asset/geometry.json'
        original = dict(tree_id='palm', native_size=[4, 4], root=[2, 4], camera_pitch_degrees=55)
        (root / fitting).write_text(json.dumps(original))
        temp = root / 'stage'
        (temp / 'asset').mkdir(parents=True)
        rgba = b''.join(bytes((100, 80, 60, 255 if tag else 0)) for tag in mask)
        (temp / (png + '.rgba')).write_bytes(rgba)
        with self.assertRaisesRegex(ValueError, 'No masks'):
            art.tree_masks(root, self.registry, ['trees/palm'])
        (root / 'palm.bin').write_bytes(mask)
        masks = art.tree_masks(root, self.registry, ['trees/palm'])
        meshes = {png: ('asset/tree.json', fitting)}
        self.assertEqual(art.bind(temp, [], meshes, masks), [fitting])
        fitted = art.read(temp / fitting)
        self.assertEqual(art.read(fitting), original)
        self.assertEqual(fitted['receiver_material'], list(mask))
        self.assertEqual([bool(z) for z in fitted['receiver_heights']], list(map(bool, mask)))
        self.assertEqual(sum(p['role'] == 'crown' for p in fitted['primitives']), 3)
        self.assertEqual(fitted['source_sha256'], art.sha(png))
        (temp / fitting).replace(root / fitting)
        self.assertEqual(art.bind(temp, [], meshes, masks), [])
        for bad in [mask[1:], bytes([3]) + mask[1:], mask[::-1], mask.replace(b'\2', b'\1')]:
            with self.assertRaisesRegex(ValueError, 'palm'):
                art.bind(temp, [], meshes, {png: bad})

    def test_invalid_registration(self):
        for change, reason in [
                ({'size': [13, 17]}, 'Odd tree'), ({'size': [0, 2]}, 'Bad size'),
                ({'pivot': [6.5, 17]}, 'Bad size'), ({'pivot': [6, 18]}, 'Bad size'),
                ({'png': 'asset/../outside.png'}, 'Invalid target'),
                ({'png': 'asset/source/old.png'}, 'Invalid target')]:
            with self.subTest(change=change), patch.dict(self.spec, change):
                with self.assertRaisesRegex(ValueError, reason):
                    art.inventory(self.registry)

    def test_duplicate_ids_in_file_or_between_families(self):
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            json.loads('{"same": 1, "same": 2}', object_pairs_hook=art.unique)
        self.registry['families']['trees/mixed'] = self.family
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            art.inventory(self.registry)

    def test_missing_or_extra_family(self):
        (art.ROOT / 'art/trees/palm.aseprite').rename(art.ROOT / 'art/trees/retired.aseprite')
        with self.assertRaisesRegex(ValueError, 'Missing or unregistered'):
            art.inventory(self.registry)

    def test_animated_atlas_boundaries(self):
        self.family['frames'] = 3
        self.registry['atlases']['asset/palm.png'] = [36, 17]
        self.spec.update(at=[0, 0], stride=[12, 0])
        art.inventory(self.registry)
        for step, reason in [(11, 'Overlapping'), (13, 'Outside'), (12.5, 'Fractional')]:
            self.spec['stride'][0] = step
            with self.assertRaisesRegex(ValueError, reason):
                art.inventory(self.registry)

    def test_archive_in_game_assets(self):
        (art.ROOT / 'asset/source').mkdir(parents=True)
        with self.assertRaisesRegex(ValueError, 'Archive inside'):
            art.check_assets({}, {})

    def test_orphaned_import(self):
        (art.ROOT / 'asset').mkdir()
        (art.ROOT / 'asset/retired.png.import').touch()
        with self.assertRaisesRegex(ValueError, 'Orphaned import'):
            art.check_assets({}, {})

    def test_retired_export(self):
        (art.ROOT / 'asset').mkdir()
        (art.ROOT / 'asset/retired.png').touch()
        with self.assertRaisesRegex(ValueError, 'Unregistered game PNG'):
            art.check_assets({}, {})

    def test_stale_entries_in_receipt(self):
        receipt = dict(masters={}, png={'unused.png': 'x'}, registry='r', resources={})
        with self.assertRaisesRegex(ValueError, 'Stale art'):
            art.verify(receipt, {}, {}, {}, 'r')

    def test_published_check_separates_drafts_from_runtime_changes(self):
        (art.ROOT / 'a.png').write_bytes(b'exported')
        (art.ROOT / 'mesh.res').write_bytes(b'geometry')
        receipt = dict(masters={'a.aseprite': 'old'}, registry='r', png={'a.png': art.sha('a.png')},
                       resources={'mesh.res': dict(sha256=art.sha('mesh.res'), inputs=art.fingerprint(['a.png']))})
        args = receipt, {'a.aseprite': 'edited'}, {'a.png': {}}, {'mesh.res': ['a.png']}, 'r'
        with self.assertRaisesRegex(ValueError, 'a.aseprite'):
            art.verify(*args)
        self.assertEqual(art.verify(*args, published_only=True), ['a.aseprite'])
        for changed in ('mesh.res', 'a.png'):
            path = art.ROOT / changed
            original = path.read_bytes()
            path.write_bytes(b'new')
            with self.assertRaisesRegex(ValueError, changed):
                art.verify(*args, published_only=True)
            path.write_bytes(original)
        with self.assertRaisesRegex(ValueError, 'Stale art'):
            art.verify(*args[:-1], 'other registry', published_only=True)

    def test_preview_reads_a_snapshot_and_leaves_the_master_and_game_alone(self):
        master = 'art/trees/palm.aseprite'
        source = art.ROOT / master
        game = art.ROOT / 'asset/palm.png'
        game.parent.mkdir()
        game.write_bytes(b'published')
        receipt = {'masters': {master: art.sha(master)}}
        self.assertEqual(preview.update({}, self.registry, receipt), {})
        source.write_bytes(b'working copy')
        with patch.object(preview, 'render', return_value={'outside': 1, 'image': 'sheet'}) as render:
            drafts = preview.update({}, self.registry, receipt)
            self.assertEqual(render.call_args.args[0], b'working copy')
            self.assertEqual(drafts['trees/palm']['outside'], 1)
            self.assertEqual(preview.update(drafts, self.registry, receipt), drafts)
            render.assert_called_once()
            receipt['masters'][master] = art.sha(master)
            self.assertEqual(preview.update(drafts, self.registry, receipt), {})
        self.assertEqual(source.read_bytes(), b'working copy')
        self.assertEqual(game.read_bytes(), b'published')

    def test_engine_failure_rolls_back_replaced_and_new_files(self):
        tmp = art.ROOT / 'staging'
        tmp.mkdir()
        (art.ROOT / 'a.png').write_bytes(b'original')
        (tmp / 'a.png').write_bytes(b'changed')
        (tmp / 'b.png').write_bytes(b'new')
        with patch.object(art, 'engine', side_effect=RuntimeError('failed import')):
            with self.assertRaisesRegex(RuntimeError, 'failed import'):
                art.publish(tmp, ['a.png', 'b.png'], {}, {}, {}, {}, 'r', '')
        self.assertEqual((art.ROOT / 'a.png').read_bytes(), b'original')
        self.assertFalse((art.ROOT / 'b.png').exists())
        self.assertFalse((art.ROOT / art.RECEIPT).exists())


if __name__ == '__main__':
    unittest.main()

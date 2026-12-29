#!/usr/bin/env python3
"""Check extension behavior and reject malformed content before either build."""
import copy
import json
import unittest
from generate_content import SOURCE, compile_content


class ContentCompilerTest(unittest.TestCase):
    def setUp(self):
        self.spec = json.loads(SOURCE.read_text())

    def test_extra_content_compiles_both_runtimes(self):
        extra = copy.deepcopy(self.spec['tiles'][0])
        value = len(self.spec['tiles'])
        extra.update(value=value, id='test:meadow', key='TEST_MEADOW')
        extra['visual']['meadow_density'] = 0.4
        self.spec['tiles'].append(extra)
        gd, cpp, rust = compile_content(self.spec)
        self.assertIn(f'TEST_MEADOW = {value}', gd)
        self.assertIn(f'TEST_MEADOW={value}', cpp)
        self.assertIn('// TEST_MEADOW', rust)
        self.assertIn(f'"test:meadow": {value}', gd)
        self.assertIn(f'std::array<ContentRule, {value + 1}>', cpp)

    def test_input_order_does_not_change_handles_or_fingerprints(self):
        before = compile_content(self.spec)
        self.spec['tiles'].reverse()
        self.assertEqual(before, compile_content(self.spec))

    def test_art_does_not_invalidate_generation_rules(self):
        before, _, _ = compile_content(self.spec)
        self.spec['tiles'][0]['visual']['meadow_density'] = 0.5
        after, _, _ = compile_content(self.spec)
        line = lambda text, key: next(row for row in text.splitlines() if row.startswith('const ' + key))
        self.assertNotEqual(line(before, 'FINGERPRINT'), line(after, 'FINGERPRINT'))
        self.assertEqual(line(before, 'RULES_HASH'), line(after, 'RULES_HASH'))
        self.spec['tiles'][0]['flags'].remove('walkable')
        changed, _, _ = compile_content(self.spec)
        self.assertNotEqual(line(after, 'RULES_HASH'), line(changed, 'RULES_HASH'))

    def test_new_object_reuses_or_authors_a_shadow_without_renderer_edits(self):
        extra = copy.deepcopy(self.spec['tiles'][8])
        extra.update(value=len(self.spec['tiles']), id='test:railing', key='TEST_RAILING')
        self.spec['tiles'].append(extra)
        gd, _, _ = compile_content(self.spec)
        self.assertIn('"shadow": "core:fence"', gd)
        self.spec['shadow_profiles']['test:railing'] = {
            'anchor': [4, 7], 'parts': [
                {'kind': 'box', 'center': [0, 3, 0], 'size': [2, 6, 2]},
                {'kind': 'connected_box', 'center': [2, 4, 0], 'size': [4, 1, 0.5]},
            ]}
        extra['visual']['shadow'] = 'test:railing'
        gd, _, _ = compile_content(self.spec)
        self.assertIn('"shadow": "test:railing"', gd)
        self.assertIn('"kind": "connected_box"', gd)

    def test_shadow_art_changes_contract_but_not_generation(self):
        before, _, _ = compile_content(self.spec)
        self.spec['shadow_profiles']['core:fence']['parts'][1]['size'][1] *= 0.8
        after, _, _ = compile_content(self.spec)
        line = lambda text, key: next(row for row in text.splitlines() if row.startswith('const ' + key))
        self.assertNotEqual(line(before, 'FINGERPRINT'), line(after, 'FINGERPRINT'))
        self.assertEqual(line(before, 'RULES_HASH'), line(after, 'RULES_HASH'))

    def test_new_mesh_object_reuses_a_named_asset_without_renderer_changes(self):
        extra = copy.deepcopy(self.spec['tiles'][10])
        extra.update(value=len(self.spec['tiles']), id='test:tree', key='TEST_TREE')
        self.spec['tiles'].append(extra)
        gd, cpp, rust = compile_content(self.spec)
        self.assertIn('"mesh": "woodland:tree"', gd)
        self.assertIn(f'TEST_TREE={len(self.spec["tiles"]) - 1}', cpp)
        extra['visual']['shadow'] = 'core:dead_tree'
        with self.assertRaises(ValueError):
            compile_content(self.spec)

    def test_invalid_definitions_fail(self):
        mutations = [
            lambda s: s['tiles'][1].update(value=0),
            lambda s: s['tiles'][1].update(id='core:land'),
            lambda s: s['tiles'][1].update(key='LAND'),
            lambda s: s['tiles'][0]['flags'].append('typo'),
            lambda s: s['tiles'][0]['flags'].remove('land'),
            lambda s: s['tiles'][0]['visual'].update(material='unknown'),
            lambda s: s['tiles'][0]['visual'].update(height=float('nan')),
            lambda s: s['tiles'][0]['visual'].update(connects_to=['missing']),
            lambda s: s['tiles'][0]['visual'].update(medow_density=0.5),
            lambda s: s['tiles'][0]['visual'].update(spatial_bush=True),
            lambda s: s['tiles'][8]['visual'].update(shadow='missing:caster'),
            lambda s: s['tiles'][8]['visual'].pop('shadow'),
            lambda s: s['shadow_profiles']['core:fence']['parts'][0]['size'].__setitem__(0, 0),
            lambda s: s['shadow_profiles']['core:dead_tree']['parts'][0].update(height=float('nan')),
            lambda s: s['shadow_profiles']['core:fence']['parts'][1].update(kind='typo'),
            lambda s: s['shadow_profiles']['core:fence']['parts'][1].update(center=[-2, 3, 0]),
            lambda s: s['shadow_profiles']['core:dead_tree']['parts'].append({'kind': 'sprite', 'height': 8}),
            lambda s: s['shadow_profiles']['core:bush']['parts'][0].update(width=[11, 9]),
            lambda s: s['shadow_profiles']['none']['parts'].append({'kind': 'box', 'center': [0, 1, 0], 'size': [1, 1, 1]}),
            lambda s: s['tiles'][18]['flags'].remove('gentle_shore'),
            lambda s: s['tiles'][-1]['flags'].append('blocks_movement'),
            lambda s: s['tiles'][-1]['visual'].update(shadow='none'),
            lambda s: s['tiles'][-1].update(layer='wall'),
            lambda s: s['tiles'][0]['flags'].append('provides_shelter'),
        ]
        for mutation in mutations:
            spec = copy.deepcopy(self.spec)
            mutation(spec)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                compile_content(spec)


if __name__ == '__main__':
    unittest.main()

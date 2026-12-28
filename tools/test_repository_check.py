#!/usr/bin/env python3
"""Regression tests for accidental production imports of development code."""
from pathlib import Path
import tempfile
import unittest

from check_repository import check_source, check_suites


class RepositoryBoundaryTest(unittest.TestCase):
    def test_development_resource_is_rejected_even_when_present(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'builds').mkdir()
            (root / 'builds/experiment.gd').write_text('extends RefCounted\n')
            source = root / 'runtime.gd'
            source.write_text('const Old = preload("res://builds/experiment.gd")\n')
            self.assertTrue(check_source(root, [source]))

    def test_valid_resource_passes_and_missing_resource_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / 'runtime.gd'
            source.write_text('const Data = preload("res://data.gd")\n')
            self.assertTrue(check_source(root, [source]))
            (root / 'data.gd').write_text('extends RefCounted\n')
            self.assertEqual(check_source(root, [source]), [])

    def test_retired_shader_branch_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / 'material.gdshaderinc'
            source.write_text('if (OUTPUT_IS_SRGB) { return color; }\n')
            self.assertTrue(check_source(root, [source]))

    def test_unregistered_tests_are_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'tests').mkdir()
            (root / 'tests/forgotten_test.gd').write_text('extends SceneTree\n')
            errors = check_suites(root, {'headless': [], 'visual': [], 'external': {}})
            self.assertIn('unregistered test: forgotten_test.gd', errors)


if __name__ == '__main__':
    unittest.main()

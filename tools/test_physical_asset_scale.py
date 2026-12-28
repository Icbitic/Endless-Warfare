"""Independent geometric limits for the height-to-native-pixel contract."""
import math
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent / 'assets'))
from physical_asset_scale import plan_size, PIXELS_PER_METRE


class PhysicalScaleTest(unittest.TestCase):
    def test_horizontal_camera_sees_the_whole_vertical_height(self):
        plan = plan_size(20, 12, 10, 10, 0)
        self.assertEqual(plan['projected_ink_size'], [192, 320])

    def test_overhead_camera_sees_crown_depth_instead_of_trunk_height(self):
        plan = plan_size(20, 12, 10, 10, 90)
        self.assertEqual(plan['projected_ink_size'], [192, 160])
        self.assertAlmostEqual(plan['vertical_segment_pixels'], 0)

    def test_actual_camera_uses_cosine_for_height(self):
        plan = plan_size(20, 12, 10, 10)
        self.assertEqual(plan['camera_elevation_degrees'], 55)
        self.assertAlmostEqual(plan['vertical_segment_pixels'], 20 * math.cos(math.radians(55)) * PIXELS_PER_METRE)
        self.assertEqual(plan['projected_ink_size'], [192, 218])
        self.assertEqual(plan['suggested_canvas_size'], [194, 220])

    def test_doubling_real_dimensions_doubles_unrounded_projection(self):
        small = plan_size(10, 6, 5, 5)
        large = plan_size(20, 12, 10, 10)
        self.assertAlmostEqual(large['root_up_pixels'], small['root_up_pixels'] * 2)
        self.assertEqual(large['projected_ink_size'][0], small['projected_ink_size'][0] * 2)

    def test_width_padding_does_not_change_the_planned_ink(self):
        plan = plan_size(4, 1.0625, 2, 1)
        self.assertEqual(plan['projected_ink_size'][0], 17)
        self.assertEqual(plan['suggested_canvas_size'][0], 20)

    def test_native_calibration(self):
        self.assertEqual(PIXELS_PER_METRE, 16)
        self.assertEqual(plan_size(4, 1, 1, 1)['projected_ink_size'][0], 16)

    def test_invalid_physical_inputs(self):
        for arguments in ((0, 1, 1, 0), (1, 0, 1, 0), (1, 1, 1, 2), (1, 1, 1, -1),
                          (1, 1, 1, 0, -10), (1, 1, 1, 0, 100), (math.nan, 1, 1, 0)):
            with self.assertRaises(ValueError):
                plan_size(*arguments)


if __name__ == '__main__':
    unittest.main()

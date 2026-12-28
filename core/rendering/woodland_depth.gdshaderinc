// View-space paint order is independent of camera translation. A sprite
// leans toward the eye as it rises. At the foot, all sixteen seeded tiers
// clear the meadow layer and fit within one native row of projected depth.
float woodland_depth(vec3 root, float paint_y, float tier) {
	return root.z + (paint_y - root.y) * 0.4 + mix(0.16, 0.28, tier);
}

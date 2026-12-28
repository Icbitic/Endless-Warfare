shader_type spatial;
#include "res://core/rendering/shadow_grid.gdshaderinc"
render_mode cull_disabled;

// Project the fitted crown onto the same native grid as the trunk.

void vertex() {
	POSITION = shadow_position(MODEL_MATRIX * vec4(VERTEX, 1.0), VIEW_MATRIX, PROJECTION_MATRIX);
}

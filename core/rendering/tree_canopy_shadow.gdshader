shader_type spatial;
#include "res://core/rendering/shadow_grid.gdshaderinc"
render_mode cull_disabled;

// Project the fitted crown onto the same native grid as the trunk.

void vertex() {
	POSITION = shadow_position(MODEL_MATRIX[3], mat3(MODEL_MATRIX) * VERTEX, VIEW_MATRIX, PROJECTION_MATRIX);
}

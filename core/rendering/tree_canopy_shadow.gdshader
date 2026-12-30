shader_type spatial;
#include "res://core/rendering/shadow_grid.gdshaderinc"
render_mode cull_disabled;

// Project the connected sprite volume onto the native ground grid.

void vertex() {
	POSITION = shadow_position(MODEL_MATRIX[3], mat3(MODEL_MATRIX) * VERTEX, VIEW_MATRIX, PROJECTION_MATRIX);
}

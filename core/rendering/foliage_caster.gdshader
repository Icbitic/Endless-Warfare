shader_type spatial;
render_mode cull_disabled;
#include "res://core/rendering/foliage_wind.gdshaderinc"

void vertex() {
	if (INSTANCE_CUSTOM.z > 1.5) {
		vec2 wind = foliage_wind(INSTANCE_CUSTOM.xy, 0.0);
		VERTEX.x += wind.x * (VERTEX.y + 0.5) * 0.28;
		VERTEX.z += wind.y * (VERTEX.y + 0.5) * 0.35;
	}
}

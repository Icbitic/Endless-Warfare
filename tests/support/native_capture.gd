extends RefCounted

# process_frame resumes before Node._process. Explicitly admit the requested
# camera before testing readiness, then draw through all nested viewport stages.
static func settle(tree: SceneTree, renderer: WorldRenderer, frames: int = 5) -> bool:
	renderer._update_visible_chunks()
	var deadline = Time.get_ticks_msec() + 60000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	if not renderer.is_idle(): return false
	for frame in range(frames):
		await tree.process_frame
		RenderingServer.force_draw(false)
	return true

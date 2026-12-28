#pragma once
#include <mutex>

// Godot built-in Resource construction enters engine binding/notification
// bookkeeping. Keep that boundary serialized across concurrent map jobs;
// worker-owned packed buffers, rasterization and sampling remain asynchronous.
namespace ew {
inline std::recursive_mutex &terrain_resource_mutex() {
    static std::recursive_mutex mutex;
    return mutex;
}
} // namespace ew

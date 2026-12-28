#pragma once
#include <cstdint>

namespace ew {
// The same 31-bit lattice as WorldTypes.coordinate_hash, including at
// negative coordinates and when the seeded product wraps.
inline uint32_t coordinate_hash(int64_t x, int64_t y, int64_t salt) {
    uint64_t v = uint64_t(x) * 73856093ULL ^ uint64_t(y) * 19349663ULL ^ uint64_t(salt) * 83492791ULL;
    v &= 0x7fffffff;
    v = ((v ^ (v >> 16)) * 0x45d9f3bULL) & 0x7fffffff;
    return uint32_t(v ^ (v >> 16));
}
} // namespace ew

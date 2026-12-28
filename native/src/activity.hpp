#pragma once
#include "model.hpp"
#include <algorithm>
namespace ew {
// Simulation activity and scheduled wakes are independent of transport traffic.
// A gameplay system persists its next wake tick with the domain checkpoint.
struct ActivityPolicy {
    static bool due(const DomainState &state, int64_t elapsed_ms) {
        if (elapsed_ms < 50) return false;
        return state.requires_simulation() || state.wake_tick < 0 ||
               state.tick + elapsed_ms / 50 >= state.wake_tick;
    }
    static void advance(DomainState &state, int64_t elapsed_ms) {
        const auto steps = elapsed_ms / 50;
        state.tick += state.requires_simulation() ? std::min<int64_t>(4,steps) : steps;
        if (state.wake_tick >= 0 && state.tick >= state.wake_tick) state.wake_tick = -1;
    }
    static bool can_sleep(const DomainState &state) {
        return !state.requires_simulation() && state.wake_tick < 0;
    }
};
}

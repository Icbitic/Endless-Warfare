#pragma once
#include "store.hpp"
#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <thread>
#include <unordered_map>
namespace ew {
class Runtime {
    using Clock = std::chrono::steady_clock;
    struct Histogram {
        std::array<std::atomic<uint64_t>, 24> buckets{};
        std::atomic<uint64_t> count{0}, sum_us{0}, max_us{0};
        void observe(Clock::duration elapsed);
        Json snapshot() const;
    };
    struct Completion {
        Json response, original;
        std::shared_ptr<DomainState> state;
        Clock::time_point state_clock;
    };
    struct Actor {
        std::string id, world;
        std::shared_ptr<DomainState> state;
        ChangeSet pending;
        int64_t epoch = 0;
        bool scheduled = false, waiting = false, fenced = false, recovery_pending = false;
        Clock::time_point recovery_at = Clock::now();
        std::deque<Json> mailbox;
        std::deque<Completion> completions;
        std::mutex mutex;
        Clock::time_point last_tick = Clock::now(), last_active = last_tick, last_checkpoint = last_tick,
                          queued_at = last_tick;
    };
    struct IOJob {
        Json request;
        std::shared_ptr<Actor> actor;
        Json original;
        Clock::time_point queued_at = Clock::now();
    };
    std::string dsn, host, boot;
    std::atomic<bool> running{false}, accepting{false};
    std::atomic<size_t> in_flight{0}, pending_requests{0}, background{0}, activations{0};
    Histogram database_latency, database_queue_age, actor_queue_age, actor_work, request_latency, tick_delay;
    std::vector<std::thread> workers, io_threads;
    std::thread timer;
    std::mutex admission_mutex, actors_mutex, ready_mutex, io_mutex, output_mutex, drain_mutex;
    std::condition_variable ready_cv, io_cv, drained;
    std::unordered_map<std::string, std::shared_ptr<Actor>> actors;
    std::deque<std::shared_ptr<Actor>> ready;
    std::deque<IOJob> io;
    std::deque<Json> output;
    void schedule(const std::shared_ptr<Actor> &actor);
    void worker_loop();
    void io_loop();
    void timer_loop();
    void emit(Json result);
    Json metrics();

  public:
    Runtime() = default;
    ~Runtime();
    void start(const Json &configuration);
    bool submit(Json request);
    std::vector<Json> poll();
    void stop();
};
} // namespace ew

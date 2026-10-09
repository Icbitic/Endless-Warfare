#pragma once
#include "store.hpp"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <unordered_map>
namespace ew {
class Runtime {
    struct Actor {
        std::string id, world;
        Json state = empty_state();
        int64_t epoch = 0, version = 0;
        bool loaded = false, scheduled = false, waiting = false, fenced = false;
        std::deque<Json> mailbox;
        std::deque<Json> completions;
        std::mutex mutex;
        std::chrono::steady_clock::time_point last_tick = std::chrono::steady_clock::now();
        std::chrono::steady_clock::time_point last_active = last_tick, last_checkpoint = last_tick;
    };
    struct IOJob {
        Json request;
        std::shared_ptr<Actor> actor;
        Json original;
    };
    std::string dsn, host, boot;
    std::atomic<bool> running{false};
    std::atomic<size_t> in_flight{0};
    std::vector<std::thread> workers;
    std::vector<std::thread> io_threads;
    std::thread timer;
    std::mutex actors_mutex, ready_mutex, io_mutex, output_mutex;
    std::condition_variable ready_cv, io_cv;
    std::unordered_map<std::string, std::shared_ptr<Actor>> actors;
    std::deque<std::shared_ptr<Actor>> ready;
    std::deque<IOJob> io;
    std::deque<Json> output;
    void schedule(const std::shared_ptr<Actor> &actor);
    void worker_loop();
    void io_loop();
    void timer_loop();
    void emit(Json result);

  public:
    Runtime() = default;
    ~Runtime();
    void start(const Json &configuration);
    bool submit(Json request);
    std::vector<Json> poll();
    void stop();
};
} // namespace ew

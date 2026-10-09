#include "runtime.hpp"
#include <algorithm>
#include <stdexcept>
namespace ew {
Runtime::~Runtime() {
    stop();
}
void Runtime::start(const Json &c) {
    if (running)
        throw std::runtime_error("Runtime already started");
    dsn = c.at("dsn");
    host = c.value("host", std::string());
    boot = c.value("boot", std::string());
    Store check(dsn);
    if (c.value("initialize", false))
        check.initialize();
    int count = c.value("workers", 2);
    if (count < 1 || count > 64)
        throw std::runtime_error("Invalid worker budget");
    int storage_count = c.value("database_workers", host.empty() ? 1 : 2);
    if (storage_count < 1 || storage_count > 8)
        throw std::runtime_error("Invalid database worker budget");
    actors.clear();
    ready.clear();
    io.clear();
    output.clear();
    in_flight = 0;
    running = true;
    for (int i = 0; i < storage_count; ++i)
        io_threads.emplace_back(&Runtime::io_loop, this);
    for (int i = 0; i < count; ++i)
        workers.emplace_back(&Runtime::worker_loop, this);
    timer = std::thread(&Runtime::timer_loop, this);
}
void Runtime::emit(Json result) {
    std::lock_guard<std::mutex> lock(output_mutex);
    // submit() bounds in-flight requests, and callers must drain before submitting
    // more. Results are never silently dropped after a durable operation.
    output.push_back(std::move(result));
}
void Runtime::schedule(const std::shared_ptr<Actor> &a) {
    if (a->scheduled || a->waiting)
        return;
    a->scheduled = true;
    {
        std::lock_guard<std::mutex> lock(ready_mutex);
        ready.push_back(a);
    }
    ready_cv.notify_one();
}
bool Runtime::submit(Json r) {
    if (!running || !r.is_object() || !r.contains("request_id") || r.dump().size() > 4 * 1024 * 1024)
        return false;
    const bool urgent = r.value("op", std::string()) == "heartbeat";
    const size_t limit = urgent ? 4128 : 4096;
    size_t count = in_flight.load();
    while (count < limit && !in_flight.compare_exchange_weak(count, count + 1)) {
    }
    if (count >= limit)
        return false;
    auto reject = [&] {
        --in_flight;
        return false;
    };
    if (r.value("op", std::string()) == "metrics") {
        Json value = {{"simulation_workers", workers.size()},
                      {"database_workers", io_threads.size()},
                      {"in_flight", in_flight.load()}};
        {
            std::lock_guard<std::mutex> lock(actors_mutex);
            value["resident_actors"] = actors.size();
        }
        {
            std::lock_guard<std::mutex> lock(ready_mutex);
            value["ready_actors"] = ready.size();
        }
        {
            std::lock_guard<std::mutex> lock(io_mutex);
            value["database_queue"] = io.size();
        }
        emit({{"request_id", r["request_id"]}, {"ok", true}, {"value", value}});
        return true;
    }
    if (r.value("op", std::string()) != "actor") {
        std::lock_guard<std::mutex> lock(io_mutex);
        if (io.size() >= 4096 && !urgent)
            return reject();
        if (urgent)
            io.push_front({std::move(r), nullptr, {}});
        else
            io.push_back({std::move(r), nullptr, {}});
        io_cv.notify_one();
        return true;
    }
    if (!r.contains("domain") || !r.contains("epoch") || host.empty())
        return reject();
    const std::string id = r["domain"];
    std::shared_ptr<Actor> a;
    {
        std::lock_guard<std::mutex> lock(actors_mutex);
        if (!actors.count(id)) {
            if (actors.size() >= 4096)
                return reject();
            actors[id] = std::make_shared<Actor>();
            actors[id]->id = id;
        }
        a = actors[id];
    }
    std::lock_guard<std::mutex> lock(a->mutex);
    if (a->mailbox.size() >= 256)
        return reject();
    const auto epoch = r["epoch"].get<int64_t>();
    if (epoch < a->epoch) {
        emit({{"request_id", r["request_id"]}, {"ok", false}, {"error", "Domain ownership was fenced"}});
        return true;
    }
    if (a->epoch != epoch) {
        a->epoch = r["epoch"];
        a->loaded = false;
        a->fenced = false;
    }
    a->world = r.value("world", std::string("ocean"));
    a->last_active = std::chrono::steady_clock::now();
    r["host"] = host;
    r["boot"] = boot;
    a->mailbox.push_back(std::move(r));
    schedule(a);
    return true;
}
void Runtime::io_loop() {
    std::unique_ptr<Store> store;
    while (true) {
        IOJob job;
        {
            std::unique_lock<std::mutex> lock(io_mutex);
            io_cv.wait(lock, [&] { return !running || !io.empty(); });
            if (io.empty()) {
                if (!running)
                    return;
                continue;
            }
            job = std::move(io.front());
            io.pop_front();
        }
        Json response = {{"request_id", job.request.value("request_id", std::string())},
                         {"op", job.request["op"]},
                         {"ok", true}};
        try {
            if (!store)
                store = std::make_unique<Store>(dsn);
            response["value"] = store->execute(job.request);
        } catch (const std::exception &e) {
            response["ok"] = false;
            response["error"] = e.what();
            store.reset();
        }
        if (job.actor) {
            std::lock_guard<std::mutex> lock(job.actor->mutex);
            response["original"] = std::move(job.original);
            job.actor->completions.push_back(std::move(response));
            job.actor->waiting = false;
            schedule(job.actor);
        } else
            emit(std::move(response));
    }
}
void Runtime::worker_loop() {
    while (true) {
        std::shared_ptr<Actor> a;
        {
            std::unique_lock<std::mutex> lock(ready_mutex);
            ready_cv.wait(lock, [&] { return !running || !ready.empty(); });
            if (ready.empty()) {
                if (!running)
                    return;
                continue;
            }
            a = ready.front();
            ready.pop_front();
        }
        std::lock_guard<std::mutex> lock(a->mutex);
        a->scheduled = false;
        if (a->waiting)
            continue;
        auto send_io = [&](Json request, Json original) {
            request["world"] = original.value("world", std::string("ocean"));
            request["request_id"] = original.value("request_id", std::string());
            a->waiting = true;
            {
                std::lock_guard<std::mutex> q(io_mutex);
                io.push_back({std::move(request), a, std::move(original)});
            }
            io_cv.notify_one();
        };
        while (!a->completions.empty()) {
            Json done = std::move(a->completions.front());
            a->completions.pop_front();
            Json original = done["original"];
            done.erase("original");
            const auto operation = done["op"].get<std::string>();
            if (original.contains("epoch") && original["epoch"] != a->epoch) {
                if (!original.value("_internal", false))
                    emit({{"request_id", original["request_id"]},
                          {"ok", false},
                          {"error", "Domain ownership was fenced"}});
                continue;
            }
            if (!done.value("ok", false)) {
                a->loaded = false;
                if (done.value("error", std::string()).find("fenced") != std::string::npos)
                    a->fenced = true;
                if (!original.value("_internal", false))
                    emit({{"request_id", original["request_id"]}, {"ok", false}, {"error", done["error"]}});
                continue;
            }
            Json value = done["value"];
            if (value.contains("state")) {
                auto tick = a->loaded ? a->state.value("tick", int64_t(0)) : int64_t(0);
                a->state = value["state"];
                a->state["tick"] = std::max(tick, a->state.value("tick", int64_t(0)));
                a->version = value["version"];
                a->loaded = true;
                value["state"] = a->state;
            }
            if (operation == "load") {
                if (original.value("action", std::string()) == "snapshot")
                    emit({{"request_id", original["request_id"]}, {"ok", true}, {"value", value}});
                else if (value.contains("duplicate"))
                    emit({{"request_id", original["request_id"]}, {"ok", true}, {"value", value}});
                else {
                    original["_loaded"] = true;
                    a->mailbox.push_front(std::move(original));
                }
            } else if (value.value("conflict", false)) {
                int retry = original.value("_retry", 0) + 1;
                if (retry > 4)
                    emit({{"request_id", original["request_id"]},
                          {"ok", false},
                          {"error", "Concurrent domain changes; retry command"}});
                else {
                    original["_retry"] = retry;
                    original.erase("_loaded");
                    a->mailbox.push_front(std::move(original));
                }
            } else if (operation == "prepare_transfer" && !original.value("prepare_only", false)) {
                send_io({{"op", "finish_transfer"}, {"transfer_id", original["transfer_id"]}}, original);
                break;
            } else {
                if (operation == "finish_transfer" || operation == "prepare_transfer")
                    a->loaded = false;
                if (!original.value("_internal", false))
                    emit({{"request_id", original["request_id"]}, {"ok", true}, {"value", value}});
            }
        }
        if (a->waiting)
            continue;
        if (a->loaded && !a->fenced) {
            auto now = std::chrono::steady_clock::now();
            auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(now - a->last_tick).count();
            if (elapsed >= 50 && now - a->last_active < std::chrono::seconds(30)) {
                a->state["tick"] = a->state.value("tick", int64_t(0)) + std::min<int64_t>(4, elapsed / 50);
                a->last_tick = now;
            }
        }
        if (!a->mailbox.empty()) {
            Json r = std::move(a->mailbox.front());
            a->mailbox.pop_front();
            try {
                if (r["epoch"] != a->epoch)
                    throw std::runtime_error("Domain ownership was fenced");
                if (a->fenced)
                    throw std::runtime_error("Domain ownership was fenced");
                if (!r.value("_loaded", false)) {
                    Json load = r;
                    load["op"] = "load";
                    send_io(std::move(load), r);
                } else if (r.value("action", std::string()) == "transfer") {
                    if (!r.value("admin", false))
                        throw std::runtime_error("Administrator required");
                    if (r["destination"] == r["domain"])
                        throw std::runtime_error("Transfer requires different domains");
                    Json prepare = r;
                    prepare["op"] = "prepare_transfer";
                    prepare["version"] = a->version;
                    send_io(std::move(prepare), r);
                } else {
                    Json state = a->state;
                    Json outcome = apply_command(state, r);
                    Json commit = r;
                    commit["op"] = "commit";
                    commit["state"] = std::move(state);
                    commit["version"] = a->version;
                    commit["result"] = std::move(outcome);
                    if (r["command"].value("type", std::string()) == "spawn_entity") {
                        commit["spawn"] = true;
                        commit["entity"] = r["command"]["id"];
                    }
                    send_io(std::move(commit), r);
                }
            } catch (const std::exception &e) {
                emit({{"request_id", r["request_id"]}, {"ok", false}, {"error", e.what()}});
            }
        }
        if (!a->mailbox.empty() || !a->completions.empty())
            schedule(a);
        else if (a->loaded && !a->fenced && !a->waiting &&
                 std::chrono::steady_clock::now() - a->last_checkpoint >= std::chrono::seconds(1)) {
            a->last_checkpoint = std::chrono::steady_clock::now();
            Json request = {{"op", "checkpoint"}, {"domain", a->id}, {"epoch", a->epoch},
                            {"host", host},       {"boot", boot},    {"tick", a->state["tick"]}};
            send_io(request, {{"world", a->world},
                              {"request_id", "checkpoint:" + a->id},
                              {"epoch", a->epoch},
                              {"_internal", true}});
        }
    }
}
void Runtime::timer_loop() {
    while (running) {
        std::this_thread::sleep_for(std::chrono::milliseconds(25));
        std::vector<std::shared_ptr<Actor>> list;
        {
            std::lock_guard<std::mutex> lock(actors_mutex);
            for (auto &[id, a] : actors)
                list.push_back(a);
        }
        for (auto &a : list) {
            std::lock_guard<std::mutex> lock(a->mutex);
            if (a->loaded && !a->fenced &&
                std::chrono::steady_clock::now() - a->last_active < std::chrono::seconds(31))
                schedule(a);
        }
        list.clear();
        // Evict only actors with no worker, I/O, timer or submit reference.
        // A later request reconstructs the same domain from its durable state.
        {
            std::lock_guard<std::mutex> lock(actors_mutex);
            for (auto it = actors.begin(); it != actors.end();) {
                auto a = it->second;
                std::lock_guard<std::mutex> actor_lock(a->mutex);
                if (a.use_count() == 2 && !a->waiting && !a->scheduled && a->mailbox.empty() &&
                    a->completions.empty() &&
                    std::chrono::steady_clock::now() - a->last_active > std::chrono::seconds(60))
                    it = actors.erase(it);
                else
                    ++it;
            }
        }
    }
}
std::vector<Json> Runtime::poll() {
    std::vector<Json> result;
    std::lock_guard<std::mutex> lock(output_mutex);
    while (!output.empty() && result.size() < 256) {
        result.push_back(std::move(output.front()));
        output.pop_front();
    }
    in_flight.fetch_sub(result.size());
    return result;
}
void Runtime::stop() {
    if (!running.exchange(false))
        return;
    ready_cv.notify_all();
    io_cv.notify_all();
    if (timer.joinable())
        timer.join();
    for (auto &worker : workers)
        if (worker.joinable())
            worker.join();
    for (auto &thread : io_threads)
        if (thread.joinable())
            thread.join();
    io_threads.clear();
    workers.clear();
}
} // namespace ew

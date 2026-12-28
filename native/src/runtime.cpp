#include "runtime.hpp"
#include "activity.hpp"
#include <algorithm>
namespace ew {
Runtime::~Runtime() {
    stop();
}
void Runtime::Histogram::observe(Clock::duration elapsed) {
    uint64_t us =
        std::max<int64_t>(0, std::chrono::duration_cast<std::chrono::microseconds>(elapsed).count());
    size_t bucket = 0;
    for (auto v = us; v > 1 && bucket + 1 < buckets.size(); v >>= 1)
        ++bucket;
    ++buckets[bucket];
    ++count;
    sum_us += us;
    auto old = max_us.load();
    while (old < us && !max_us.compare_exchange_weak(old, us)) {
    }
}
Json Runtime::Histogram::snapshot() const {
    Json histogram = Json::array();
    for (const auto &b : buckets)
        histogram.push_back(b.load());
    return {{"count", count.load()},
            {"sum_us", sum_us.load()},
            {"max_us", max_us.load()},
            {"log2_us_buckets", histogram}};
}
void Runtime::start(const Json &c) {
    if (running)
        throw Failure("invalid_request", "Runtime already started");
    dsn = c.at("dsn");
    host = c.value("host", std::string());
    boot = c.value("boot", std::string());
    Store check(dsn);
    if (c.value("initialize", false))
        check.initialize();
    int count = c.value("workers", 2), storage = c.value("database_workers", host.empty() ? 1 : 2);
    if (count < 1 || count > 64 || storage < 1 || storage > 8)
        throw Failure("invalid_request", "Invalid worker budget");
    actors.clear();
    ready.clear();
    io.clear();
    output.clear();
    in_flight = 0;
    pending_requests = 0;
    background = 0;
    running = true;
    accepting = true;
    for (int i = 0; i < storage; ++i)
        io_threads.emplace_back(&Runtime::io_loop, this);
    for (int i = 0; i < count; ++i)
        workers.emplace_back(&Runtime::worker_loop, this);
    timer = std::thread(&Runtime::timer_loop, this);
}
void Runtime::emit(Json r) {
    {
        std::lock_guard<std::mutex> lock(output_mutex);
        output.push_back(std::move(r));
    }
    --pending_requests;
    drained.notify_all();
}
void Runtime::schedule(const std::shared_ptr<Actor> &a) {
    if (a->scheduled || a->waiting)
        return;
    a->scheduled = true;
    a->queued_at = Clock::now();
    {
        std::lock_guard<std::mutex> lock(ready_mutex);
        ready.push_back(a);
    }
    ready_cv.notify_one();
}
Json Runtime::metrics() {
    Json v = {{"simulation_workers", workers.size()},
              {"database_workers", io_threads.size()},
              {"in_flight", in_flight.load()},
              {"activations", activations.load()}};
    {
        std::lock_guard<std::mutex> lock(actors_mutex);
        v["resident_actors"] = actors.size();
        size_t edits = 0, entities = 0;
        for (const auto &[id, a] : actors) {
            std::lock_guard<std::mutex> l(a->mutex);
            if (a->state) {
                edits += a->state->edits.size();
                entities += a->state->entities.size();
            }
        }
        v["resident_edit_records"] = edits;
        v["resident_entities"] = entities;
    }
    {
        std::lock_guard<std::mutex> lock(ready_mutex);
        v["ready_actors"] = ready.size();
    }
    {
        std::lock_guard<std::mutex> lock(io_mutex);
        v["database_queue"] = io.size();
    }
    v["database_latency"] = database_latency.snapshot();
    v["database_queue_age"] = database_queue_age.snapshot();
    v["actor_queue_age"] = actor_queue_age.snapshot();
    v["actor_work"] = actor_work.snapshot();
    v["request_latency"] = request_latency.snapshot();
    v["tick_delay"] = tick_delay.snapshot();
    return v;
}
bool Runtime::submit(Json r) {
    std::lock_guard<std::mutex> entry(admission_mutex);
    if (!accepting || !r.is_object() || !r.contains("request_id") || !r["request_id"].is_string() ||
        r["request_id"].get_ref<const std::string &>().size() > 128 || !r.contains("op") ||
        !r["op"].is_string() || r.dump().size() > protocol::REQUEST_BYTES)
        return false;
    const std::string op = r["op"];
    if (op == "actor") {
        if (host.empty() || !r.contains("domain") || !r["domain"].is_string() || !r.contains("epoch") ||
            !r["epoch"].is_number_integer() || r["epoch"].get<int64_t>() < 1 || !r.contains("action") ||
            !r["action"].is_string() || !r.contains("world") || !r["world"].is_string())
            return false;
        if (r.value("action", std::string()) == "command" &&
            (!r.contains("player") || !r["player"].is_string() || !r.contains("command_id") ||
             !r["command_id"].is_string() || !r.contains("command") || !r["command"].is_object()))
            return false;
    }
    const bool urgent = op == "heartbeat";
    const size_t limit = urgent ? 4128 : 4096;
    if (in_flight >= limit)
        return false;
    ++in_flight;
    ++pending_requests;
    auto reject = [&] {
        --in_flight;
        --pending_requests;
        return false;
    };
    if (op == "metrics") {
        emit({{"request_id", r["request_id"]}, {"ok", true}, {"value", metrics()}});
        return true;
    }
    if (op != "actor") {
        std::lock_guard<std::mutex> lock(io_mutex);
        if (urgent)
            io.push_front({std::move(r), nullptr, {}});
        else
            io.push_back({std::move(r), nullptr, {}});
        io_cv.notify_one();
        return true;
    }
    // Internal continuations are never accepted from the transport.
    r.erase("_phase");
    r.erase("_retry");
    r.erase("_internal");
    r["_started_us"] =
        std::chrono::duration_cast<std::chrono::microseconds>(Clock::now().time_since_epoch()).count();
    const std::string key = r["world"].get<std::string>() + "|" + r["domain"].get<std::string>();
    std::shared_ptr<Actor> a;
    {
        std::lock_guard<std::mutex> lock(actors_mutex);
        if (!actors.count(key)) {
            if (actors.size() >= 4096)
                return reject();
            actors[key] = std::make_shared<Actor>();
            actors[key]->id = r["domain"];
        }
        a = actors[key];
    }
    std::lock_guard<std::mutex> lock(a->mutex);
    if (a->mailbox.size() >= 256)
        return reject();
    const auto epoch = r["epoch"].get<int64_t>();
    if (epoch < a->epoch) {
        auto e = failure(Failure("fenced", "Domain ownership was fenced"));
        e["request_id"] = r["request_id"];
        emit(e);
        return true;
    }
    if (a->epoch != epoch) {
        a->epoch = epoch;
        a->state.reset();
        a->fenced = false;
    }
    a->world = r["world"];
    if (r.value("action",std::string()) != "wake") a->last_active = Clock::now();
    r["host"] = host;
    r["boot"] = boot;
    a->mailbox.push_back(std::move(r));
    schedule(a);
    return true;
}
void Runtime::io_loop() {
    std::unique_ptr<Store> store;
    for (;;) {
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
        database_queue_age.observe(Clock::now() - job.queued_at);
        auto started = Clock::now();
        Completion done;
        done.response = {{"request_id", job.request.value("request_id", std::string())},
                         {"op", job.request["op"]},
                         {"ok", true}};
        try {
            if (!store)
                store = std::make_unique<Store>(dsn);
            if (job.request["op"] == "activate") {
                done.state = store->load(job.request);
                done.state_clock = Clock::now();
                done.response["value"] = Json::object();
                ++activations;
            } else {
                if (job.request["op"] == "checkpoint")
                    job.request["clock_age_msec"] = job.request.at("clock_age_msec").get<int64_t>() +
                        std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now()-job.queued_at).count();
                done.response["value"] = store->execute(job.request);
            }
        } catch (const Json::exception &e) {
            done.response.update(failure(Failure("invalid_request", e.what())));
        } catch (const std::exception &e) {
            done.response.update(failure(e));
            if (done.response["code"] == "unavailable")
                store.reset();
        }
        database_latency.observe(Clock::now() - started);
        if (job.actor) {
            std::lock_guard<std::mutex> lock(job.actor->mutex);
            done.original = std::move(job.original);
            job.actor->completions.push_back(std::move(done));
            job.actor->waiting = false;
            schedule(job.actor);
        } else
            emit(std::move(done.response));
    }
}
void Runtime::worker_loop() {
    for (;;) {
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
        auto started = Clock::now();
        actor_queue_age.observe(started - a->queued_at);
        auto send_io = [&](Json request, Json original) {
            request["world"] = a->world;
            request["request_id"] = original.value("request_id", std::string());
            request["domain"] = a->id;
            request["epoch"] = a->epoch;
            request["host"] = host;
            request["boot"] = boot;
            a->waiting = true;
            {
                std::lock_guard<std::mutex> q(io_mutex);
                io.push_back({std::move(request), a, std::move(original)});
            }
            io_cv.notify_one();
        };
        auto finish = [&](const Json &original, Json reply) {
            if (original.value("_internal", false)) {
                --background;
                drained.notify_all();
                return;
            }
            reply["request_id"] = original["request_id"];
            if (original.contains("_started_us"))
                request_latency.observe(Clock::now() - Clock::time_point(std::chrono::microseconds(
                                                           original["_started_us"].get<int64_t>())));
            emit(std::move(reply));
        };
        while (!a->completions.empty()) {
            auto done = std::move(a->completions.front());
            a->completions.pop_front();
            auto original = std::move(done.original);
            auto &response = done.response;
            const std::string operation = response["op"];
            if (original.contains("epoch") && original["epoch"] != a->epoch) {
                finish(original, failure(Failure("fenced", "Domain ownership was fenced")));
                continue;
            }
            if (!response.value("ok", false)) {
                const bool fenced = response.value("code", std::string()) == "fenced";
                a->recovery_pending = !fenced && (original.value("_internal",false) ||
                    (a->state && !ActivityPolicy::can_sleep(*a->state)));
                a->recovery_at = Clock::now()+std::chrono::seconds(1);
                if (!a->recovery_pending) a->state.reset();
                if (fenced) a->fenced = true;
                finish(original, response);
                continue;
            }
            auto &value = response["value"];
            if (operation == "inspect") {
                if (value.value("duplicate", false)) {
                    finish(original, response);
                    continue;
                }
                if (!a->state || a->state->version != value["version"].get<int64_t>()) {
                    send_io({{"op", "activate"}}, original);
                    break;
                }
                original["_phase"] = "ready";
                a->mailbox.push_front(std::move(original));
            } else if (operation == "activate") {
                if (a->state)
                    done.state->tick = std::max(a->state->tick, done.state->tick);
                a->state = std::move(done.state);
                a->last_tick = done.state_clock;
                a->recovery_pending = false;
                if (original.value("_internal",false)) finish(original,response);
                else {
                    original["_phase"] = "ready";
                    a->mailbox.push_front(std::move(original));
                }
            } else if (operation == "checkpoint" && value.value("conflict",false)) {
                // Transfers and external recovery can change a resident actor.
                // Reconcile its durable activity without requiring player input.
                send_io({{"op","activate"}},original);
                break;
            } else if (value.value("conflict", false)) {
                a->state.reset();
                int retry = original.value("_retry", 0) + 1;
                if (retry > 4)
                    finish(original, failure(Failure("conflict", "Concurrent domain changes; retry")));
                else {
                    original["_retry"] = retry;
                    original.erase("_phase");
                    a->mailbox.push_front(std::move(original));
                }
            } else if (operation == "commit") {
                if (value.value("duplicate", false))
                    a->state.reset();
                else if (a->state) {
                    a->pending.apply(*a->state);
                    a->state->version = value["version"];
                }
                a->pending = {};
                finish(original, response);
            } else if (operation == "prepare_transfer" && !original.value("prepare_only", false)) {
                a->state.reset();
                send_io({{"op", "finish_transfer"}, {"transfer_id", original["transfer_id"]}}, original);
                break;
            } else {
                if (operation == "prepare_transfer" || operation == "finish_transfer")
                    a->state.reset();
                finish(original, response);
            }
        }
        if (a->waiting) {
            actor_work.observe(Clock::now() - started);
            continue;
        }
        auto now = Clock::now();
        if (accepting && a->recovery_pending && now >= a->recovery_at) {
            a->recovery_pending = false;
            ++background;
            send_io({{"op","activate"}},{{"request_id","recover:"+a->id},{"epoch",a->epoch},{"_internal",true}});
            continue;
        }
        if (a->state && !a->fenced && !a->recovery_pending) {
            auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(now - a->last_tick).count();
            if (ActivityPolicy::due(*a->state,elapsed)) {
                tick_delay.observe(now - a->last_tick);
                ActivityPolicy::advance(*a->state,elapsed);
                a->last_tick = now;
            }
        }
        if (!a->mailbox.empty()) {
            auto r = std::move(a->mailbox.front());
            a->mailbox.pop_front();
            try {
                if (r["epoch"] != a->epoch || a->fenced)
                    throw Failure("fenced", "Domain ownership was fenced");
                const std::string action = r["action"];
                if (action != "snapshot" && action != "chunk_edits" && action != "command" &&
                    action != "transfer" && action != "wake")
                    throw Failure("invalid_request", "Unknown actor action");
                if (action == "wake") {
                    if (!a->state || (r.value("_phase",std::string()) != "ready" && a->state->version != r.value("version",int64_t(-1))))
                        send_io({{"op","activate"}},r);
                    else finish(r,{{"ok",true}});
                } else if (action == "snapshot" || action == "chunk_edits") {
                    auto query = r;
                    query["op"] = action;
                    send_io(query, r);
                } else if (r.value("_phase", std::string()) != "ready") {
                    auto query = r;
                    query["op"] = "inspect";
                    send_io(query, r);
                } else if (action == "transfer") {
                    if (!r.value("admin", false))
                        throw Failure("forbidden", "Administrator required");
                    if (r["destination"] == r["domain"])
                        throw Failure("invalid_request", "Transfer requires different domains");
                    auto query = r;
                    query["op"] = "prepare_transfer";
                    query["version"] = a->state->version;
                    send_io(query, r);
                } else if (action == "command") {
                    a->pending = prepare_command(*a->state, r);
                    auto query = r;
                    query["op"] = "commit";
                    query["delta"] = a->pending.encode();
                    query["result"] = a->pending.receipt();
                    query["version"] = a->state->version;
                    send_io(query, r);
                } else
                    throw Failure("invalid_request", "Unknown actor action");
            } catch (const Json::exception &e) {
                finish(r, failure(Failure("invalid_request", e.what())));
            } catch (const std::exception &e) {
                finish(r, failure(e));
            }
        }
        if (!a->waiting && (!a->mailbox.empty() || !a->completions.empty()))
            schedule(a);
        else if (accepting && a->state && !a->fenced && !a->waiting &&
                 now - a->last_checkpoint >= std::chrono::seconds(1)) {
            a->last_checkpoint = now;
            ++background;
            send_io({{"op", "checkpoint"}, {"tick", a->state->tick}, {"wake_tick", a->state->wake_tick}, {"version",a->state->version},{"clock_age_msec",std::chrono::duration_cast<std::chrono::milliseconds>(now-a->last_tick).count()}},
                    {{"request_id", "checkpoint:" + a->id}, {"epoch", a->epoch}, {"_internal", true}});
        }
        actor_work.observe(Clock::now() - started);
    }
}
void Runtime::timer_loop() {
    while (accepting) {
        std::this_thread::sleep_for(std::chrono::milliseconds(25));
        std::lock_guard<std::mutex> lock(actors_mutex);
        for (auto it = actors.begin(); it != actors.end();) {
            auto a = it->second;
            std::lock_guard<std::mutex> l(a->mutex);
            if (a->recovery_pending && Clock::now() >= a->recovery_at) schedule(a);
            if (a->state && !a->fenced && !a->recovery_pending &&
                (ActivityPolicy::due(*a->state,std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now()-a->last_tick).count()) ||
                 Clock::now()-a->last_checkpoint>=std::chrono::seconds(1)))
                schedule(a);
            if (!a->recovery_pending && (!a->state || ActivityPolicy::can_sleep(*a->state)) && a.use_count() == 2 && !a->waiting && !a->scheduled && a->mailbox.empty() &&
                a->completions.empty() && Clock::now() - a->last_active > std::chrono::seconds(60))
                it = actors.erase(it);
            else
                ++it;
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
    in_flight -= result.size();
    return result;
}
void Runtime::stop() {
    {
        std::lock_guard<std::mutex> entry(admission_mutex);
        if (!running)
            return;
        accepting = false;
    }
    if (timer.joinable())
        timer.join();
    // Keep both executors alive until every admitted request and checkpoint completes.
    {
        std::unique_lock<std::mutex> lock(drain_mutex);
        while (pending_requests != 0 || background != 0)
            drained.wait_for(lock, std::chrono::milliseconds(10));
    }
    // Flush the final tick after command draining; no work can be admitted now.
    {
        std::lock_guard<std::mutex> lock(actors_mutex);
        for (const auto &[id, a] : actors) {
            std::lock_guard<std::mutex> actor_lock(a->mutex);
            if (!a->state || a->fenced)
                continue;
            Json original = {{"request_id", "shutdown:" + a->id}, {"epoch", a->epoch}, {"_internal", true}};
            Json request = {{"op", "checkpoint"},    {"world", a->world}, {"domain", a->id},
                            {"epoch", a->epoch},     {"host", host},      {"boot", boot},
                            {"tick", a->state->tick}, {"wake_tick", a->state->wake_tick}, {"version",a->state->version},{"clock_age_msec",std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now()-a->last_tick).count()}};
            ++background;
            a->waiting = true;
            {
                std::lock_guard<std::mutex> queue(io_mutex);
                io.push_back({std::move(request), a, std::move(original)});
            }
            io_cv.notify_one();
        }
    }
    {
        std::unique_lock<std::mutex> lock(drain_mutex);
        while (background != 0)
            drained.wait_for(lock, std::chrono::milliseconds(10));
    }
    running = false;
    ready_cv.notify_all();
    io_cv.notify_all();
    for (auto &t : workers)
        if (t.joinable())
            t.join();
    for (auto &t : io_threads)
        if (t.joinable())
            t.join();
    workers.clear();
    io_threads.clear();
}
} // namespace ew

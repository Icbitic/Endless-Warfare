#include "runtime.hpp"
#include "activity.hpp"
#include "content_rules.hpp"
#include <cstdlib>
#include <iostream>
#include <random>
#include <set>
#include <stdexcept>
using ew::Json;
static void require(bool condition, const char *message) {
    if (!condition)
        throw std::runtime_error(message);
}
template <class F> static void rejects(F action, const char *message) {
    bool failed = false;
    try {
        action();
    } catch (const std::exception &) {
        failed = true;
    }
    require(failed, message);
}
static Json command(int tile, int x = -7, int y = -33) {
    return {{"ground", 0}, {"command", {{"type", "place_tile"}, {"position", {x, y}}, {"tile", tile}}}};
}
static Json run_command(ew::DomainState &state, const Json &r) {
    auto delta = ew::prepare_command(state, r);
    delta.apply(state);
    return delta.receipt();
}
static void unit_tests() {
    ew::DomainState activity;
    require(ew::ActivityPolicy::can_sleep(activity), "empty domains can leave residency");
    activity.set_entity(ew::Entity{"worker", {0,0}, {}, false});
    require(activity.requires_simulation() && !ew::ActivityPolicy::can_sleep(activity), "autonomous entities pin simulation independently of requests");
    require(ew::ActivityPolicy::due(activity,35000), "simulation remains due past the old 30-second request timeout");
    ew::ActivityPolicy::advance(activity,35000);
    require(activity.tick == 4, "continuous catch-up is bounded");
    activity.set_entity(ew::Entity{"worker", {0,0}, {}, true});
    require(!activity.requires_simulation(), "frozen entities release continuous work");
    activity.set_edit({0,0,5},int(ew::Tile::YOUNG_CROPS));
    require(activity.requires_simulation(), "content capabilities keep growing cells active");
    activity.set_edit({0,0,5},int(ew::Tile::RIPE_CROPS));
    require(!activity.requires_simulation(), "finished growth releases activity without scanning actor state");
    activity.wake_tick = activity.tick + 100;
    require(!ew::ActivityPolicy::due(activity,4999) && !ew::ActivityPolicy::can_sleep(activity), "scheduled work sleeps until due and retains its actor");
    require(ew::ActivityPolicy::due(activity,5000), "logical wake deadline is independent of incoming requests");
    ew::ActivityPolicy::advance(activity,5000);
    require(activity.wake_tick == -1 && ew::ActivityPolicy::can_sleep(activity), "consumed wake allows normal idle eviction");

    require(ew::chunk_coordinate(-1) == -1 && ew::chunk_coordinate(-32) == -1 &&
                ew::chunk_coordinate(-33) == -2,
            "chunk division floors negatives");
    std::mt19937 rng(12345);
    ew::DomainState random;
    for (int i = 0; i < 3000; ++i) {
        int x = int(rng() % 100000) - 50000, y = int(rng() % 100000) - 50000;
        run_command(random, command(int(ew::Tile::CLEAN_FLOOR), x, y));
        require(random.edits.at({x, y, 2}) == int(ew::Tile::CLEAN_FLOOR), "randomized edit isolation");
    }
    auto before = random.edits.size();
    auto prepared = ew::prepare_command(random, command(int(ew::Tile::WALL), 999999, -999999));
    require(random.edits.size() == before && prepared.edits.size() == 6,
            "preparing changes never mutates committed state");
    ew::DomainState state;
    run_command(state, command(int(ew::Tile::CLEAN_FLOOR)));
    require(state.edits.at({-7, -33, 2}) == int(ew::Tile::CLEAN_FLOOR), "negative-coordinate floor edit");
    auto wall = run_command(state, command(int(ew::Tile::WALL)));
    require(wall["changes"].size() == 6 && state.edits.at({-7, -33, 2}) == -1,
            "wall clears overlays atomically");
    rejects([&] { run_command(state, command(0)); }, "construction cannot mutate coastline");
    auto water = command(int(ew::Tile::CLEAN_FLOOR));
    water["ground"] = 1;
    rejects([&] { run_command(state, water); }, "floor requires land");
    water["command"]["tile"] = int(ew::Tile::BRIDGE);
    run_command(state, water);
    for (int tile = 0; tile < int(ew::ContentRules.size()); ++tile) {
        auto placement = command(int(ew::Tile::CLEAN_FLOOR), 123, 456);
        placement["ground"] = tile;
        if (ew::has_flag(tile, ew::ContentFlag::SUPPORTS_OBJECTS)) {
            ew::DomainState fresh;
            run_command(fresh, placement);
        } else {
            rejects([&] { run_command(state, placement); }, "non-buildable substrate rejects construction");
        }
    }
    for (const Json &invalid_ground : {Json(-1), Json(ew::ContentRules.size()), Json(uint64_t(1) << 32), Json(UINT64_MAX), Json(0.5), Json("0")}) {
        auto placement = command(int(ew::Tile::BRIDGE), 124, 456);
        placement["ground"] = invalid_ground;
        rejects([&] { run_command(state, placement); }, "unknown ground cannot grant bridge construction");
    }
    rejects([&] { run_command(state, command(int(ew::ContentRules.size()))); }, "unknown tile rejected");
    auto invalid = command(int(ew::Tile::CLEAN_FLOOR));
    invalid["command"]["position"] = {1e30, 0};
    rejects([&] { run_command(state, invalid); }, "oversized coordinate rejected");
    invalid["command"]["position"] = {UINT64_MAX, 0};
    rejects([&] { run_command(state, invalid); }, "unsigned coordinates cannot wrap into the world");
    Json spawn = {
        {"command",
         {{"type", "spawn_entity"}, {"id", "cargo"}, {"position", {0, 0}}, {"inventory", {{"wood", 7}}}}}};
    rejects([&] { run_command(state, spawn); }, "spawn requires administrator");
    spawn["admin"] = true;
    run_command(state, spawn);
    require(state.entities.at("cargo").inventory.at("wood") == 7, "inventory preserved");
    rejects([&] { run_command(state, spawn); }, "duplicate entity rejected");
    spawn["command"]["id"] = "invalid";
    spawn["command"]["inventory"]["wood"] = -1;
    rejects([&] { run_command(state, spawn); }, "negative inventory rejected");
}
static std::vector<Json> drain(ew::Runtime &runtime, size_t expected) {
    std::vector<Json> result;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(30);
    while (result.size() < expected && std::chrono::steady_clock::now() < deadline) {
        auto batch = runtime.poll();
        result.insert(result.end(), batch.begin(), batch.end());
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
    }
    require(result.size() == expected, "native runtime request deadline");
    return result;
}
static void execute_sql(PGconn *c, const std::string &query,
                        const std::vector<std::string> &parameters = {}) {
    std::vector<const char *> values;
    for (const auto &p : parameters)
        values.push_back(p.c_str());
    PGresult *r =
        PQexecParams(c, query.c_str(), int(values.size()), nullptr, values.data(), nullptr, nullptr, 0);
    const bool ok = r && (PQresultStatus(r) == PGRES_TUPLES_OK || PQresultStatus(r) == PGRES_COMMAND_OK);
    std::string error = ok ? "" : PQerrorMessage(c);
    if (r)
        PQclear(r);
    require(ok, error.c_str());
}
static void sql(const std::string &dsn, const std::string &query,
                const std::vector<std::string> &parameters = {}) {
    std::unique_ptr<PGconn, decltype(&PQfinish)> c(PQconnectdb(dsn.c_str()), PQfinish);
    execute_sql(c.get(), query, parameters);
}
static void connection_failure_test(const std::string &dsn, const std::string &world) {
    const std::string application = "disconnect-" + world;
    ew::Store disconnected(dsn + " application_name=" + application);
    disconnected.execute({{"op", "manifest"}, {"world", world}});
    sql(dsn, "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name=$1",
        {application});
    bool unavailable = false;
    try {
        disconnected.execute({{"op", "manifest"}, {"world", world}});
    } catch (const ew::Failure &e) {
        auto response = ew::failure(e);
        unavailable = response["code"] == "unavailable" && response["retryable"] == true;
    }
    require(unavailable, "terminated PostgreSQL sessions return a retryable unavailable error");
    ew::Store reconnected(dsn);
    require(reconnected.execute({{"op", "manifest"}, {"world", world}})["test"] == 1,
            "reconnecting after storage failure preserves durable data");
}
static void overload_tests(const std::string &dsn, const std::string &world, ew::Store &store,
                           ew::Runtime &runtime) {
    const std::string domain = "island:overload";
    store.execute({{"op", "ensure"}, {"world", world}, {"domain", domain}, {"destination_host", "native-a"}});
    auto request = [&](int x, const std::string &id) {
        auto r = command(int(ew::Tile::CLEAN_FLOOR), x, 23);
        r.update({{"op", "actor"},
                  {"action", "command"},
                  {"world", world},
                  {"domain", domain},
                  {"epoch", 1},
                  {"admin", true},
                  {"player", "overload"},
                  {"command_id", id},
                  {"request_id", id}});
        return r;
    };
    require(runtime.submit(request(199999, "overload-warm")), "overload actor warms");
    require(drain(runtime, 1)[0]["ok"] == true, "overload warm command commits");
    const auto started = std::chrono::steady_clock::now();
    size_t accepted_total = 0, rejected_total = 0;
    int waves = 0;
    do {
        // A row lock creates actual storage pressure without test hooks in the
        // runtime. Read-only work on another island must still complete.
        std::unique_ptr<PGconn, decltype(&PQfinish)> blocker(PQconnectdb(dsn.c_str()), PQfinish);
        execute_sql(blocker.get(), "BEGIN");
        execute_sql(blocker.get(), "SELECT id FROM domains WHERE world=$1 AND id=$2 FOR UPDATE",
                    {world, domain});
        std::set<std::string> admitted;
        for (int i = 0; i < 512; ++i) {
            const std::string id = "overload-" + std::to_string(waves) + ":" + std::to_string(i);
            if (runtime.submit(request(200000 + waves * 512 + i, id)))
                admitted.insert(id);
            else
                ++rejected_total;
        }
        require(admitted.size() >= 256 && admitted.size() <= 258,
                "hot-island admission remains bounded under sustained pressure");
        const std::string healthy = "healthy-" + std::to_string(waves);
        require(runtime.submit({{"op", "actor"},
                                {"action", "snapshot"},
                                {"world", world},
                                {"domain", "island:1"},
                                {"epoch", 1},
                                {"request_id", healthy}}),
                "another island can admit work while the hot island is full");
        const std::string heartbeat = "overload-heartbeat-" + std::to_string(waves);
        require(runtime.submit({{"op", "heartbeat"},
                                {"world", world},
                                {"host", "native-a"},
                                {"boot", "native-a"},
                                {"request_id", heartbeat}}),
                "lease renewal is admitted while an island is locked");
        std::set<std::string> responsive{healthy, heartbeat};
        for (const auto &reply : drain(runtime, 2))
            require(reply["ok"] == true && responsive.erase(reply["request_id"].get<std::string>()) == 1,
                    "another island and host renewal complete before the hot island lock releases");
        execute_sql(blocker.get(), "COMMIT");
        auto completed = drain(runtime, admitted.size());
        for (const auto &r : completed)
            require(r["ok"] == true && admitted.erase(r["request_id"].get<std::string>()) == 1,
                    "every accepted overload command commits and completes exactly once");
        require(admitted.empty(), "no accepted overload commands are lost");
        accepted_total += completed.size();
        ++waves;
    } while (waves < 6 || std::chrono::steady_clock::now() - started < std::chrono::seconds(2));
    auto state = store.load(
        {{"world", world}, {"domain", domain}, {"host", "native-a"}, {"boot", "native-a"}, {"epoch", 1}});
    require(rejected_total > 0 && state->version == int64_t(accepted_total + 1) &&
                state->edits.size() == accepted_total + 1,
            "repeated overload preserves exactly the accepted durable commands");
    std::cout << "NATIVE_OVERLOAD_RESULT: PASS "
              << Json({{"waves", waves}, {"committed", accepted_total}, {"rejected", rejected_total}}).dump()
              << "\n";
}
static void scale_tests(const std::string &dsn, const std::string &world, ew::Store &store,
                        ew::Runtime &runtime) {
    store.execute(
        {{"op", "ensure"}, {"world", world}, {"domain", "island:scale"}, {"destination_host", "native-a"}});
    sql(dsn,
        "INSERT INTO tile_edits SELECT $1,'island:scale',i::text||':0:2',i,0,2,i/32,0,5 FROM "
        "generate_series(0,99999) i",
        {world});
    auto map_page = store.execute({{"op","map_summary"},{"world",world},{"bounds",{0,0,1024,32}}});
    size_t map_rows = 0;
    const auto map_revision = map_page["revision"];
    for (;;) {
        require(map_page["records"].size() <= ew::protocol::MAP_PAGE && map_page.dump().size() < ew::protocol::REQUEST_BYTES,
                "map pages obey record and byte budgets");
        map_rows += map_page["records"].size();
        if (map_page["complete"] == true) break;
        map_page = store.execute({{"op","map_summary"},{"world",world},{"bounds",{0,0,1024,32}},
                                  {"cursor",map_page["next_cursor"]},{"revision",map_revision}});
    }
    require(map_rows == 1152, "stable spatial cursor traversal keeps every edit across multiple domains");
    sql(dsn,
        "INSERT INTO entities SELECT "
        "$1,'scale-'||i,'island:scale',jsonb_build_object('id','scale-'||i,'position',jsonb_build_array(i,0),"
        "'inventory',jsonb_build_object('wood',i),'frozen',false) FROM generate_series(0,1999) i",
        {world});
    auto page = store.execute({{"op", "snapshot"},
                               {"world", world},
                               {"domain", "island:scale"},
                               {"host", "native-a"},
                               {"boot", "native-a"},
                               {"epoch", 1}});
    require(page["state"]["edits"].size() == 1024 && page["state"]["entities"].size() == 8 &&
                page.contains("next_edit_cursor") && page.contains("next_entity_cursor"),
            "large inspection is paginated");
    require(page.dump().size() < ew::protocol::REQUEST_BYTES, "inspection below frame budget");
    Json escaped = Json::object();
    for (int i = 0; i < 256; ++i)
        escaped[std::string(120, '\x01') + std::to_string(i)] = 1000000000;
    for (int i = 0; i < 8; ++i) {
        auto data = ew::entity_json(ew::parse_entity(
            {{"id", "!escaped-" + std::to_string(i)}, {"position", {0, 0}}, {"inventory", escaped}}));
        sql(dsn, "INSERT INTO entities VALUES($1,$2,'island:scale',$3::jsonb)",
            {world, "!escaped-" + std::to_string(i), data.dump()});
    }
    auto escaped_page = store.execute({{"op", "snapshot"},
                                       {"world", world},
                                       {"domain", "island:scale"},
                                       {"host", "native-a"},
                                       {"boot", "native-a"},
                                       {"epoch", 1}});
    require(escaped_page.dump().size() < ew::protocol::REQUEST_BYTES &&
                escaped_page.contains("next_entity_cursor"),
            "JSON escaping cannot bypass the byte page budget");
    sql(dsn, "DELETE FROM entities WHERE world=$1 AND id LIKE '!escaped-%'", {world});
    auto chunk = store.execute({{"op", "chunk_edits"},
                                {"world", world},
                                {"domain", "island:scale"},
                                {"host", "native-a"},
                                {"boot", "native-a"},
                                {"epoch", 1},
                                {"chunk", {1, 0}}});
    require(chunk["state"]["edits"].size() == 32, "chunk query reads only its indexed records");
    auto request = [&](int x, const std::string &id) {
        auto r = command(int(ew::Tile::CLEAN_FLOOR), x, 0);
        r.update({{"op", "actor"},
                  {"action", "command"},
                  {"world", world},
                  {"domain", "island:scale"},
                  {"epoch", 1},
                  {"admin", true},
                  {"player", "scale"},
                  {"command_id", id},
                  {"request_id", id}});
        require(runtime.submit(r), "scale request admitted");
        return drain(runtime, 1)[0];
    };
    size_t maximum = 0;
    const auto started = std::chrono::steady_clock::now();
    auto first = request(100001, "scale-first");
    require(first["ok"] == true, first.dump().c_str());
    auto duplicate = request(100001, "scale-first");
    require(duplicate["value"]["result"] == first["value"]["result"] &&
                duplicate["value"]["version"] == first["value"]["version"],
            "lost acknowledgement retry applies exactly once");
    for (int i = 0; i < 100; ++i) {
        auto result = request(100002 + i, "scale-" + std::to_string(i));
        require(result["ok"] == true, result.dump().c_str());
        maximum = std::max(maximum, result.dump().size());
    }
    require(maximum < 1024, "100000 edits do not enlarge command responses");
    // A database failure after record insertion must roll back state, version,
    // command receipt and outbox together. The same ID remains safe to retry.
    sql(dsn, "ALTER TABLE tile_edits ADD CONSTRAINT injected_failure CHECK(x != 987654)");
    auto failed = request(987654, "rollback");
    require(failed["ok"] == false && failed["code"] == "internal", "injected storage failure is reported");
    auto rolled_back = store.execute({{"op", "chunk_edits"},
                                      {"world", world},
                                      {"domain", "island:scale"},
                                      {"host", "native-a"},
                                      {"boot", "native-a"},
                                      {"epoch", 1},
                                      {"chunk", {987654 / 32, 0}}});
    require(rolled_back["state"]["edits"].empty() && rolled_back["version"] == 101,
            "failed transaction has no partial durable state");
    sql(dsn, "ALTER TABLE tile_edits DROP CONSTRAINT injected_failure");
    require(request(987654, "rollback")["ok"] == true, "failed command can retry after recovery");
    sql(dsn, "UPDATE domains SET version=version+1 WHERE world=$1 AND id='island:scale'", {world});
    require(request(100200, "external-change")["ok"] == true,
            "resident actors reconcile external transfer/version changes");
    auto resident = store.load({{"world", world},
                                {"domain", "island:scale"},
                                {"host", "native-a"},
                                {"boot", "native-a"},
                                {"epoch", 1}});
    require(resident->edits.size() == 100103 && resident->entities.size() == 2000,
            "incremental persistence preserves unrelated records");
    const auto ms =
        std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - started)
            .count();
    std::cout << "NATIVE_SCALE_RESULT: PASS "
              << Json({{"initial_edits", 100000},
                       {"entities", 2000},
                       {"max_command_reply_bytes", maximum},
                       {"workload_ms", ms}})
                     .dump()
              << "\n";
}
static void database_tests(const std::string &dsn) {
    const std::string world =
        "native-test-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count());
    ew::Store store(dsn);
    store.initialize();
    auto db = [&](Json r) {
        r["world"] = world;
        return store.execute(r);
    };
    db({{"op", "world"}, {"manifest", {{"test", 1}}}});
    connection_failure_test(dsn, world);
    std::atomic<int> registrations{0};
    std::vector<std::thread> contenders;
    for (const std::string boot : {"boot-a", "boot-b"})
        contenders.emplace_back([&, boot] {
            try {
                ew::Store separate(dsn);
                separate.execute({{"op", "register"},
                                  {"world", world},
                                  {"host", "racing-host"},
                                  {"boot", boot},
                                  {"endpoint", {{"address", "127.0.0.1"}, {"port", 1}}}});
                ++registrations;
            } catch (const std::exception &) {
            }
        });
    for (auto &thread : contenders)
        thread.join();
    require(registrations == 1, "simultaneous boots cannot take over a live host ID");
    const Json homes = Json::array({{{"island", "home-a"}, {"center", {0, 0}}, {"archipelago", "0:0"}}});
    auto claimed = db({{"op", "claim"}, {"player", "player-a"}, {"page", 0}, {"candidates", homes}});
    require(claimed["island"] == "home-a", "claim chooses an unused home");
    auto exhausted = db({{"op", "claim"}, {"player", "player-b"}, {"page", 0}, {"candidates", homes}});
    require(exhausted["next_page"] == 1, "exhausted planning cursor persists");
    auto stale = db({{"op", "claim"}, {"player", "player-b"}, {"page", 0}, {"candidates", homes}});
    require(stale["next_page"] == 1, "another gateway follows persisted planning cursor");
    auto returning =
        db({{"op", "claim"}, {"player", "player-a"}, {"page", 0}, {"candidates", Json::array()}});
    require(returning == claimed, "returning identities retain homes across planning pages");
    auto fresh = db({{"op", "claim"},
                     {"player", "player-b"},
                     {"page", 1},
                     {"candidates", Json::array({{{"island", "home-b"}, {"center", {32, 0}}}})}});
    require(fresh["island"] == "home-b", "claims expand beyond the initial planning area");
    for (const auto &host : {"native-a", "native-b"})
        db({{"op", "register"},
            {"host", host},
            {"boot", host},
            {"endpoint", {{"address", "127.0.0.1"}, {"port", 1}}}});
    for (int i = 0; i < 16; ++i)
        db({{"op", "ensure"}, {"domain", "island:" + std::to_string(i)}, {"destination_host", "native-a"}});
    db({{"op","register"},{"host","scheduled-old"},{"boot","old"},{"endpoint",{{"address","127.0.0.1"},{"port",1}}}});
    db({{"op","ensure"},{"domain","island:scheduled"},{"destination_host","scheduled-old"}});
    db({{"op","checkpoint"},{"domain","island:scheduled"},{"epoch",1},{"host","scheduled-old"},{"boot","old"},{"tick",100},{"wake_tick",110},{"clock_age_msec",0}});
    sql(dsn,"UPDATE domains SET clock_at=clock_timestamp()-interval '1 second' WHERE world=$1 AND id='island:scheduled'",{world});
    sql(dsn,"UPDATE hosts SET expires=clock_timestamp()-interval '1 second' WHERE world=$1 AND id='scheduled-old'",{world});
    auto orphaned = db({{"op","orphaned_activity"}});
    require(orphaned["domains"].size() == 1 && orphaned["domains"][0]["id"] == "island:scheduled", "due persisted work is discoverable after its host dies");
    auto scheduled_owner = db({{"op","ensure"},{"domain","island:scheduled"}});
    auto awake = store.load({{"world",world},{"domain","island:scheduled"},{"epoch",scheduled_owner["epoch"]},
                            {"host",scheduled_owner["host"]},{"boot",scheduled_owner["boot"]}});
    require(awake->wake_tick == 110 && awake->tick >= 109, "overdue wakes resume without repeating the pre-crash delay");
    auto discovery = db({{"op","active_domains"},{"host",scheduled_owner["host"]},{"boot",scheduled_owner["boot"]}});
    require(!discovery["domains"].empty(), "a new host discovers due work independently of player traffic");
    ew::Runtime resumed;
    resumed.start({{"dsn",dsn},{"host",scheduled_owner["host"]},{"boot",scheduled_owner["boot"]},{"workers",1}});
    require(resumed.submit({{"op","actor"},{"action","wake"},{"world",world},{"domain","island:scheduled"},
                           {"epoch",scheduled_owner["epoch"]},{"version",scheduled_owner["version"]},{"request_id","restart-wake"}}), "restart discovery admits a wake independently of construction or terrain");
    require(drain(resumed,1)[0]["ok"] == true, "discovered work activates through the actor scheduler");
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
    resumed.stop();
    auto completed_wake = db({{"op","snapshot"},{"domain","island:scheduled"},{"epoch",scheduled_owner["epoch"]},
                              {"host",scheduled_owner["host"]},{"boot",scheduled_owner["boot"]}});
    require(completed_wake["wake_tick"] == -1, "overdue work wakes and checkpoints without player traffic");
    db({{"op","ensure"},{"domain","island:future"},{"destination_host","native-a"}});
    db({{"op","checkpoint"},{"domain","island:future"},{"epoch",1},{"host","native-a"},{"boot","native-a"},
        {"tick",100},{"wake_tick",1000},{"clock_age_msec",2000}});
    auto future = store.load({{"world",world},{"domain","island:future"},{"epoch",1},{"host","native-a"},{"boot","native-a"}});
    require(future->tick >= 140 && future->tick < 1000, "future wake restores elapsed idle time instead of restarting its delay");
    std::atomic<bool> renewing{true};
    std::thread renewal([&] {
        ew::Store leases(dsn);
        while (renewing) {
            for (const auto *h : {"native-a", "native-b"}) {
                try {
                    leases.execute({{"op", "heartbeat"}, {"world", world}, {"host", h}, {"boot", h}});
                } catch (const ew::Failure &e) {
                    std::cerr << "LEASE_TEST_ERROR: " << e.what() << "\n";
                }
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(250));
        }
    });
    struct Join {
        std::atomic<bool> &running;
        std::thread &thread;
        ~Join() {
            running = false;
            thread.join();
        }
    } join{renewing, renewal};
    ew::Runtime runtime;
    runtime.start({{"dsn", dsn}, {"host", "native-a"}, {"boot", "native-a"}, {"workers", 2}});
    // More actors than cores, with concurrent producers and no lost increments.
    std::atomic<int> submitted{0};
    std::vector<std::thread> producers;
    for (int producer = 0; producer < 8; ++producer)
        producers.emplace_back([&, producer] {
            for (int island = 0; island < 16; ++island) {
                auto r = command(int(ew::Tile::CLEAN_FLOOR), producer, island);
                r["op"] = "actor";
                r["action"] = "command";
                r["domain"] = "island:" + std::to_string(island);
                r["world"] = world;
                r["epoch"] = 1;
                r["admin"] = true;
                r["player"] = "test";
                r["request_id"] = std::to_string(producer) + ":" + std::to_string(island);
                r["command_id"] = r["request_id"];
                if (runtime.submit(r))
                    ++submitted;
            }
        });
    for (auto &p : producers)
        p.join();
    require(submitted == 128, "bounded mailbox accepted workload");
    auto results = drain(runtime, 128);
    std::set<std::string> ids;
    for (const auto &r : results) {
        require(r["ok"] == true, r.value("error", std::string("native command failed")).c_str());
        ids.insert(r["request_id"]);
    }
    require(ids.size() == 128, "every concurrent producer completes exactly once");
    for (int i = 0; i < 16; ++i) {
        auto value = db({{"op", "snapshot"},
                         {"domain", "island:" + std::to_string(i)},
                         {"epoch", 1},
                         {"host", "native-a"},
                         {"boot", "native-a"}});
        require(value["version"] == 8 && value["state"]["edits"].size() == 8,
                "single-writer actors preserve every command");
    }
    sql(dsn,"INSERT INTO entities VALUES($1,'autonomous-arrival','island:7',"
        "'{\"id\":\"autonomous-arrival\",\"position\":[0,0],\"inventory\":{},\"frozen\":false}'::jsonb)",{world});
    sql(dsn,"UPDATE domains SET version=version+1 WHERE world=$1 AND id='island:7'",{world});
    bool reconciled = false;
    for (int attempt = 0; attempt < 40 && !reconciled; ++attempt) {
        runtime.submit({{"op","metrics"},{"request_id","autonomous-metrics"}});
        reconciled = drain(runtime,1)[0]["value"]["resident_entities"].get<int64_t>() >= 1;
        if (!reconciled) std::this_thread::sleep_for(std::chrono::milliseconds(100));
    }
    require(reconciled,"background checkpoints discover external activity without incoming actor requests");
    std::this_thread::sleep_for(std::chrono::milliseconds(1200));
    auto tick = db({{"op", "snapshot"},
                    {"domain", "island:0"},
                    {"epoch", 1},
                    {"host", "native-a"},
                    {"boot", "native-a"}})["state"]["tick"];
    require(tick.get<int64_t>() >= 10, "fixed ticks checkpoint independently of player commands");
    auto map = db({{"op","map_summary"},{"bounds",{-32,-32,64,64}}});
    require(map["complete"] == true && map["records"].size() == 128, "durable map view reads edits outside terrain subscriptions");
    auto unchanged = db({{"op","map_summary"},{"bounds",{-32,-32,64,64}},{"known_revision",map["revision"]}});
    require(unchanged["not_modified"] == true, "unchanged spatial summary avoids record retransmission");
    rejects([&] { db({{"op","map_summary"},{"bounds",{-32,-32,64,64}},{"revision","obsolete"}}); }, "map traversals reject mixed domain revisions");
    rejects([&] { db({{"op","map_summary"},{"bounds",{0,0,ew::protocol::MAP_SPAN+1,1}}}); }, "map work has a spatial admission bound");
    db({{"op","checkpoint"},{"domain","island:15"},{"epoch",1},{"host","native-a"},{"boot","native-a"},{"tick",100},{"wake_tick",400},{"clock_age_msec",0}});
    auto restored = store.load({{"world",world},{"domain","island:15"},{"epoch",1},{"host","native-a"},{"boot","native-a"}});
    require(restored->wake_tick == 400, "scheduled wake survives a fresh activation");
    auto moved =
        db({{"op", "migrate"}, {"admin", true}, {"domain", "island:0"}, {"destination_host", "native-b"}});
    require(moved["epoch"] == 2, "migration advances epoch");
    runtime.submit({{"op", "actor"},
                    {"action", "snapshot"},
                    {"world", world},
                    {"domain", "island:0"},
                    {"epoch", 1},
                    {"request_id", "stale"}});
    require(drain(runtime, 1)[0]["ok"] == false, "old worker fenced by database after migration");
    auto back =
        db({{"op", "migrate"}, {"admin", true}, {"domain", "island:0"}, {"destination_host", "native-a"}});
    require(back["epoch"] == 3, "return migration retains monotonic epoch");
    auto snapshot = [&](int epoch, const char *id) {
        require(runtime.submit({{"op", "actor"},
                                {"action", "snapshot"},
                                {"world", world},
                                {"domain", "island:0"},
                                {"epoch", epoch},
                                {"request_id", id}}),
                "snapshot admitted");
        return drain(runtime, 1)[0];
    };
    require(snapshot(3, "current")["ok"] == true, "new owner epoch reloads on its previous host");
    require(snapshot(2, "delayed")["ok"] == false, "delayed older epoch is rejected");
    require(snapshot(3, "still-current")["ok"] == true, "delayed request cannot fence a newer actor epoch");
    scale_tests(dsn, world, store, runtime);
    overload_tests(dsn, world, store, runtime);
    size_t accepted = 0;
    for (size_t i = 0; i < 4200; ++i)
        if (runtime.submit({{"op", "metrics"}, {"request_id", std::to_string(i)}}))
            ++accepted;
    require(accepted == 4096, "admission bounds completed but unconsumed output");
    require(drain(runtime, accepted).size() == accepted, "accepted output is never silently dropped");
    for (int i = 0; i < 64; ++i)
        require(runtime.submit({{"op", "actor"},
                                {"action", "snapshot"},
                                {"world", world},
                                {"domain", "island:0"},
                                {"epoch", 3},
                                {"request_id", "shutdown-" + std::to_string(i)}}),
                "shutdown workload admitted");
    runtime.stop();
    require(drain(runtime, 64).size() == 64, "shutdown drains accepted work before destroying executors");
    std::cout << "NATIVE_DATABASE_RESULT: PASS (16 actors, 2 workers, 8 concurrent producers, 128 durable "
                 "commands)\n";
}
int main() {
    try {
        unit_tests();
        std::cout << "NATIVE_UNIT_RESULT: PASS\n";
        if (const char *dsn = std::getenv("EW_TEST_DSN"))
            database_tests(dsn);
        return 0;
    } catch (const std::exception &e) {
        std::cerr << "NATIVE_TEST_FAILED: " << e.what() << "\n";
        return 1;
    }
}

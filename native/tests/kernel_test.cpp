#include "runtime.hpp"
#include "tile_rules.hpp"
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
    rejects([&] { run_command(state, command(int(ew::TileLayers.size()))); }, "unknown tile rejected");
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
static void sql(const std::string &dsn, const std::string &query,
                const std::vector<std::string> &parameters = {}) {
    PGconn *c = PQconnectdb(dsn.c_str());
    std::vector<const char *> values;
    for (const auto &p : parameters)
        values.push_back(p.c_str());
    PGresult *r =
        PQexecParams(c, query.c_str(), int(values.size()), nullptr, values.data(), nullptr, nullptr, 0);
    const bool ok = r && (PQresultStatus(r) == PGRES_TUPLES_OK || PQresultStatus(r) == PGRES_COMMAND_OK);
    std::string error = ok ? "" : PQerrorMessage(c);
    if (r)
        PQclear(r);
    PQfinish(c);
    require(ok, error.c_str());
}
static void scale_tests(const std::string &dsn, const std::string &world, ew::Store &store,
                        ew::Runtime &runtime) {
    store.execute(
        {{"op", "ensure"}, {"world", world}, {"domain", "island:scale"}, {"destination_host", "native-a"}});
    sql(dsn,
        "INSERT INTO tile_edits SELECT $1,'island:scale',i::text||':0:2',i,0,2,i/32,0,5 FROM "
        "generate_series(0,99999) i",
        {world});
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
    std::this_thread::sleep_for(std::chrono::milliseconds(1200));
    auto tick = db({{"op", "snapshot"},
                    {"domain", "island:0"},
                    {"epoch", 1},
                    {"host", "native-a"},
                    {"boot", "native-a"}})["state"]["tick"];
    require(tick.get<int64_t>() >= 10, "fixed ticks checkpoint independently of player commands");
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

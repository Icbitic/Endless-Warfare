#include "runtime.hpp"
#include "tile_rules.hpp"
#include <cstdlib>
#include <iostream>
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
static void unit_tests() {
    auto state = ew::empty_state();
    ew::apply_command(state, command(int(ew::Tile::CLEAN_FLOOR)));
    require(state["edits"]["-7:-33:2"] == int(ew::Tile::CLEAN_FLOOR), "negative-coordinate floor edit");
    auto wall = ew::apply_command(state, command(int(ew::Tile::WALL)));
    require(wall["changes"].size() == 6 && state["edits"]["-7:-33:2"] == -1,
            "wall clears overlays atomically");
    rejects([&] { ew::apply_command(state, command(0)); }, "construction cannot mutate coastline");
    auto water = command(int(ew::Tile::CLEAN_FLOOR));
    water["ground"] = 1;
    rejects([&] { ew::apply_command(state, water); }, "floor requires land");
    water["command"]["tile"] = int(ew::Tile::BRIDGE);
    ew::apply_command(state, water);
    rejects([&] { ew::apply_command(state, command(int(ew::TileLayers.size()))); }, "unknown tile rejected");
    auto invalid = command(int(ew::Tile::CLEAN_FLOOR));
    invalid["command"]["position"] = {1e30, 0};
    rejects([&] { ew::apply_command(state, invalid); }, "oversized coordinate rejected");
    Json spawn = {
        {"command",
         {{"type", "spawn_entity"}, {"id", "cargo"}, {"position", {0, 0}}, {"inventory", {{"wood", 7}}}}}};
    rejects([&] { ew::apply_command(state, spawn); }, "spawn requires administrator");
    spawn["admin"] = true;
    ew::apply_command(state, spawn);
    require(state["entities"]["cargo"]["inventory"]["wood"] == 7, "inventory preserved");
    rejects([&] { ew::apply_command(state, spawn); }, "duplicate entity rejected");
    spawn["command"]["id"] = "invalid";
    spawn["command"]["inventory"]["wood"] = -1;
    rejects([&] { ew::apply_command(state, spawn); }, "negative inventory rejected");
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
        auto value = db({{"op", "load"},
                         {"domain", "island:" + std::to_string(i)},
                         {"epoch", 1},
                         {"host", "native-a"},
                         {"boot", "native-a"}});
        require(value["version"] == 8 && value["state"]["edits"].size() == 8,
                "single-writer actors preserve every command");
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(1200));
    auto tick = db({{"op", "load"},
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
    size_t accepted = 0;
    for (size_t i = 0; i < 4200; ++i)
        if (runtime.submit({{"op", "metrics"}, {"request_id", std::to_string(i)}}))
            ++accepted;
    require(accepted == 4096, "admission bounds completed but unconsumed output");
    require(drain(runtime, accepted).size() == accepted, "accepted output is never silently dropped");
    runtime.stop();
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

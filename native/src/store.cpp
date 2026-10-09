#include "store.hpp"
#include "schema.hpp"
#include "tile_rules.hpp"
#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace ew {
static int64_t number(const Json &v) {
    if (!v.is_number_integer())
        throw std::runtime_error("Integer required");
    return v.get<int64_t>();
}
static void position(const Json &p) {
    if (!p.is_array() || p.size() != 2 || !p[0].is_number_integer() || !p[1].is_number_integer() ||
        p[0].get<int64_t>() < -1000000000LL || p[0].get<int64_t>() > 1000000000LL ||
        p[1].get<int64_t>() < -1000000000LL || p[1].get<int64_t>() > 1000000000LL)
        throw std::runtime_error("Invalid cell");
}
static std::string text(const Json &v) {
    return v.get<std::string>();
}
Json empty_state() {
    return {{"tick", 0}, {"edits", Json::object()}, {"entities", Json::object()}};
}
Store::Store(const std::string &dsn) {
    connection = PQconnectdb(dsn.c_str());
    if (PQstatus(connection) != CONNECTION_OK) {
        std::string error = PQerrorMessage(connection);
        PQfinish(connection);
        connection = nullptr;
        throw std::runtime_error("PostgreSQL connection failed: " + error);
    }
    rows("SET statement_timeout='5s'; SET lock_timeout='2s'; SET idle_in_transaction_session_timeout='5s'; "
         "SET synchronous_commit=on");
}
Store::~Store() {
    if (connection)
        PQfinish(connection);
}
Json Store::rows(const std::string &sql, const std::vector<std::string> &p) {
    std::vector<const char *> values;
    for (const auto &v : p)
        values.push_back(v.c_str());
    PGresult *r = p.empty() ? PQexec(connection, sql.c_str())
                            : PQexecParams(connection, sql.c_str(), int(p.size()), nullptr, values.data(),
                                           nullptr, nullptr, 0);
    if (!r || (PQresultStatus(r) != PGRES_TUPLES_OK && PQresultStatus(r) != PGRES_COMMAND_OK)) {
        std::string error = r ? PQresultErrorMessage(r) : PQerrorMessage(connection);
        if (r)
            PQclear(r);
        throw std::runtime_error(error);
    }
    Json result = Json::array();
    for (int y = 0; y < PQntuples(r); ++y) {
        Json row = Json::object();
        for (int x = 0; x < PQnfields(r); ++x) {
            std::string name = PQfname(r, x), value = PQgetvalue(r, y, x);
            if (PQgetisnull(r, y, x))
                row[name] = nullptr;
            else if (PQftype(r, x) == 3802 || PQftype(r, x) == 114)
                row[name] = Json::parse(value);
            else if (PQftype(r, x) == 20 || PQftype(r, x) == 21 || PQftype(r, x) == 23)
                row[name] = std::stoll(value);
            else if (PQftype(r, x) == 16)
                row[name] = value == "t";
            else
                row[name] = value;
        }
        result.push_back(std::move(row));
    }
    PQclear(r);
    return result;
}
void Store::initialize() {
    rows("BEGIN");
    try {
        rows("SELECT pg_advisory_xact_lock(hashtextextended('endless-world-schema',0))");
        rows(SCHEMA);
        rows("COMMIT");
    } catch (...) {
        rows("ROLLBACK");
        throw;
    }
}
Json Store::domain(const std::string &id, bool lock) {
    const auto split = id.find('|');
    auto r = rows("SELECT d.*,d.lease_until>clock_timestamp() AND EXISTS(SELECT 1 FROM hosts h WHERE "
                  "h.world=d.world AND h.id=d.host AND h.boot=d.boot AND h.expires>clock_timestamp()) AS "
                  "live FROM domains d WHERE d.world=$1 AND d.id=$2" +
                      std::string(lock ? " FOR UPDATE OF d" : ""),
                  {id.substr(0, split), id.substr(split + 1)});
    if (r.empty())
        throw std::runtime_error("Unknown domain");
    return r[0];
}

Json apply_command(Json &state, const Json &r) {
    auto c = r.at("command");
    const auto type = c.at("type").get<std::string>();
    position(c.at("position"));
    Json changes = Json::array();
    if (type == "place_tile") {
        const int tile = int(number(c.at("tile")));
        const auto &layers = TileLayers;
        if (tile < 0 || tile >= int(layers.size()))
            throw std::runtime_error("Invalid tile");
        const auto x = c.at("position")[0].get<int64_t>(), y = c.at("position")[1].get<int64_t>();
        if (std::abs(x) > 1000000000LL || std::abs(y) > 1000000000LL)
            throw std::runtime_error("Invalid cell");
        // Coastlines are geographic ownership. Ordinary construction cannot create
        // or remove land across the fixed domain partition.
        if (layers[tile] == 0)
            throw std::runtime_error("Coastline editing is not supported");
        const std::string ground_key = std::to_string(x) + ":" + std::to_string(y) + ":0";
        const int ground = state["edits"].value(ground_key, r.at("ground").get<int>());
        if (ground == 1 && tile != int(Tile::BRIDGE))
            throw std::runtime_error("Construction requires land or a bridge");
        if (tile == int(Tile::WALL))
            for (int layer = 1; layer <= 5; ++layer) {
                auto key = std::to_string(x) + ":" + std::to_string(y) + ":" + std::to_string(layer);
                state["edits"][key] = -1;
                changes.push_back({x, y, layer, -1});
            }
        auto key = std::to_string(x) + ":" + std::to_string(y) + ":" + std::to_string(layers[tile]);
        if (state["edits"].size() >= 262144 && !state["edits"].contains(key))
            throw std::runtime_error("Domain edit budget exceeded");
        state["edits"][key] = tile;
        changes.push_back({x, y, layers[tile], tile});
    } else if (type == "spawn_entity") {
        if (!r.value("admin", false))
            throw std::runtime_error("Administrator required");
        const auto id = c.at("id").get<std::string>();
        if (id.empty() || id.size() > 128 || state["entities"].contains(id))
            throw std::runtime_error("Invalid or duplicate entity");
        auto inventory = c.value("inventory", Json::object());
        if (!inventory.is_object() || inventory.size() > 256)
            throw std::runtime_error("Invalid inventory");
        for (auto it = inventory.begin(); it != inventory.end(); ++it)
            if (it.key().empty() || it.key().size() > 128 || !it.value().is_number_integer() ||
                it.value().get<int64_t>() < 0 || it.value().get<int64_t>() > 1000000000LL)
                throw std::runtime_error("Invalid inventory entry");
        if (state["entities"].size() >= 100000)
            throw std::runtime_error("Domain entity budget exceeded");
        state["entities"][id] = {{"id", id},
                                 {"position", c.at("position")},
                                 {"inventory", c.value("inventory", Json::object())},
                                 {"frozen", false}};
    } else
        throw std::runtime_error("Unknown command");
    return {{"changes", changes}, {"tick", state["tick"]}};
}

Json Store::execute(const Json &r) {
    const std::string op = r.at("op"), world = r.value("world", std::string("ocean"));
    auto emit_change = [&](const Json &d, const Json &payload) {
        rows("INSERT INTO outbox(world,domain,version,payload) VALUES($1,$2,$3,$4::jsonb)",
             {world, text(d["id"]), std::to_string(number(d["version"])), payload.dump()});
    };
    rows("BEGIN");
    try {
        Json value = Json::object();
        if (op == "world") {
            rows("INSERT INTO worlds(id,manifest) VALUES($1,$2::jsonb) ON CONFLICT DO NOTHING",
                 {world, r.at("manifest").dump()});
            value = rows("SELECT manifest FROM worlds WHERE id=$1", {world})[0]["manifest"];
            if (value != r.at("manifest"))
                throw std::runtime_error("World recipe/build differs; use a new world ID");
        } else if (op == "manifest") {
            auto result = rows("SELECT manifest FROM worlds WHERE id=$1", {world});
            if (result.empty())
                throw std::runtime_error("World is not initialized");
            value = result[0]["manifest"];
        } else if (op == "register") {
            rows("SELECT pg_advisory_xact_lock(hashtextextended($1,0))",
                 {world + "|host|" + text(r["host"])});
            auto old = rows("SELECT boot,expires>clock_timestamp() AS live FROM hosts WHERE world=$1 AND "
                            "id=$2 FOR UPDATE",
                            {world, text(r["host"])});
            if (!old.empty() && old[0]["live"] == true && old[0]["boot"] != r["boot"])
                throw std::runtime_error("Host ID is already live");
            rows("INSERT INTO hosts VALUES($1,$2,$3,$4::jsonb,clock_timestamp()+interval '8 seconds') ON "
                 "CONFLICT(world,id) DO UPDATE SET "
                 "boot=EXCLUDED.boot,endpoint=EXCLUDED.endpoint,expires=EXCLUDED.expires",
                 {world, text(r["host"]), text(r["boot"]), r["endpoint"].dump()});
        } else if (op == "heartbeat") {
            auto updated = rows("UPDATE hosts SET expires=clock_timestamp()+interval '8 seconds' WHERE "
                                "world=$1 AND id=$2 AND boot=$3 AND expires>clock_timestamp() RETURNING id",
                                {world, text(r["host"]), text(r["boot"])});
            if (updated.empty())
                throw std::runtime_error("Host registration was fenced");
            rows("UPDATE domains SET lease_until=clock_timestamp()+interval '8 seconds' WHERE world=$1 AND "
                 "host=$2 AND boot=$3",
                 {world, text(r["host"]), text(r["boot"])});
        } else if (op == "claim") {
            // A per-world lock orders home allocation and avoids unique-index races.
            const auto planning = rows("SELECT claim_page FROM worlds WHERE id=$1 FOR UPDATE", {world});
            if (planning.empty())
                throw std::runtime_error("World is not initialized");
            auto existing =
                rows("SELECT home FROM players WHERE world=$1 AND id=$2", {world, text(r["player"])});
            if (!existing.empty())
                value = existing[0]["home"];
            else {
                const auto page = number(planning[0]["claim_page"]);
                if (r.value("page", int64_t{0}) != page)
                    value = {{"next_page", page}};
                else {
                    if (!r.at("candidates").is_array() || r["candidates"].size() > 4096)
                        throw std::runtime_error("Invalid home planning page");
                    auto available =
                        rows("SELECT c.value AS home FROM jsonb_array_elements($2::jsonb) WITH ORDINALITY AS "
                             "c(value,ordinal) WHERE NOT EXISTS(SELECT 1 FROM players p WHERE p.world=$1 AND "
                             "p.island=c.value->>'island') ORDER BY c.ordinal LIMIT 1",
                             {world, r["candidates"].dump()});
                    if (available.empty()) {
                        rows("UPDATE worlds SET claim_page=claim_page+1 WHERE id=$1", {world});
                        value = {{"next_page", page + 1}};
                    } else {
                        value = available[0]["home"];
                        rows("INSERT INTO players VALUES($1,$2,$3,$4::jsonb)",
                             {world, text(r["player"]), text(value["island"]), value.dump()});
                    }
                }
            }
        } else if (op == "ensure" || op == "migrate") {
            const auto id = text(r["domain"]);
            // Serialize first creation as well as reassignment of this domain.
            rows("SELECT pg_advisory_xact_lock(hashtextextended($1,0))", {world + "|" + id});
            auto found =
                rows("SELECT d.*,d.lease_until>clock_timestamp() AND EXISTS(SELECT 1 FROM hosts h WHERE "
                     "h.world=d.world AND h.id=d.host AND h.boot=d.boot AND h.expires>clock_timestamp()) AS "
                     "live FROM domains d WHERE d.world=$1 AND d.id=$2 FOR UPDATE OF d",
                     {world, id});
            if (op == "migrate" && !r.value("admin", false))
                throw std::runtime_error("Administrator required");
            if (found.empty() || found[0]["live"] != true || op == "migrate") {
                auto hosts =
                    rows("SELECT h.id,h.boot,h.endpoint FROM hosts h LEFT JOIN domains d ON d.world=h.world "
                         "AND d.host=h.id AND d.boot=h.boot WHERE h.world=$1 AND h.expires>clock_timestamp() "
                         "GROUP BY h.id,h.boot,h.endpoint ORDER BY count(d.id),h.id",
                         {world});
                if (hosts.empty())
                    throw std::runtime_error("No simulation hosts available");
                Json selected = hosts[0];
                if (r.contains("destination_host")) {
                    bool match = false;
                    for (const auto &h : hosts)
                        if (h["id"] == r["destination_host"]) {
                            selected = h;
                            match = true;
                        }
                    if (!match)
                        throw std::runtime_error("Destination host is unavailable");
                }
                if (found.empty())
                    rows("INSERT INTO domains(world,id,host,boot,lease_until,state) "
                         "VALUES($1,$2,$3,$4,clock_timestamp()+interval '8 seconds',$5::jsonb)",
                         {world, id, text(selected["id"]), text(selected["boot"]), empty_state().dump()});
                else
                    rows("UPDATE domains SET "
                         "host=$3,boot=$4,epoch=epoch+1,lease_until=clock_timestamp()+interval '8 seconds' "
                         "WHERE world=$1 AND id=$2",
                         {world, id, text(selected["id"]), text(selected["boot"])});
            }
            value = domain(world + "|" + id);
            value["endpoint"] = rows("SELECT endpoint FROM hosts WHERE world=$1 AND id=$2",
                                     {world, text(value["host"])})[0]["endpoint"];
            value.erase("state");
        } else if (op == "load") {
            value = domain(world + "|" + text(r["domain"]));
            if (value["live"] != true || value["host"] != r["host"] || value["boot"] != r["boot"] ||
                value["epoch"] != r["epoch"])
                throw std::runtime_error("Domain ownership was fenced");
            if (r.contains("command_id")) {
                auto previous = rows("SELECT result FROM commands WHERE world=$1 AND player=$2 AND id=$3",
                                     {world, text(r["player"]), text(r["command_id"])});
                if (!previous.empty()) {
                    value["duplicate"] = true;
                    value["result"] = previous[0]["result"];
                }
            }
        } else if (op == "commit") {
            auto d = domain(world + "|" + text(r["domain"]), true);
            if (d["live"] != true || d["host"] != r["host"] || d["boot"] != r["boot"] ||
                d["epoch"] != r["epoch"])
                throw std::runtime_error("Domain ownership was fenced");
            Json duplicate = Json::array();
            if (r.contains("command_id"))
                duplicate = rows("SELECT result FROM commands WHERE world=$1 AND player=$2 AND id=$3",
                                 {world, text(r["player"]), text(r["command_id"])});
            if (!duplicate.empty()) {
                value = d;
                value["result"] = duplicate[0]["result"];
            } else {
                if (d["version"] != r["version"]) {
                    value = d;
                    value["conflict"] = true;
                } else {
                    if (r.contains("command_id") && !r.value("admin", false)) {
                        auto claim = rows("SELECT island FROM players WHERE world=$1 AND id=$2",
                                          {world, text(r["player"])});
                        if (claim.empty() || "island:" + text(claim[0]["island"]) != text(r["domain"]))
                            throw std::runtime_error("This island belongs to another player");
                    }
                    if (r.value("spawn", false))
                        rows("INSERT INTO entities VALUES($1,$2,$3)",
                             {world, text(r["entity"]), text(r["domain"])});
                    value = rows(
                        "UPDATE domains SET "
                        "state=jsonb_set($3::jsonb,'{tick}',to_jsonb(GREATEST((state->>'tick')::bigint,($3::"
                        "jsonb->>'tick')::bigint))),version=version+1 WHERE world=$1 AND id=$2 RETURNING *",
                        {world, text(r["domain"]), r["state"].dump()})[0];
                    value["result"] = r.value("result", Json::object());
                    if (r.contains("command_id")) {
                        rows("INSERT INTO commands VALUES($1,$2,$3,$4,$5::jsonb)",
                             {world, text(r["player"]), text(r["command_id"]), text(r["domain"]),
                              value["result"].dump()});
                        emit_change(value, {{"kind", "domain_changed"},
                                            {"changes", value["result"].value("changes", Json::array())}});
                    }
                }
            }
        } else if (op == "checkpoint") {
            auto d = domain(world + "|" + text(r["domain"]), true);
            if (d["live"] != true || d["host"] != r["host"] || d["boot"] != r["boot"] ||
                d["epoch"] != r["epoch"])
                throw std::runtime_error("Domain ownership was fenced");
            value = rows("UPDATE domains SET "
                         "state=jsonb_set(state,'{tick}',to_jsonb(GREATEST((state->>'tick')::bigint,$3::"
                         "bigint))) WHERE world=$1 AND id=$2 RETURNING *",
                         {world, text(r["domain"]), std::to_string(number(r["tick"]))})[0];
        } else if (op == "prepare_transfer") {
            position(r.at("position"));
            rows("SELECT pg_advisory_xact_lock(hashtextextended($1,0))",
                 {world + "|transfer|" + text(r["transfer_id"])});
            auto existing =
                rows("SELECT * FROM transfers WHERE world=$1 AND id=$2", {world, text(r["transfer_id"])});
            if (!existing.empty()) {
                value = existing[0];
                if (value["source"] != r["domain"] || value["destination"] != r["destination"] ||
                    value["entity"] != r["entity"] || value["payload"]["position"] != r["position"])
                    throw std::runtime_error("Transfer ID already has different contents");
            } else {
                auto d = domain(world + "|" + text(r["domain"]), true);
                if (d["live"] != true || d["host"] != r["host"] || d["boot"] != r["boot"] ||
                    d["epoch"] != r["epoch"])
                    throw std::runtime_error("Domain ownership was fenced");
                if (d["version"] != r["version"]) {
                    value = d;
                    value["conflict"] = true;
                } else {
                    auto state = d["state"];
                    const auto entity = text(r["entity"]);
                    if (!state["entities"].contains(entity) ||
                        state["entities"][entity].value("frozen", false))
                        throw std::runtime_error("Entity unavailable for transfer");
                    Json payload = state["entities"][entity];
                    payload["position"] = r["position"];
                    state["entities"][entity]["frozen"] = true;
                    rows("UPDATE domains SET state=$3::jsonb,version=version+1 WHERE world=$1 AND id=$2",
                         {world, text(r["domain"]), state.dump()});
                    value =
                        rows("INSERT INTO transfers VALUES($1,$2,$3,$4,$5,'prepared',$6::jsonb) RETURNING *",
                             {world, text(r["transfer_id"]), text(r["domain"]), text(r["destination"]),
                              entity, payload.dump()})[0];
                }
            }
        } else if (op == "finish_transfer") {
            auto records = rows("SELECT * FROM transfers WHERE world=$1 AND id=$2 FOR UPDATE",
                                {world, text(r["transfer_id"])});
            if (records.empty())
                throw std::runtime_error("Unknown transfer");
            value = records[0];
            if (value["status"] != "committed") {
                const auto source = text(value["source"]), destination = text(value["destination"]),
                           entity = text(value["entity"]);
                // Fixed lock order prevents opposing transfers deadlocking.
                const auto first = std::min(source, destination), last = std::max(source, destination);
                auto a = domain(world + "|" + first, true), b = domain(world + "|" + last, true);
                Json from = source == first ? a : b, to = source == first ? b : a;
                if (from["live"] != true || to["live"] != true)
                    throw std::runtime_error("Transfer waits for domain recovery");
                auto owned =
                    rows("SELECT domain FROM entities WHERE world=$1 AND id=$2 FOR UPDATE", {world, entity});
                if (owned.empty() || owned[0]["domain"] != value["source"])
                    throw std::runtime_error("Entity ownership conflict");
                auto fs = from["state"], ts = to["state"];
                if (!fs["entities"].contains(entity) || !fs["entities"][entity].value("frozen", false) ||
                    ts["entities"].contains(entity))
                    throw std::runtime_error("Invalid prepared transfer state");
                fs["entities"].erase(entity);
                ts["entities"][entity] = value["payload"];
                ts["entities"][entity]["frozen"] = false;
                from =
                    rows("UPDATE domains SET "
                         "state=jsonb_set($3::jsonb,'{tick}',to_jsonb(GREATEST((state->>'tick')::bigint,($3::"
                         "jsonb->>'tick')::bigint))),version=version+1 WHERE world=$1 AND id=$2 RETURNING *",
                         {world, source, fs.dump()})[0];
                to =
                    rows("UPDATE domains SET "
                         "state=jsonb_set($3::jsonb,'{tick}',to_jsonb(GREATEST((state->>'tick')::bigint,($3::"
                         "jsonb->>'tick')::bigint))),version=version+1 WHERE world=$1 AND id=$2 RETURNING *",
                         {world, destination, ts.dump()})[0];
                rows("UPDATE entities SET domain=$3 WHERE world=$1 AND id=$2", {world, entity, destination});
                rows("UPDATE transfers SET status='committed' WHERE world=$1 AND id=$2",
                     {world, text(r["transfer_id"])});
                emit_change(from, {{"kind", "entity_left"}, {"entity", entity}});
                emit_change(to, {{"kind", "entity_arrived"}, {"entity", entity}});
                value["status"] = "committed";
            }
        } else if (op == "pending_transfers") {
            value = rows(
                "SELECT id,source,destination FROM transfers WHERE world=$1 AND status='prepared' LIMIT 64",
                {world});
        } else if (op == "outbox") {
            value = rows("SELECT o.id,o.domain,o.version,o.payload,d.epoch FROM outbox o JOIN domains d ON "
                         "d.world=o.world AND d.id=o.domain WHERE o.world=$1 AND d.host=$2 AND d.boot=$3 AND "
                         "d.lease_until>clock_timestamp() AND NOT o.delivered ORDER BY o.id LIMIT 64",
                         {world, text(r["host"]), text(r["boot"])});
        } else if (op == "ack") {
            rows("UPDATE outbox SET delivered=true WHERE world=$1 AND id=$2",
                 {world, std::to_string(number(r["id"]))});
        } else if (op == "domain_versions") {
            if (!r.at("domains").is_array() || r["domains"].size() > 4096)
                throw std::runtime_error("Invalid domain subscription batch");
            value = rows("SELECT id,epoch,version FROM domains WHERE world=$1 AND id IN (SELECT "
                         "jsonb_array_elements_text($2::jsonb))",
                         {world, r["domains"].dump()});
        } else if (op == "prune_outbox") {
            rows("DELETE FROM outbox WHERE world=$1 AND id IN (SELECT id FROM outbox WHERE world=$1 AND "
                 "delivered ORDER BY id LIMIT 1024)",
                 {world});
        } else if (op == "status") {
            value = {{"hosts", rows("SELECT id,boot,endpoint,expires>clock_timestamp() AS live FROM hosts "
                                    "WHERE world=$1 ORDER BY id",
                                    {world})},
                     {"domains", rows("SELECT id,host,boot,epoch,version,lease_until>clock_timestamp() AS "
                                      "live FROM domains WHERE world=$1 ORDER BY id LIMIT 4096",
                                      {world})},
                     {"transfers", rows("SELECT id,source,destination,entity,status FROM transfers WHERE "
                                        "world=$1 ORDER BY id LIMIT 4096",
                                        {world})}};
        } else
            throw std::runtime_error("Unknown storage operation");
        rows("COMMIT");
        return value;
    } catch (...) {
        rows("ROLLBACK");
        throw;
    }
}
} // namespace ew

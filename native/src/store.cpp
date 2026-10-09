#include "store.hpp"
#include "schema.hpp"
#include "tile_rules.hpp"
#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace ew {
static int64_t number(const Json &v) {
    if (!v.is_number_integer())
        throw Failure("invalid_request", "Integer required");
    return v.get<int64_t>();
}
static std::string text(const Json &v) {
    return v.get<std::string>();
}
Store::Store(const std::string &dsn) {
    connection = PQconnectdb(dsn.c_str());
    if (PQstatus(connection) != CONNECTION_OK) {
        std::string error = PQerrorMessage(connection);
        PQfinish(connection);
        connection = nullptr;
        throw Failure("unavailable", "PostgreSQL connection failed: " + error);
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
        const std::string state =
            r && PQresultErrorField(r, PG_DIAG_SQLSTATE) ? PQresultErrorField(r, PG_DIAG_SQLSTATE) : "08000";
        if (r)
            PQclear(r);
        const std::string code = state.substr(0, 2) == "08"                                 ? "unavailable"
                                 : state == "57014" || state == "55P03"                     ? "timeout"
                                 : state == "40001" || state == "40P01" || state == "23505" ? "conflict"
                                                                                            : "internal";
        throw Failure(code, error);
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
        auto registry = rows("SELECT to_regclass('storage_version') IS NOT NULL AS "
                             "versioned,to_regclass('worlds') IS NOT NULL AS initialized")[0];
        if (registry["versioned"] == true) {
            const auto versions = rows("SELECT version FROM storage_version");
            if (versions.size() != 1 || versions[0]["version"] != protocol::ARCHITECTURE)
                throw Failure("build_mismatch", "World storage build differs; start a fresh world");
        } else if (registry["initialized"] == true) {
            throw Failure("build_mismatch", "World storage build differs; start a fresh world");
        }
        rows(SCHEMA);
        rows("INSERT INTO storage_version SELECT $1::integer WHERE NOT EXISTS(SELECT 1 FROM storage_version)",
             {std::to_string(protocol::ARCHITECTURE)});
        rows("COMMIT");
    } catch (...) {
        try {
            rows("ROLLBACK");
        } catch (...) {
        }
        throw;
    }
}
Json Store::domain(const std::string &world, const std::string &id, bool lock) {
    auto r = rows("SELECT d.*,d.lease_until>clock_timestamp() AND EXISTS(SELECT 1 FROM hosts h WHERE "
                  "h.world=d.world AND h.id=d.host AND h.boot=d.boot AND h.expires>clock_timestamp()) AS "
                  "live FROM domains d WHERE d.world=$1 AND d.id=$2" +
                      std::string(lock ? " FOR UPDATE OF d" : ""),
                  {world, id});
    if (r.empty())
        throw Failure("invalid_request", "Unknown domain");
    return r[0];
}

static void fence(const Json &d, const Json &r) {
    if (d["live"] != true || d["host"] != r["host"] || d["boot"] != r["boot"] || d["epoch"] != r["epoch"])
        throw Failure("fenced", "Domain ownership was fenced");
}
// Activation is the only full read. State never travels through the wire envelope.
std::shared_ptr<DomainState> Store::load(const Json &r) {
    rows("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    try {
        auto d = domain(text(r["world"]), text(r["domain"]));
        fence(d, r);
        auto state = std::make_shared<DomainState>();
        state->version = number(d["version"]);
        state->tick = number(d["tick"]);
        for (const auto &e : rows("SELECT x,y,layer,tile FROM tile_edits WHERE world=$1 AND domain=$2",
                                  {text(r["world"]), text(r["domain"])}))
            state->edits.emplace(TileKey{e["x"].get<int>(), e["y"].get<int>(), e["layer"].get<int>()},
                                 e["tile"].get<int>());
        for (const auto &e : rows("SELECT data FROM entities WHERE world=$1 AND domain=$2",
                                  {text(r["world"]), text(r["domain"])})) {
            auto entity = parse_entity(e["data"]);
            state->entities.emplace(entity.id, std::move(entity));
        }
        rows("COMMIT");
        return state;
    } catch (...) {
        try {
            rows("ROLLBACK");
        } catch (...) {
        }
        throw;
    }
}

Json Store::execute(const Json &r) {
    const std::string op = r.at("op"), world = r.value("world", std::string("ocean"));
    auto emit_change = [&](const Json &d, const Json &payload) {
        rows("INSERT INTO outbox(world,domain,version,payload) VALUES($1,$2,$3,$4::jsonb)",
             {world, text(d["id"]), std::to_string(number(d["version"])), payload.dump()});
    };
    rows(op == "snapshot" || op == "chunk_edits" ? "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY"
                                                 : "BEGIN");
    try {
        Json value = Json::object();
        if (op == "world") {
            rows("INSERT INTO worlds(id,manifest) VALUES($1,$2::jsonb) ON CONFLICT DO NOTHING",
                 {world, r.at("manifest").dump()});
            value = rows("SELECT manifest FROM worlds WHERE id=$1", {world})[0]["manifest"];
            if (value != r.at("manifest"))
                throw Failure("build_mismatch", "World recipe/build differs; use a new world ID");
        } else if (op == "manifest") {
            auto result = rows("SELECT manifest FROM worlds WHERE id=$1", {world});
            if (result.empty())
                throw Failure("invalid_request", "World is not initialized");
            value = result[0]["manifest"];
        } else if (op == "register") {
            rows("SELECT pg_advisory_xact_lock(hashtextextended($1,0))",
                 {world + "|host|" + text(r["host"])});
            auto old = rows("SELECT boot,expires>clock_timestamp() AS live FROM hosts WHERE world=$1 AND "
                            "id=$2 FOR UPDATE",
                            {world, text(r["host"])});
            if (!old.empty() && old[0]["live"] == true && old[0]["boot"] != r["boot"])
                throw Failure("invalid_request", "Host ID is already live");
            rows("INSERT INTO hosts VALUES($1,$2,$3,$4::jsonb,clock_timestamp()+interval '8 seconds') ON "
                 "CONFLICT(world,id) DO UPDATE SET "
                 "boot=EXCLUDED.boot,endpoint=EXCLUDED.endpoint,expires=EXCLUDED.expires",
                 {world, text(r["host"]), text(r["boot"]), r["endpoint"].dump()});
        } else if (op == "heartbeat") {
            auto updated = rows("UPDATE hosts SET expires=clock_timestamp()+interval '8 seconds' WHERE "
                                "world=$1 AND id=$2 AND boot=$3 AND expires>clock_timestamp() RETURNING id",
                                {world, text(r["host"]), text(r["boot"])});
            if (updated.empty())
                throw Failure("fenced", "Host registration was fenced");
            rows("UPDATE domains SET lease_until=clock_timestamp()+interval '8 seconds' WHERE world=$1 AND "
                 "host=$2 AND boot=$3",
                 {world, text(r["host"]), text(r["boot"])});
        } else if (op == "claim") {
            // A per-world lock orders home allocation and avoids unique-index races.
            const auto planning = rows("SELECT claim_page FROM worlds WHERE id=$1 FOR UPDATE", {world});
            if (planning.empty())
                throw Failure("invalid_request", "World is not initialized");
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
                        throw Failure("invalid_request", "Invalid home planning page");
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
                throw Failure("forbidden", "Administrator required");
            if (found.empty() || found[0]["live"] != true || op == "migrate") {
                auto hosts =
                    rows("SELECT h.id,h.boot,h.endpoint FROM hosts h LEFT JOIN domains d ON d.world=h.world "
                         "AND d.host=h.id AND d.boot=h.boot WHERE h.world=$1 AND h.expires>clock_timestamp() "
                         "GROUP BY h.id,h.boot,h.endpoint ORDER BY count(d.id),h.id",
                         {world});
                if (hosts.empty())
                    throw Failure("unavailable", "No simulation hosts available");
                Json selected = hosts[0];
                if (r.contains("destination_host")) {
                    bool match = false;
                    for (const auto &h : hosts)
                        if (h["id"] == r["destination_host"]) {
                            selected = h;
                            match = true;
                        }
                    if (!match)
                        throw Failure("unavailable", "Destination host is unavailable");
                }
                if (found.empty())
                    rows("INSERT INTO domains(world,id,host,boot,lease_until) "
                         "VALUES($1,$2,$3,$4,clock_timestamp()+interval '8 seconds')",
                         {world, id, text(selected["id"]), text(selected["boot"])});
                else
                    rows("UPDATE domains SET "
                         "host=$3,boot=$4,epoch=epoch+1,lease_until=clock_timestamp()+interval '8 seconds' "
                         "WHERE world=$1 AND id=$2",
                         {world, id, text(selected["id"]), text(selected["boot"])});
            }
            value = domain(world, id);
            value["endpoint"] = rows("SELECT endpoint FROM hosts WHERE world=$1 AND id=$2",
                                     {world, text(value["host"])})[0]["endpoint"];
        } else if (op == "inspect" || op == "snapshot" || op == "chunk_edits") {
            value = domain(world, text(r["domain"]));
            fence(value, r);
            if (op == "inspect" && r.contains("command_id")) {
                auto previous =
                    rows("SELECT domain,result FROM commands WHERE world=$1 AND player=$2 AND id=$3",
                         {world, text(r["player"]), text(r["command_id"])});
                if (!previous.empty()) {
                    if (previous[0]["domain"] != r["domain"])
                        throw Failure("invalid_request", "Command ID belongs to another domain");
                    value["duplicate"] = true;
                    value["result"] = previous[0]["result"];
                }
            }
            if (op != "inspect") {
                // Snapshot pages and chunks use one consistent DB snapshot, and indexed reads.
                Json edits;
                if (op == "chunk_edits") {
                    auto chunk = parse_cell(r.at("chunk"));
                    edits =
                        rows("SELECT key,tile FROM tile_edits WHERE world=$1 AND domain=$2 AND chunk_x=$3 "
                             "AND chunk_y=$4 ORDER BY key",
                             {world, text(r["domain"]), std::to_string(chunk.x), std::to_string(chunk.y)});
                } else {
                    edits = rows("SELECT key,tile FROM tile_edits WHERE world=$1 AND domain=$2 AND key>$3 "
                                 "ORDER BY key LIMIT 1025",
                                 {world, text(r["domain"]), r.value("edit_cursor", std::string())});
                }
                value["state"] = {
                    {"tick", value["tick"]}, {"edits", Json::object()}, {"entities", Json::object()}};
                if (op == "snapshot" && edits.size() > protocol::EDIT_PAGE) {
                    edits.erase(edits.end() - 1);
                    value["next_edit_cursor"] = edits.back()["key"];
                }
                for (const auto &e : edits)
                    value["state"]["edits"][text(e["key"])] = e["tile"];
                if (op == "snapshot") {
                    auto entities = rows("SELECT id,data FROM entities WHERE world=$1 AND domain=$2 AND "
                                         "id>$3 ORDER BY id LIMIT 9",
                                         {world, text(r["domain"]), r.value("entity_cursor", std::string())});
                    size_t bytes = value.dump().size() + 4096;
                    size_t delivered = 0;
                    for (const auto &e : entities) {
                        const auto payload_bytes = e["data"].dump().size() + text(e["id"]).size() * 6 + 16;
                        if (delivered >= protocol::ENTITY_PAGE ||
                            bytes + payload_bytes > protocol::REQUEST_BYTES)
                            break;
                        value["state"]["entities"][text(e["id"])] = e["data"];
                        bytes += payload_bytes;
                        ++delivered;
                    }
                    if (delivered < entities.size()) {
                        if (!delivered)
                            throw Failure("invalid_request", "Entity exceeds snapshot byte budget");
                        value["next_entity_cursor"] = entities[delivered - 1]["id"];
                    }
                }
            }
        } else if (op == "commit") {
            auto d = domain(world, text(r["domain"]), true);
            fence(d, r);
            auto duplicate = rows("SELECT domain,result FROM commands WHERE world=$1 AND player=$2 AND id=$3",
                                  {world, text(r["player"]), text(r["command_id"])});
            if (!duplicate.empty()) {
                if (duplicate[0]["domain"] != r["domain"])
                    throw Failure("invalid_request", "Command ID belongs to another domain");
                value = {{"version", d["version"]}, {"duplicate", true}, {"result", duplicate[0]["result"]}};
            } else if (d["version"] != r["version"]) {
                value = {{"conflict", true}, {"version", d["version"]}};
            } else {
                if (!r.value("admin", false)) {
                    auto claim = rows("SELECT island FROM players WHERE world=$1 AND id=$2",
                                      {world, text(r["player"])});
                    if (claim.empty() || "island:" + text(claim[0]["island"]) != text(r["domain"]))
                        throw Failure("forbidden", "This island belongs to another player");
                }
                const auto &delta = r.at("delta");
                for (const auto &e : delta.at("changes")) {
                    TileKey p{e[0].get<int>(), e[1].get<int>(), e[2].get<int>()};
                    rows("INSERT INTO tile_edits VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) ON "
                         "CONFLICT(world,domain,key) DO UPDATE SET tile=EXCLUDED.tile",
                         {world, text(r["domain"]), edit_key(p), std::to_string(p.x), std::to_string(p.y),
                          std::to_string(p.layer), std::to_string(chunk_coordinate(p.x)),
                          std::to_string(chunk_coordinate(p.y)), std::to_string(e[3].get<int>())});
                }
                if (delta.contains("entity"))
                    rows("INSERT INTO entities VALUES($1,$2,$3,$4::jsonb)",
                         {world, text(delta["entity"]["id"]), text(r["domain"]), delta["entity"].dump()});
                auto updated = rows("UPDATE domains SET tick=GREATEST(tick,$3::bigint),version=version+1 "
                                    "WHERE world=$1 AND id=$2 RETURNING id,version,tick",
                                    {world, text(r["domain"]), std::to_string(number(delta["tick"]))})[0];
                value = {
                    {"version", updated["version"]}, {"tick", updated["tick"]}, {"result", r.at("result")}};
                rows("INSERT INTO commands VALUES($1,$2,$3,$4,$5::jsonb)",
                     {world, text(r["player"]), text(r["command_id"]), text(r["domain"]),
                      value["result"].dump()});
                emit_change(updated, {{"kind", "domain_changed"}, {"changes", delta["changes"]}});
            }
        } else if (op == "checkpoint") {
            auto d = domain(world, text(r["domain"]), true);
            fence(d, r);
            value = rows("UPDATE domains SET tick=GREATEST(tick,$3::bigint) WHERE world=$1 AND id=$2 "
                         "RETURNING version,tick",
                         {world, text(r["domain"]), std::to_string(number(r["tick"]))})[0];
        } else if (op == "prepare_transfer") {
            parse_cell(r.at("position"));
            rows("SELECT pg_advisory_xact_lock(hashtextextended($1,0))",
                 {world + "|transfer|" + text(r["transfer_id"])});
            auto existing =
                rows("SELECT * FROM transfers WHERE world=$1 AND id=$2", {world, text(r["transfer_id"])});
            if (!existing.empty()) {
                value = existing[0];
                if (value["source"] != r["domain"] || value["destination"] != r["destination"] ||
                    value["entity"] != r["entity"] || value["payload"]["position"] != r["position"])
                    throw Failure("invalid_request", "Transfer ID already has different contents");
            } else {
                auto d = domain(world, text(r["domain"]), true);
                if (d["live"] != true || d["host"] != r["host"] || d["boot"] != r["boot"] ||
                    d["epoch"] != r["epoch"])
                    throw Failure("fenced", "Domain ownership was fenced");
                if (d["version"] != r["version"]) {
                    value = d;
                    value["conflict"] = true;
                } else {
                    const auto entity = text(r["entity"]);
                    auto records =
                        rows("SELECT data FROM entities WHERE world=$1 AND id=$2 AND domain=$3 FOR UPDATE",
                             {world, entity, text(r["domain"])});
                    if (records.empty() || records[0]["data"].value("frozen", false))
                        throw Failure("conflict", "Entity unavailable for transfer");
                    Json payload = records[0]["data"];
                    payload["position"] = r["position"];
                    rows(
                        "UPDATE entities SET data=jsonb_set(data,'{frozen}','true') WHERE world=$1 AND id=$2",
                        {world, entity});
                    rows("UPDATE domains SET version=version+1 WHERE world=$1 AND id=$2",
                         {world, text(r["domain"])});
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
                throw Failure("invalid_request", "Unknown transfer");
            value = records[0];
            if (value["status"] != "committed") {
                const auto source = text(value["source"]), destination = text(value["destination"]),
                           entity = text(value["entity"]);
                // Fixed lock order prevents opposing transfers deadlocking.
                const auto first = std::min(source, destination), last = std::max(source, destination);
                auto a = domain(world, first, true), b = domain(world, last, true);
                Json from = source == first ? a : b, to = source == first ? b : a;
                if (from["live"] != true || to["live"] != true)
                    throw Failure("unavailable", "Transfer waits for domain recovery");
                auto owned = rows("SELECT domain,data FROM entities WHERE world=$1 AND id=$2 FOR UPDATE",
                                  {world, entity});
                if (owned.empty() || owned[0]["domain"] != value["source"] ||
                    !owned[0]["data"].value("frozen", false))
                    throw Failure("conflict", "Entity ownership conflict");
                if (number(rows("SELECT count(*) AS count FROM entities WHERE world=$1 AND domain=$2",
                                {world, destination})[0]["count"]) >= protocol::ENTITIES)
                    throw Failure("busy", "Destination entity budget exceeded");
                auto payload = value["payload"];
                payload["frozen"] = false;
                rows("UPDATE entities SET domain=$3,data=$4::jsonb WHERE world=$1 AND id=$2",
                     {world, entity, destination, payload.dump()});
                from =
                    rows("UPDATE domains SET version=version+1 WHERE world=$1 AND id=$2 RETURNING id,version",
                         {world, source})[0];
                to =
                    rows("UPDATE domains SET version=version+1 WHERE world=$1 AND id=$2 RETURNING id,version",
                         {world, destination})[0];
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
            if (!r.at("domains").is_array() || r["domains"].size() > 512)
                throw Failure("invalid_request", "Invalid domain subscription batch");
            value = rows("SELECT id,epoch,version FROM domains WHERE world=$1 AND id IN (SELECT "
                         "jsonb_array_elements_text($2::jsonb))",
                         {world, r["domains"].dump()});
        } else if (op == "prune_outbox") {
            rows("DELETE FROM outbox WHERE world=$1 AND id IN (SELECT id FROM outbox WHERE world=$1 AND "
                 "delivered ORDER BY id LIMIT 1024)",
                 {world});
        } else if (op == "status") {
            value = {{"hosts", rows("SELECT id,boot,endpoint,expires>clock_timestamp() AS live FROM hosts "
                                    "WHERE world=$1 AND id>$2 ORDER BY id LIMIT 65",
                                    {world, r.value("host_cursor", std::string())})},
                     {"domains", rows("SELECT id,host,boot,epoch,version,lease_until>clock_timestamp() AS "
                                      "live FROM domains WHERE world=$1 AND id>$2 ORDER BY id LIMIT 129",
                                      {world, r.value("domain_cursor", std::string())})},
                     {"transfers", rows("SELECT id,source,destination,entity,status FROM transfers WHERE "
                                        "world=$1 AND id>$2 ORDER BY id LIMIT 65",
                                        {world, r.value("transfer_cursor", std::string())})}};
            for (auto [key, limit, cursor] : {std::make_tuple("hosts", 64, "host_cursor"),
                                              std::make_tuple("domains", 128, "domain_cursor"),
                                              std::make_tuple("transfers", 64, "transfer_cursor")}) {
                if (value[key].size() > size_t(limit)) {
                    value[key].erase(value[key].end() - 1);
                    value[std::string("next_") + cursor] = value[key].back()["id"];
                }
            }
        } else
            throw Failure("invalid_request", "Unknown storage operation");
        rows("COMMIT");
        return value;
    } catch (...) {
        try {
            rows("ROLLBACK");
        } catch (...) {
        }
        throw;
    }
}
} // namespace ew

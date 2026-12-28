#include "model.hpp"
#include "content_rules.hpp"
#include <algorithm>
namespace ew {
Json failure(const std::exception &e) {
    const auto *f = dynamic_cast<const Failure *>(&e);
    const std::string code = f ? f->code : "internal";
    const bool retryable = protocol::retryable(code);
    return {{"ok", false}, {"code", code}, {"error", e.what()}, {"retryable", retryable}};
}
Cell parse_cell(const Json &p) {
    if (!p.is_array() || p.size() != 2)
        throw Failure("invalid_request", "Invalid cell");
    for (const auto &v : p)
        if (!v.is_number_integer() ||
            (v.is_number_unsigned() && v.get<uint64_t>() > uint64_t(protocol::COORDINATE)) ||
            v.get<int64_t>() < -protocol::COORDINATE || v.get<int64_t>() > protocol::COORDINATE)
            throw Failure("invalid_request", "Invalid cell");
    return {p[0].get<int32_t>(), p[1].get<int32_t>()};
}
Entity parse_entity(const Json &c) {
    Entity e;
    e.position = parse_cell(c.at("position"));
    e.id = c.at("id").get<std::string>();
    e.frozen = c.value("frozen", false);
    if (e.id.empty() || e.id.size() > 128)
        throw Failure("invalid_request", "Invalid entity ID");
    const auto inventory = c.value("inventory", Json::object());
    if (!inventory.is_object() || inventory.size() > 256)
        throw Failure("invalid_request", "Invalid inventory");
    for (auto it = inventory.begin(); it != inventory.end(); ++it) {
        if (it.key().empty() || it.key().size() > 128 || !it.value().is_number_integer() ||
            it.value().get<int64_t>() < 0 || it.value().get<int64_t>() > 1000000000LL)
            throw Failure("invalid_request", "Invalid inventory entry");
        e.inventory.emplace(it.key(), it.value().get<int64_t>());
    }
    return e;
}
Json entity_json(const Entity &e) {
    return {{"id", e.id},
            {"position", {e.position.x, e.position.y}},
            {"inventory", e.inventory},
            {"frozen", e.frozen}};
}
int chunk_coordinate(int v) {
    return v >= 0 ? v / 32 : (v + 1) / 32 - 1;
}
std::string edit_key(const TileKey &p) {
    return std::to_string(p.x) + ":" + std::to_string(p.y) + ":" + std::to_string(p.layer);
}
Json ChangeSet::receipt() const {
    Json changes = Json::array();
    for (const auto &e : edits)
        changes.push_back({e.cell.x, e.cell.y, e.cell.layer, e.tile});
    return {{"changes", changes}, {"tick", tick}};
}
Json ChangeSet::encode() const {
    auto result = receipt();
    if (std::holds_alternative<Entity>(entity))
        result["entity"] = entity_json(std::get<Entity>(entity));
    return result;
}
static bool active_tile(int tile) { return tile >= 0 && has_flag(tile, ContentFlag::REQUIRES_SIMULATION); }
void DomainState::rebuild_activity() {
    active_entities = active_tiles = 0;
    for (const auto &[id,e] : entities) active_entities += !e.frozen;
    for (const auto &[cell,tile] : edits) active_tiles += active_tile(tile);
}
void DomainState::set_edit(const TileKey &cell, int tile) {
    const auto previous = edits.find(cell);
    if (previous != edits.end()) active_tiles -= active_tile(previous->second);
    edits[cell] = tile;
    active_tiles += active_tile(tile);
}
void DomainState::set_entity(const Entity &entity) {
    const auto previous = entities.find(entity.id);
    if (previous != entities.end()) active_entities -= !previous->second.frozen;
    entities[entity.id] = entity;
    active_entities += !entity.frozen;
}
void ChangeSet::apply(DomainState &state) const {
    for (const auto &e : edits)
        state.set_edit(e.cell, e.tile);
    if (std::holds_alternative<Entity>(entity)) {
        const auto &e = std::get<Entity>(entity);
        state.set_entity(e);
    }
    state.tick = std::max(state.tick, tick);
}
static int decode_tile(const Json &value) {
    if (!value.is_number_integer())
        throw Failure("invalid_request", "Invalid content handle");
    const auto tile = value.get<int64_t>();
    if (tile < 0 || tile >= int(ContentRules.size()))
        throw Failure("invalid_request", "Invalid content handle");
    return int(tile);
}
Command decode_command(const Json &c) {
    if (!protocol::command_shape(c))
        throw Failure("invalid_request", "Invalid command fields");
    if (c["type"] == "spawn_entity")
        return SpawnEntity{parse_entity(c)};
    auto p = parse_cell(c.at("position"));
    return PlaceTile{p, decode_tile(c.at("tile"))};
}
ChangeSet prepare_command(const DomainState &state, const Json &r) {
    const auto command = decode_command(r.at("command"));
    ChangeSet delta;
    delta.tick = state.tick;
    if (const auto *construction = std::get_if<PlaceTile>(&command)) {
        const auto p = construction->position;
        const auto tile = construction->tile;
        if (ContentRules[tile].layer == int(Layer::TERRAIN))
            throw Failure("invalid_request", "Coastline editing is not supported");
        auto ground = state.edits.find({p.x, p.y, 0});
        int base = ground == state.edits.end() ? decode_tile(r.at("ground")) : ground->second;
        if (!has_flag(base, ContentFlag::SUPPORTS_OBJECTS) &&
            !(has_flag(base, ContentFlag::SUPPORTS_BRIDGES) && has_flag(tile, ContentFlag::SPANS_WATER)))
            throw Failure("invalid_request", "Construction requires land or a bridge");
        if (has_flag(tile, ContentFlag::CLEARS_OVERLAYS))
            for (int layer = int(Layer::PATH); layer <= int(Layer::PLANT); ++layer)
                delta.edits.push_back({{p.x, p.y, layer}, -1});
        delta.edits.push_back({{p.x, p.y, ContentRules[tile].layer}, int(tile)});
        size_t added = 0;
        std::unordered_map<TileKey, bool, TileHash> unique;
        for (const auto &e : delta.edits)
            if (!state.edits.count(e.cell) && unique.emplace(e.cell, true).second)
                ++added;
        if (state.edits.size() + added > protocol::EDIT_RECORDS)
            throw Failure("busy", "Domain edit budget exceeded");
    } else {
        if (!r.value("admin", false))
            throw Failure("forbidden", "Administrator required");
        auto e = std::get<SpawnEntity>(command).entity;
        if (state.entities.count(e.id))
            throw Failure("invalid_request", "Duplicate entity");
        if (state.entities.size() >= protocol::ENTITIES)
            throw Failure("busy", "Domain entity budget exceeded");
        delta.entity = std::move(e);
    }
    return delta;
}
} // namespace ew

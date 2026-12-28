#pragma once
#include "protocol.hpp"
#include <cstdint>
#include <nlohmann/json.hpp>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <variant>
#include <vector>
namespace ew {
using Json = nlohmann::json;
struct Failure : std::runtime_error {
    std::string code;
    Failure(std::string c, const std::string &message) : std::runtime_error(message), code(std::move(c)) {}
};
Json failure(const std::exception &error);
struct Cell {
    int32_t x = 0, y = 0;
};
Cell parse_cell(const Json &value);
struct TileKey {
    int32_t x, y;
    int layer;
    bool operator==(const TileKey &b) const {
        return x == b.x && y == b.y && layer == b.layer;
    }
};
struct TileHash {
    size_t operator()(const TileKey &p) const {
        return std::hash<uint64_t>{}((uint64_t(uint32_t(p.x)) << 32) ^ uint32_t(p.y)) ^
               (size_t(p.layer) * 0x9e3779b9);
    }
};
struct Entity {
    std::string id;
    Cell position;
    std::unordered_map<std::string, int64_t> inventory;
    bool frozen = false;
};
Entity parse_entity(const Json &value);
Json entity_json(const Entity &value);
struct PlaceTile {
    Cell position;
    int tile;
};
struct SpawnEntity {
    Entity entity;
};
using Command = std::variant<PlaceTile, SpawnEntity>;
Command decode_command(const Json &command);
struct DomainState {
    int64_t tick = 0, version = 0, wake_tick = -1;
    size_t active_entities = 0, active_tiles = 0;
    std::unordered_map<TileKey, int, TileHash> edits;
    std::unordered_map<std::string, Entity> entities;
    bool requires_simulation() const { return active_entities || active_tiles; }
    void rebuild_activity();
    void set_edit(const TileKey &cell, int tile);
    void set_entity(const Entity &entity);
};
struct TileEdit {
    TileKey cell;
    int tile;
};
struct ChangeSet {
    std::vector<TileEdit> edits;
    std::variant<std::monostate, Entity> entity;
    int64_t tick = 0;
    Json receipt() const;
    Json encode() const;
    void apply(DomainState &state) const;
};
ChangeSet prepare_command(const DomainState &state, const Json &request);
int chunk_coordinate(int value);
std::string edit_key(const TileKey &p);
} // namespace ew

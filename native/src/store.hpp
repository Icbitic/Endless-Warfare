#pragma once
#include <libpq-fe.h>
#include <nlohmann/json.hpp>
#include <string>
#include <vector>
namespace ew {
using Json = nlohmann::json;
class Store {
    PGconn *connection = nullptr;
    Json rows(const std::string &sql, const std::vector<std::string> &parameters = {});
    Json domain(const std::string &id, bool lock = false);

  public:
    explicit Store(const std::string &dsn);
    ~Store();
    Store(const Store &) = delete;
    Store &operator=(const Store &) = delete;
    void initialize();
    Json execute(const Json &request);
};
Json empty_state();
Json apply_command(Json &state, const Json &request);
} // namespace ew

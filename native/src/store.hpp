#pragma once
#include "model.hpp"
#include <libpq-fe.h>
#include <memory>
#include <string>
#include <vector>
namespace ew {
class Store {
    using Result = std::unique_ptr<PGresult, decltype(&PQclear)>;
    PGconn *connection = nullptr;
    Result query(const std::string &sql, const std::vector<std::string> &parameters = {});
    Json rows(const std::string &sql, const std::vector<std::string> &parameters = {});
    Json domain(const std::string &world, const std::string &id, bool lock = false);

  public:
    explicit Store(const std::string &dsn);
    ~Store();
    Store(const Store &) = delete;
    Store &operator=(const Store &) = delete;
    void initialize();
    Json execute(const Json &request);
    std::shared_ptr<DomainState> load(const Json &request);
};
} // namespace ew

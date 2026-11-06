/*
 * AllFilmsOperation.generated.cpp
 * Generated from AllFilms.query.graphql - DO NOT EDIT
 */

#include "AllFilmsOperation.generated.h"
#include "AsyncGraphQLClient.h"

namespace StarWars {

std::string Operations::AllFilms::Variables::toJSON() const {
    JSON::Value vars = JSON::Value::object();
    return JSON::serialize(vars);
}

std::optional<Operations::AllFilms::Data::AllFilms> Operations::AllFilms::Data::AllFilms::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {
    if (!json || !json->isObject()) return std::nullopt;
    using namespace GraphQL::JSONHelpers;
    (void)cache;
    Operations::AllFilms::Data::AllFilms result;
    if (const JSON::Value* list = json->get("films"); list && list->isArray()) {
        for (size_t i = 0; i < list->size(); ++i) {
            if (auto item = Film::fromCache(GraphQL::resolve(list->at(i), cache), cache)) result.films.push_back(*item);
        }
    }
    return result;
}

bool Operations::AllFilms::Data::AllFilms::operator==(const Operations::AllFilms::Data::AllFilms& other) const {
    return films == other.films;
}

std::optional<Operations::AllFilms::Data> Operations::AllFilms::Data::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {
    if (!json || !json->isObject()) return std::nullopt;
    using namespace GraphQL::JSONHelpers;
    (void)cache;
    Operations::AllFilms::Data result;
    result.allFilms = AllFilms::fromCache(GraphQL::resolve(json->get("allFilms"), cache), cache);
    return result;
}

bool Operations::AllFilms::Data::operator==(const Operations::AllFilms::Data& other) const {
    return allFilms == other.allFilms;
}

void Operations::AllFilms::send(const Variables& variables, int completionAction) {
    GraphQL::AsyncGraphQLClient::sendAsync(GraphQL::GraphQLCommand::Query, Queries::allFilms,
                                           variables.toJSON(), completionAction, variables.cacheKey());
}

std::optional<Operations::AllFilms::Data> Operations::AllFilms::read(const GraphQL::GraphQLCache& cache, const Variables& variables) {
    return Data::fromCache(cache.read("ROOT", variables.cacheKey()), &cache);
}

} // namespace StarWars

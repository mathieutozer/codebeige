/*
 * Film.generated.cpp
 * Generated from Film.fragment.graphql - DO NOT EDIT
 */

#include "Film.generated.h"

namespace StarWars {

std::optional<Film::CharacterConnection> Film::CharacterConnection::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {
    if (!json || !json->isObject()) return std::nullopt;
    using namespace GraphQL::JSONHelpers;
    (void)cache;
    Film::CharacterConnection result;
    result.totalCount = getInt(json, "totalCount");
    return result;
}

bool Film::CharacterConnection::operator==(const Film::CharacterConnection& other) const {
    return totalCount == other.totalCount;
}

std::optional<Film::PlanetConnection> Film::PlanetConnection::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {
    if (!json || !json->isObject()) return std::nullopt;
    using namespace GraphQL::JSONHelpers;
    (void)cache;
    Film::PlanetConnection result;
    result.totalCount = getInt(json, "totalCount");
    return result;
}

bool Film::PlanetConnection::operator==(const Film::PlanetConnection& other) const {
    return totalCount == other.totalCount;
}

std::optional<Film::StarshipConnection> Film::StarshipConnection::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {
    if (!json || !json->isObject()) return std::nullopt;
    using namespace GraphQL::JSONHelpers;
    (void)cache;
    Film::StarshipConnection result;
    result.totalCount = getInt(json, "totalCount");
    return result;
}

bool Film::StarshipConnection::operator==(const Film::StarshipConnection& other) const {
    return totalCount == other.totalCount;
}

std::optional<Film> Film::fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache) {
    if (!json) return std::nullopt;

    using namespace GraphQL::JSONHelpers;
    (void)cache;

    Film result;

    // Required: id
    auto idField = getString(json, "id");
    if (!idField.has_value()) return std::nullopt;
    result.id = *idField;

    result.title = getString(json, "title");
    result.episodeID = getInt(json, "episodeID");
    result.director = getString(json, "director");
    // Array: producers
    result.producers = getStringArray(json, "producers");

    result.releaseDate = getString(json, "releaseDate");
    result.openingCrawl = getString(json, "openingCrawl");
    result.characterConnection = CharacterConnection::fromCache(GraphQL::resolve(json->get("characterConnection"), cache), cache);
    result.planetConnection = PlanetConnection::fromCache(GraphQL::resolve(json->get("planetConnection"), cache), cache);
    result.starshipConnection = StarshipConnection::fromCache(GraphQL::resolve(json->get("starshipConnection"), cache), cache);

    return result;
}

JSON::Value Film::toVariables() const {
    JSON::Value vars = JSON::Value::object();
    vars.set("id", new JSON::Value(JSON::Value::string(id)));
    if (title.has_value()) {
        vars.set("title", new JSON::Value(JSON::Value::string(*title)));
    }
    if (episodeID.has_value()) {
        vars.set("episodeID", new JSON::Value(JSON::Value::number(*episodeID)));
    }
    if (director.has_value()) {
        vars.set("director", new JSON::Value(JSON::Value::string(*director)));
    }
    {
        JSON::Value* list = new JSON::Value(JSON::Value::array());
        for (const auto& item : producers) list->push(new JSON::Value(JSON::Value::string(item)));
        vars.set("producers", list);
    }
    if (releaseDate.has_value()) {
        vars.set("releaseDate", new JSON::Value(JSON::Value::string(*releaseDate)));
    }
    if (openingCrawl.has_value()) {
        vars.set("openingCrawl", new JSON::Value(JSON::Value::string(*openingCrawl)));
    }
    return vars;
}

bool Film::operator==(const Film& other) const {
    return id == other.id &&
           title == other.title &&
           episodeID == other.episodeID &&
           director == other.director &&
           producers == other.producers &&
           releaseDate == other.releaseDate &&
           openingCrawl == other.openingCrawl &&
           characterConnection == other.characterConnection &&
           planetConnection == other.planetConnection &&
           starshipConnection == other.starshipConnection;
}

} // namespace StarWars

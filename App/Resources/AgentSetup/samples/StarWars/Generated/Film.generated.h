/*
 * Film.generated.h
 * Generated from Film.fragment.graphql - DO NOT EDIT
 */

#pragma once

#include "GraphQLCache.h"
#include "GraphQLFragment.h"
#include <string>
#include <vector>
#include <optional>

namespace StarWars {

struct Film {
    // GraphQL typename for cache keys
    static constexpr const char* __typename = "Film";

    std::string id;
    std::optional<std::string> title;
    std::optional<int> episodeID;
    std::optional<std::string> director;
    std::vector<std::string> producers;
    std::optional<std::string> releaseDate;
    std::optional<std::string> openingCrawl;
    struct CharacterConnection {
        std::optional<int> totalCount;

        static std::optional<CharacterConnection> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);
        bool operator==(const CharacterConnection& other) const;
        bool operator!=(const CharacterConnection& other) const { return !(*this == other); }
    };

    std::optional<CharacterConnection> characterConnection;
    struct PlanetConnection {
        std::optional<int> totalCount;

        static std::optional<PlanetConnection> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);
        bool operator==(const PlanetConnection& other) const;
        bool operator!=(const PlanetConnection& other) const { return !(*this == other); }
    };

    std::optional<PlanetConnection> planetConnection;
    struct StarshipConnection {
        std::optional<int> totalCount;

        static std::optional<StarshipConnection> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);
        bool operator==(const StarshipConnection& other) const;
        bool operator!=(const StarshipConnection& other) const { return !(*this == other); }
    };

    std::optional<StarshipConnection> starshipConnection;

    // Parse from cache
    // With a cache, nested objects stored as cache keys are read too.
    static std::optional<Film> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);

    // Convert to mutation variables
    JSON::Value toVariables() const;

    // Equality
    bool operator==(const Film& other) const;
    bool operator!=(const Film& other) const { return !(*this == other); }
};

} // namespace StarWars

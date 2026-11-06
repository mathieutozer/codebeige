/*
 * AllFilmsOperation.generated.h
 * Generated from AllFilms.query.graphql - DO NOT EDIT
 */

#pragma once

#include "GraphQLCache.h"
#include "GraphQLFragment.h"
#include "Operations.generated.h"
#include "Film.generated.h"
#include <optional>
#include <string>
#include <vector>

namespace StarWars {
namespace Operations {

struct AllFilms {
    struct Variables {

        std::string toJSON() const;
        // Where the response is kept in the cache: the operation and its variables.
        std::string cacheKey() const { return std::string("AllFilms") + toJSON(); }
    };

    struct Data {
        struct AllFilms {
            std::vector<Film> films;

            static std::optional<AllFilms> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);
            bool operator==(const AllFilms& other) const;
            bool operator!=(const AllFilms& other) const { return !(*this == other); }
        };

        std::optional<AllFilms> allFilms;

        static std::optional<Data> fromCache(const JSON::Value* json, const GraphQL::GraphQLCache* cache = nullptr);
        bool operator==(const Data& other) const;
        bool operator!=(const Data& other) const { return !(*this == other); }
    };

    // Queues the query. Its response lands in the cache, under the
    // variables' cacheKey, and completionAction is sent to the store.
    static void send(const Variables& variables, int completionAction);
    // What it returned, from the cache: after send completes, or from a saved cache.
    static std::optional<Data> read(const GraphQL::GraphQLCache& cache, const Variables& variables);
};

} // namespace Operations
} // namespace StarWars

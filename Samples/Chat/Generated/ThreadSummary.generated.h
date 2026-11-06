/*
 * ThreadSummary.generated.h
 * Generated from ThreadSummary.fragment.graphql - DO NOT EDIT
 */

#pragma once

#include "GraphQLFragment.h"
#include <string>
#include <vector>
#include <optional>

namespace Chat {

struct ThreadSummary {
    // GraphQL typename for cache keys
    static constexpr const char* __typename = "Thread";

    std::string id;
    std::string title;
    bool replying;

    // Parse from cache
    static std::optional<ThreadSummary> fromCache(const JSON::Value* json);

    // Convert to mutation variables
    JSON::Value toVariables() const;

    // Equality
    bool operator==(const ThreadSummary& other) const;
    bool operator!=(const ThreadSummary& other) const { return !(*this == other); }
};

} // namespace Chat

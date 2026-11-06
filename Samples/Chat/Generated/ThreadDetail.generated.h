/*
 * ThreadDetail.generated.h
 * Generated from ThreadDetail.fragment.graphql - DO NOT EDIT
 */

#pragma once

#include "GraphQLFragment.h"
#include <string>
#include <vector>
#include <optional>

namespace Chat {

struct ThreadDetail {
    // GraphQL typename for cache keys
    static constexpr const char* __typename = "Thread";

    std::string id;
    std::string title;
    bool replying;
    std::optional<std::string> error;
    std::vector<std::string> messages;

    // Parse from cache
    static std::optional<ThreadDetail> fromCache(const JSON::Value* json);

    // Convert to mutation variables
    JSON::Value toVariables() const;

    // Equality
    bool operator==(const ThreadDetail& other) const;
    bool operator!=(const ThreadDetail& other) const { return !(*this == other); }
};

} // namespace Chat

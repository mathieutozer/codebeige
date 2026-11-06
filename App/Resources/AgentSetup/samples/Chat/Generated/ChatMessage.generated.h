/*
 * ChatMessage.generated.h
 * Generated from ChatMessage.fragment.graphql - DO NOT EDIT
 */

#pragma once

#include "GraphQLFragment.h"
#include <string>
#include <vector>
#include <optional>

namespace Chat {

struct ChatMessage {
    // GraphQL typename for cache keys
    static constexpr const char* __typename = "Message";

    std::string id;
    std::string role;
    std::string text;

    // Parse from cache
    static std::optional<ChatMessage> fromCache(const JSON::Value* json);

    // Convert to mutation variables
    JSON::Value toVariables() const;

    // Equality
    bool operator==(const ChatMessage& other) const;
    bool operator!=(const ChatMessage& other) const { return !(*this == other); }
};

} // namespace Chat

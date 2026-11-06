/*
 * ChatMessage.generated.cpp
 * Generated from ChatMessage.fragment.graphql - DO NOT EDIT
 */

#include "ChatMessage.generated.h"

namespace Chat {

std::optional<ChatMessage> ChatMessage::fromCache(const JSON::Value* json) {
    if (!json) return std::nullopt;

    using namespace GraphQL::JSONHelpers;

    ChatMessage result;

    // Required: id
    auto idField = getString(json, "id");
    if (!idField.has_value()) return std::nullopt;
    result.id = *idField;

    result.role = getString(json, "role").value_or("");
    result.text = getString(json, "text").value_or("");

    return result;
}

JSON::Value ChatMessage::toVariables() const {
    JSON::Value vars = JSON::Value::object();
    vars.set("id", new JSON::Value(JSON::Value::string(id)));
    vars.set("role", new JSON::Value(JSON::Value::string(role)));
    vars.set("text", new JSON::Value(JSON::Value::string(text)));
    return vars;
}

bool ChatMessage::operator==(const ChatMessage& other) const {
    return id == other.id &&
           role == other.role &&
           text == other.text;
}

} // namespace Chat

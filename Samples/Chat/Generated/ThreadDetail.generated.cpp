/*
 * ThreadDetail.generated.cpp
 * Generated from ThreadDetail.fragment.graphql - DO NOT EDIT
 */

#include "ThreadDetail.generated.h"

namespace Chat {

std::optional<ThreadDetail> ThreadDetail::fromCache(const JSON::Value* json) {
    if (!json) return std::nullopt;

    using namespace GraphQL::JSONHelpers;

    ThreadDetail result;

    // Required: id
    auto idField = getString(json, "id");
    if (!idField.has_value()) return std::nullopt;
    result.id = *idField;

    result.title = getString(json, "title").value_or("");
    result.replying = getBool(json, "replying").value_or(false);
    result.error = getString(json, "error");
    // Array: messages
    result.messages = getStringArray(json, "messages");


    return result;
}

JSON::Value ThreadDetail::toVariables() const {
    JSON::Value vars = JSON::Value::object();
    vars.set("id", new JSON::Value(JSON::Value::string(id)));
    vars.set("title", new JSON::Value(JSON::Value::string(title)));
    vars.set("replying", new JSON::Value(JSON::Value::boolean(replying)));
    if (error.has_value()) {
        vars.set("error", new JSON::Value(JSON::Value::string(*error)));
    }
    {
        JSON::Value* list = new JSON::Value(JSON::Value::array());
        for (const auto& item : messages) list->push(new JSON::Value(JSON::Value::string(item)));
        vars.set("messages", list);
    }
    return vars;
}

bool ThreadDetail::operator==(const ThreadDetail& other) const {
    return id == other.id &&
           title == other.title &&
           replying == other.replying &&
           error == other.error &&
           messages == other.messages;
}

} // namespace Chat

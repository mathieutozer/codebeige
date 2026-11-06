/*
 * ThreadSummary.generated.cpp
 * Generated from ThreadSummary.fragment.graphql - DO NOT EDIT
 */

#include "ThreadSummary.generated.h"

namespace Chat {

std::optional<ThreadSummary> ThreadSummary::fromCache(const JSON::Value* json) {
    if (!json) return std::nullopt;

    using namespace GraphQL::JSONHelpers;

    ThreadSummary result;

    // Required: id
    auto idField = getString(json, "id");
    if (!idField.has_value()) return std::nullopt;
    result.id = *idField;

    result.title = getString(json, "title").value_or("");
    result.replying = getBool(json, "replying").value_or(false);

    return result;
}

JSON::Value ThreadSummary::toVariables() const {
    JSON::Value vars = JSON::Value::object();
    vars.set("id", new JSON::Value(JSON::Value::string(id)));
    vars.set("title", new JSON::Value(JSON::Value::string(title)));
    vars.set("replying", new JSON::Value(JSON::Value::boolean(replying)));
    return vars;
}

bool ThreadSummary::operator==(const ThreadSummary& other) const {
    return id == other.id &&
           title == other.title &&
           replying == other.replying;
}

} // namespace Chat

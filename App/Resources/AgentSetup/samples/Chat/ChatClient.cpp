#include "ChatClient.h"
#include "Chat.generated.h"
#include "JSONParser.h"
#include "JSONSerializer.h"
#include "Networking.h"

// sample_services in Code Beige's MCP supplies this address. Slirp's 10.0.2.2 is
// the emulator's host, where Code Beige is listening.
static const char* kEndpoint = "http://10.0.2.2:7341/claude/graphql";

// Posts a GraphQL request and returns its `data`, which lives in `parsed`.
static JSON::Value* request(const char* query, const std::string* threadId, const std::string* text,
                                  JSON::ParseResult& parsed, std::string& error) {
    JSON::Value body = JSON::Value::object();
    body.set("query", new JSON::Value(JSON::Value::string(query)));
    if (threadId || text) {
        JSON::Value* variables = new JSON::Value(JSON::Value::object());
        if (threadId) variables->set("threadId", new JSON::Value(JSON::Value::string(*threadId)));
        if (text) variables->set("text", new JSON::Value(JSON::Value::string(*text)));
        body.set("variables", variables);
    }

    Net::URLRequest urlRequest{Net::URL(kEndpoint)};
    urlRequest.setHTTPMethod(Net::URLRequest::HTTPMethod::POST);
    urlRequest.setValue("application/json", "Content-Type");
    urlRequest.setTimeoutInterval(15);
    urlRequest.setHTTPBody(Net::Data(JSON::serialize(body)));
    Net::Data data;
    Net::HTTPURLResponse response;
    if (auto failure = Net::URLSession::shared().sendSynchronousRequest(urlRequest, data, response)) {
        error = "Can't reach Code Beige. Keep it open, with networking on.";
        return nullptr;
    }
    if (!response.isSuccess()) {
        error = "Code Beige answered HTTP " + std::to_string(response.statusCode()) + ".";
        return nullptr;
    }
    parsed = JSON::parse(data.bytes(), data.length());
    if (parsed.hasError()) {
        error = "Code Beige's reply wasn't JSON.";
        return nullptr;
    }
    if (const JSON::Value* errors = parsed.value.get("errors"); errors && errors->size()) {
        const JSON::Value* message = errors->at(0)->get("message");
        error = message ? message->getString() : "The chat service reported an error.";
        return nullptr;
    }
    JSON::Value* result = parsed.value.get("data");
    if (!result) error = "Code Beige's reply had no data.";
    return result;
}

bool ChatClient::refresh(const std::string& threadId, ChatSnapshot& chat, std::string& error) {
    JSON::ParseResult parsed;
    JSON::Value* data = threadId.empty()
        ? request(Chat::Queries::threads, nullptr, nullptr, parsed, error)
        : request(Chat::Queries::chat, &threadId, nullptr, parsed, error);
    if (!data) return false;

    // Store the threads and messages, leaving their Type:id keys in the reply.
    mCache.normalize(*data);

    const JSON::Value* ready = data->get("ready");
    chat.ready = ready && ready->isBool() && ready->boolValue;

    chat.threads.clear();
    if (const JSON::Value* keys = data->get("threads"); keys && keys->isArray()) {
        for (size_t i = 0; i < keys->size(); i++) {
            const JSON::Value* key = keys->at(i);
            if (!key->isString()) continue;
            if (auto summary = Chat::ThreadSummary::fromCache(mCache.read(key->stringValue))) {
                ChatThread thread;
                thread.id = summary->id;
                thread.title = summary->title;
                thread.replying = summary->replying;
                chat.threads.push_back(thread);
            }
        }
    }

    chat.threadId.clear();
    chat.title.clear();
    chat.replying = false;
    chat.error.clear();
    chat.messages.clear();
    const JSON::Value* key = data->get("thread");
    if (!key || !key->isString()) return true;
    if (auto detail = Chat::ThreadDetail::fromCache(mCache.read(key->stringValue))) {
        chat.threadId = detail->id;
        chat.title = detail->title;
        chat.replying = detail->replying;
        chat.error = detail->error.value_or("");
        for (const std::string& messageKey : detail->messages) {
            if (auto message = Chat::ChatMessage::fromCache(mCache.read(messageKey))) {
                ChatEntry entry;
                entry.fromClaude = message->role == "ASSISTANT";
                entry.text = message->text;
                chat.messages.push_back(entry);
            }
        }
    }
    return true;
}

bool ChatClient::newThread(std::string& threadId, std::string& error) {
    JSON::ParseResult parsed;
    const JSON::Value* data = request(Chat::Queries::newThread, nullptr, nullptr, parsed, error);
    if (!data) return false;
    auto thread = Chat::ThreadDetail::fromCache(data->get("newThread"));
    if (!thread) {
        error = "Code Beige didn't start a thread.";
        return false;
    }
    threadId = thread->id;
    return true;
}

bool ChatClient::send(const std::string& threadId, const std::string& text, std::string& error) {
    JSON::ParseResult parsed;
    return request(Chat::Queries::sendMessage, &threadId, &text, parsed, error) != nullptr;
}

#include "DirectChatClient.h"
#include "HttpClient.h"
#include "JSONParser.h"
#include "JSONSerializer.h"
#include "Settings.h"

#include <cstring>

static const char* kEndpoint = "https://api.anthropic.com/v1/messages";
static const char* kModel = "claude-opus-5-5";
static const char* kSystem =
    "You're chatting through an app on a Classic Macintosh. Reply in plain text without Markdown, "
    "and keep replies short: the window is small and the Mac reads every byte over a slow link.";

// The client's constructor makes room for the TLS stack before the heap
// grows, so it has to be a global, constructed before main().
static HttpClient gHttp;

static DirectChatClient* gYieldTarget = nullptr;
static void yieldToApp() {
    if (gYieldTarget && gYieldTarget->onYield) gYieldTarget->onYield();
}

DirectChatClient::DirectChatClient() {
    // The engine keeps the key in its prefs file, with its TLS caches.
    if (!LoadSettings(gSettings)) gSettings.apiKey[0] = '\0';
}

bool DirectChatClient::hasKey() const {
    return gSettings.apiKey[0] != '\0';
}

void DirectChatClient::setKey(const std::string& key) {
    std::strncpy(gSettings.apiKey, key.c_str(), sizeof(gSettings.apiKey) - 1);
    gSettings.apiKey[sizeof(gSettings.apiKey) - 1] = '\0';
    SaveSettings(gSettings);
    mError.clear();
}

void DirectChatClient::forgetKey() {
    std::memset(gSettings.apiKey, 0, sizeof(gSettings.apiKey));
    SaveSettings(gSettings);
}

DirectChatClient::Thread* DirectChatClient::find(const std::string& id) {
    for (Thread& thread : mThreads) {
        if (thread.id == id) return &thread;
    }
    return nullptr;
}

void DirectChatClient::fill(ChatSnapshot& chat, const std::string& threadId) const {
    chat.ready = hasKey();
    chat.threads.clear();
    chat.threadId.clear();
    chat.title.clear();
    chat.messages.clear();
    chat.replying = false;
    chat.error = mError;
    for (const Thread& thread : mThreads) {
        ChatThread summary;
        summary.id = thread.id;
        summary.title = thread.title.empty() ? "New Chat" : thread.title;
        summary.replying = mReplying && thread.id == threadId;
        chat.threads.push_back(summary);
        if (thread.id == threadId) {
            chat.threadId = thread.id;
            chat.title = thread.title;
            chat.messages = thread.messages;
            chat.replying = mReplying;
        }
    }
}

bool DirectChatClient::refresh(const std::string& threadId, ChatSnapshot& chat, std::string&) {
    fill(chat, threadId);
    return true;
}

bool DirectChatClient::newThread(std::string& threadId, std::string&) {
    Thread thread;
    thread.id = "local-" + std::to_string(mNextId++);
    mThreads.insert(mThreads.begin(), thread);
    threadId = mThreads.front().id;
    mError.clear();
    return true;
}

// Pulls the text out of Anthropic's server-sent events as they arrive.
struct ReplyStream {
    std::string pending;  // a partial line
    std::string raw;      // everything, for error replies that aren't events
    std::string text;
    std::string error;

    void feed(const char* bytes, int length) {
        raw.append(bytes, length);
        pending.append(bytes, length);
        size_t end;
        while ((end = pending.find('\n')) != std::string::npos) {
            std::string line = pending.substr(0, end);
            pending.erase(0, end + 1);
            if (!line.empty() && line.back() == '\r') line.pop_back();
            if (line.compare(0, 6, "data: ") == 0) event(line.substr(6));
        }
    }

    void event(const std::string& json) {
        JSON::ParseResult parsed = JSON::parse(json);
        if (parsed.hasError()) return;
        const JSON::Value* type = parsed.value.get("type");
        std::string kind = type ? type->getString() : "";
        if (kind == "content_block_delta") {
            const JSON::Value* delta = parsed.value.get("delta");
            const JSON::Value* piece = delta ? delta->get("text") : nullptr;
            if (piece) text += piece->getString();
        } else if (kind == "error") {
            const JSON::Value* detail = parsed.value.get("error");
            const JSON::Value* message = detail ? detail->get("message") : nullptr;
            error = message ? message->getString() : "Anthropic reported an error.";
        }
    }

    // An HTTP error comes back as one JSON object rather than events.
    std::string httpError(unsigned status) const {
        JSON::ParseResult parsed = JSON::parse(raw);
        const JSON::Value* detail = parsed.hasError() ? nullptr : parsed.value.get("error");
        const JSON::Value* message = detail ? detail->get("message") : nullptr;
        if (status == 401) return "Anthropic didn't accept the API key. Set it again from the Connection menu.";
        if (message) return message->getString();
        return "Anthropic answered HTTP " + std::to_string(status) + ".";
    }
};

bool DirectChatClient::send(const std::string& threadId, const std::string& text, std::string& error) {
    Thread* thread = find(threadId);
    if (!thread) {
        error = "That chat isn't open any more.";
        return false;
    }
    if (!hasKey()) {
        error = "Choose API Key... from the Connection menu first.";
        return false;
    }
    if (thread->title.empty()) thread->title = text.size() > 32 ? text.substr(0, 31) + "\xC9" : text;
    thread->messages.push_back({false, text});

    JSON::Value body = JSON::Value::object();
    body.set("model", new JSON::Value(JSON::Value::string(kModel)));
    body.set("max_tokens", new JSON::Value(JSON::Value::number(1024)));
    body.set("stream", new JSON::Value(JSON::Value::boolean(true)));
    body.set("system", new JSON::Value(JSON::Value::string(kSystem)));
    JSON::Value* messages = new JSON::Value(JSON::Value::array());
    for (const ChatEntry& entry : thread->messages) {
        JSON::Value* message = new JSON::Value(JSON::Value::object());
        message->set("role", new JSON::Value(JSON::Value::string(entry.fromClaude ? "assistant" : "user")));
        message->set("content", new JSON::Value(JSON::Value::string(entry.text)));
        messages->push(message);
    }
    body.set("messages", messages);

    // The reply grows in place as it streams.
    thread->messages.push_back({true, ""});
    mReplying = true;
    mError.clear();
    ChatSnapshot snapshot;
    fill(snapshot, threadId);
    if (onUpdate) onUpdate(snapshot);

    ReplyStream stream;
    unsigned status = 0;
    bool connected = false;
    std::string failure;
    gYieldTarget = this;
    gHttp.SetYieldHook(yieldToApp);
    gHttp.SetAuthorization(gSettings.apiKey);
    gHttp.SetExtraHeaders("anthropic-version: 2023-06-01\r\n");
    gHttp.PostStream(kEndpoint, JSON::serialize(body),
        [&](const char* bytes, int length) {
            size_t before = stream.text.size();
            stream.feed(bytes, length);
            if (stream.text.size() == before) return;
            Thread* open = find(threadId);
            if (!open) return;
            open->messages.back().text = stream.text;
            ChatSnapshot progress;
            fill(progress, threadId);
            if (onUpdate) onUpdate(progress);
        },
        [&](HttpResponse& response) {
            connected = response.Success;
            status = response.StatusCode;
            failure = response.ErrorMsg;
        });
    gHttp.SetYieldHook(nullptr);
    gYieldTarget = nullptr;
    mReplying = false;

    thread = find(threadId);
    if (!thread) return true;
    if (!connected) {
        mError = failure.empty() ? "Couldn't reach api.anthropic.com." : "Couldn't reach Anthropic: " + failure;
    } else if (status < 200 || status >= 300) {
        mError = stream.httpError(status);
    } else if (!stream.error.empty()) {
        mError = stream.error;
    }
    // Keep a partial reply; drop an empty one.
    if (thread->messages.back().text.empty()) thread->messages.pop_back();
    return true;
}

/*
 * ChatClient - chat threads, through Code Beige's Claude GraphQL service
 *
 * The app talks plain HTTP to Code Beige on the emulator's host (10.0.2.2).
 * Code Beige holds the Anthropic API key and calls Claude over HTTPS, so the key
 * never reaches the Mac. Each call blocks for one quick local request; Claude
 * replies in the background and the app polls until no thread is replying.
 */

#pragma once

#include "GraphQLCache.h"

#include <string>
#include <vector>

struct ChatEntry {
    bool fromClaude = false;
    std::string text;
};

struct ChatThread {
    std::string id;
    std::string title;
    bool replying = false;
};

struct ChatSnapshot {
    bool ready = false;  // an API key is set up in Code Beige
    std::vector<ChatThread> threads;  // most recently active first

    // The open thread
    std::string threadId;
    std::string title;
    bool replying = false;
    std::string error;
    std::vector<ChatEntry> messages;

    bool anyReplying() const {
        for (const ChatThread& thread : threads) {
            if (thread.replying) return true;
        }
        return false;
    }
};

// Where chats live and how messages reach Claude.
class ChatService {
public:
    virtual ~ChatService() = default;

    // Each returns false and sets `error` if the request itself failed.

    // The thread list, and the thread `threadId` if it isn't empty.
    virtual bool refresh(const std::string& threadId, ChatSnapshot& chat, std::string& error) = 0;
    // Starts a thread and returns its id in `threadId`.
    virtual bool newThread(std::string& threadId, std::string& error) = 0;
    virtual bool send(const std::string& threadId, const std::string& text, std::string& error) = 0;
};

// Through Code Beige: threads live in Code Beige, which holds the key.
class ChatClient : public ChatService {
public:
    bool refresh(const std::string& threadId, ChatSnapshot& chat, std::string& error) override;
    bool newThread(std::string& threadId, std::string& error) override;
    bool send(const std::string& threadId, const std::string& text, std::string& error) override;

private:
    // Threads and messages, stored once by Type:id. Each reply adds the fields
    // it selected, so the list's summaries and the open thread's details
    // combine into one entry per thread.
    GraphQL::GraphQLCache mCache;
};

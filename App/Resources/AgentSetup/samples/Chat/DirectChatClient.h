/*
 * DirectChatClient - chat threads kept on this Mac, sent straight to
 * Anthropic over HTTPS by the MacHTTPS package
 *
 * No Code Beige needed, but the API key lives on the Mac, in the engine's
 * prefs file beside its TLS caches. Classic Mac OS has no file permissions,
 * so use a key you can revoke. Threads last until the app quits.
 *
 * send() blocks while Claude replies and streams the reply into the thread,
 * calling onUpdate as words arrive so the window can show them.
 */

#pragma once

#include "ChatClient.h"

#include <functional>

class DirectChatClient : public ChatService {
public:
    DirectChatClient();

    bool hasKey() const;
    void setKey(const std::string& key);
    void forgetKey();

    bool refresh(const std::string& threadId, ChatSnapshot& chat, std::string& error) override;
    bool newThread(std::string& threadId, std::string& error) override;
    bool send(const std::string& threadId, const std::string& text, std::string& error) override;

    // Called with the open thread while a reply streams in.
    std::function<void(const ChatSnapshot&)> onUpdate;
    // Called while waiting on the network, to keep the window drawing.
    void (*onYield)() = nullptr;

private:
    struct Thread {
        std::string id;
        std::string title;
        std::vector<ChatEntry> messages;
    };

    Thread* find(const std::string& id);
    void fill(ChatSnapshot& chat, const std::string& threadId) const;

    std::vector<Thread> mThreads;  // most recently active first
    int mNextId = 1;
    bool mReplying = false;
    std::string mError;
};

/*
 * Chat - talk to Claude from a Classic Mac
 *
 * The window comes from Chat.beige: a list of chat threads on the left,
 * which View > Hide Chats collapses, and the open thread on the right.
 *
 * The Connection menu picks how messages reach Claude: through Code Beige's
 * Claude GraphQL service (ChatClient.h), which keeps the API key on the host,
 * or directly over HTTPS with the MacHTTPS package (DirectChatClient.h),
 * which keeps the key on this Mac.
 */

#include "ChatClient.h"
#include "DirectChatClient.h"
#include "ChasingArrows.h"
#include "ClassicUI.h"
#include "ColumnListView.h"
#include "ResourceView.h"

#include <Dialogs.h>
#include <Events.h>
#include <Fonts.h>
#include <Memory.h>
#include <Menus.h>
#include <Quickdraw.h>
#include <TextEdit.h>
#include <Windows.h>

using namespace ClassicUI;

enum {
    kMBarID = 128,
    kMenuActionsID = 128,
    kMainWindowCUIv = 128,
    kViewMenuID = 131,     // Apple, File, Edit, View, Connection
    kHideChatsItem = 1,
    kConnectionMenuID = 132,
    kThroughBeigeItem = 1,
    kDirectItem = 2
};

// Poll once a second while Claude is replying in any thread.
static const unsigned long kPollTicks = 60;
static const unsigned long kNever = (unsigned long)-1;

// TextEdit breaks lines at carriage returns, not line feeds.
static std::string macLines(std::string text) {
    for (char& c : text) {
        if (c == '\n') c = '\r';
    }
    return text;
}

// Direct requests block while Claude replies; keep the window drawing.
static ClassicWindow* gWindow = nullptr;
static void keepDrawing() {
    if (gWindow) gWindow->processEvent();
}

static std::string transcript(const ChatSnapshot& chat) {
    std::string text;
    for (const ChatEntry& message : chat.messages) {
        if (!text.empty()) text += "\r\r";
        text += message.fromClaude ? "Claude: " : "You: ";
        text += macLines(message.text);
    }
    return text;
}

int main() {
    // Grow the heap to the whole partition before anything allocates.
    MaxApplZone();
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(nullptr);
    InitCursor();

    ChatClient beige;
    DirectChatClient direct;
    // Direct once a key is saved on this Mac; otherwise through Code Beige.
    ChatService* client = direct.hasKey() ? static_cast<ChatService*>(&direct) : &beige;
    ChatSnapshot chat;
    bool enteringKey = false;     // the message field takes the API key next
    std::string selected;         // the open thread's id
    std::string pending;          // a message waiting to be sent
    bool newRequested = false;
    bool toggleRequested = false;
    bool refreshRequested = true; // load the threads on the first pass
    ChatService* connectRequested = nullptr;
    bool keyRequested = false;
    unsigned long nextPoll = kNever;

    bool quitRequested = false;
    auto menuBar = MenuBarFromResource(kMBarID, kMenuActionsID, {
        {"quit", [&]() { quitRequested = true; }},
        {"newChat", [&]() { newRequested = true; }},
        {"toggleSidebar", [&]() { toggleRequested = true; }},
        {"connectBeige", [&]() { connectRequested = &beige; }},
        {"connectDirect", [&]() { connectRequested = &direct; }},
        {"setKey", [&]() { keyRequested = true; }},
        {"forgetKey", [&]() { direct.forgetKey(); connectRequested = &beige; }},
    });
    auto markConnection = [&]() {
        menuBar->setItemChecked(kConnectionMenuID, kThroughBeigeItem, client == &beige);
        menuBar->setItemChecked(kConnectionMenuID, kDirectItem, client == &direct);
    };
    markConnection();

    ViewPtr content = LoadViewFromResource(kMainWindowCUIv);
    if (!content) return 1;
    auto* sidebar = FindView(content, "sidebar");
    auto* threadList = FindView<ColumnListViewImpl>(content, "threads", "ColumnListView");
    auto* newChatButton = FindView<ButtonView>(content, "newChat", "Button");
    auto* threadTitle = FindView<TextView>(content, "threadTitle", "Text");
    auto* transcriptView = FindView<TextEditorView>(content, "transcript", "TextEditor");
    auto* status = FindView<TextView>(content, "status", "Text");
    auto* busy = FindView<ChasingArrowsView>(content, "busy", "ChasingArrows");
    auto* message = FindView<TextFieldView>(content, "message", "TextField");
    auto* sendButton = FindView<ButtonView>(content, "send", "Button");

    auto showStatus = [&](const std::string& text) {
        if (status) status->setTextContent(text);
    };
    auto show = [&]() {
        if (threadList) {
            std::vector<ColumnListRow> rows;
            for (const ChatThread& thread : chat.threads) {
                ColumnListRow row;
                row.id = thread.id;
                row.cells.push_back(CellContent::MakeText(thread.replying ? thread.title + " \xC9" : thread.title));
                rows.push_back(row);
            }
            threadList->setRows(rows);
            threadList->setSelectedRowId(selected);
        }
        if (threadTitle) threadTitle->setTextContent(chat.title.empty() ? "New Chat" : chat.title);
        if (transcriptView) {
            transcriptView->setText(transcript(chat));
            transcriptView->scrollToEnd();
        }
        if (busy) {
            if (chat.replying) busy->startAnimating();
            else busy->stopAnimating();
        }
        if (chat.replying) showStatus("Claude is writing...");
        else if (!chat.error.empty()) showStatus(chat.error);
        else if (!chat.ready && client == &direct) showStatus("Choose API Key... from the Connection menu.");
        else if (!chat.ready) showStatus("Add your Anthropic API key in Code Beige.");
        else showStatus(chat.messages.empty() ? "Ask Claude anything." : "Ready.");
    };

    // Requests wait for the next pass, so the status change is drawn first.
    auto requestSend = [&](const std::string& text) {
        if (enteringKey) {
            // The key never shows in the transcript, and the field clears now.
            enteringKey = false;
            if (message) message->setText("");
            if (text.empty()) return;
            direct.setKey(text);
            connectRequested = &direct;
            return;
        }
        if (text.empty() || chat.replying || !pending.empty()) return;
        pending = text;
        if (message) message->setText("");
        showStatus("Sending...");
    };
    if (sendButton) sendButton->setAction([&]() { requestSend(message ? message->text() : ""); });
    if (message) message->onSubmit(requestSend);
    if (newChatButton) newChatButton->setAction([&]() { newRequested = true; });
    if (threadList) {
        threadList->onSelection([&](const std::string& id) {
            if (id.empty() || id == selected) return;
            selected = id;
            refreshRequested = true;
        });
    }

    WindowInfo info = LoadWindowInfoFromResource(kMainWindowCUIv);
    if (info.title.empty()) info.title = "Chat";
    ClassicWindow window(info.title, info.width, info.height, content);
    if (message) message->focus();
    gWindow = &window;
    direct.onYield = keepDrawing;
    direct.onUpdate = [&](const ChatSnapshot& progress) {
        chat = progress;
        show();
    };

    while (!quitRequested && window.processEvent()) {
        if (keyRequested) {
            keyRequested = false;
            enteringKey = true;
            if (message) {
                message->setText("");
                message->focus();
            }
            showStatus("Type your API key and press Return.");
            continue;
        }
        if (connectRequested) {
            client = connectRequested;
            connectRequested = nullptr;
            markConnection();
            selected.clear();
            chat = ChatSnapshot();
            refreshRequested = true;
        }

        if (toggleRequested) {
            // Collapse or expand the thread list. Hidden views give up their
            // space and native controls, so the window rebuilds them.
            toggleRequested = false;
            if (sidebar) {
                sidebar->setHidden(!sidebar->isHidden());
                menuBar->setItemText(kViewMenuID, kHideChatsItem, sidebar->isHidden() ? "Show Chats" : "Hide Chats");
                window.rebuildContent();
                // Rebuilt editors start at the top; show the newest message.
                if (transcriptView) transcriptView->scrollToEnd();
                if (message) message->focus();
            }
            continue;
        }

        std::string error;
        bool ok = true;
        if (newRequested) {
            newRequested = false;
            std::string id;
            ok = client->newThread(id, error);
            if (ok) selected = id;
        } else if (!pending.empty()) {
            std::string text = pending;
            pending.clear();
            ok = client->send(selected, text, error);
        } else if (!refreshRequested && (nextPoll == kNever || TickCount() < nextPoll)) {
            continue;
        }
        refreshRequested = false;

        if (ok) ok = client->refresh(selected, chat, error);
        // Open the most recent thread, or start one if there are none.
        if (ok && chat.threadId.empty()) {
            if (!chat.threads.empty()) {
                selected = chat.threads.front().id;
            } else {
                std::string id;
                ok = client->newThread(id, error);
                if (ok) selected = id;
            }
            if (ok) ok = client->refresh(selected, chat, error);
        }
        if (ok) {
            show();
        } else {
            if (busy) busy->stopAnimating();
            showStatus(error);
        }
        // Keep polling only while a reply is on its way somewhere.
        nextPoll = (ok && chat.anyReplying()) ? TickCount() + kPollTicks : kNever;
    }
    gWindow = nullptr;
    setMenuBar(nullptr);
    return 0;
}

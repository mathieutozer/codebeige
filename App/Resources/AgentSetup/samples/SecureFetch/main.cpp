/*
 * Secure Fetch - an HTTPS request from a 68K Mac, with no proxy.
 *
 * The TLS comes from the MacHTTPS package in the document (the engine from
 * Claude68), which does the handshake itself over MacTCP. Its certificate
 * pins cover Cloudflare's Google Trust Services chain, so Cloudflare-hosted
 * sites like api.anthropic.com and api.notion.com work.
 */

#include "ChasingArrows.h"
#include "ClassicUI.h"
#include "HttpClient.h"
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

enum { kMBarID = 128, kMenuActionsID = 128, kMainWindowCUIv = 128 };

// The client's constructor makes room for the TLS stack before the heap
// grows, so it has to be a global, constructed before main().
static HttpClient gHttp;

static ClassicWindow* gWindow = nullptr;

// Requests block until the reply arrives; keep the window drawing meanwhile.
static void keepDrawing() {
    if (gWindow) gWindow->processEvent();
}

int main() {
    MaxApplZone();
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(nullptr);
    InitCursor();

    bool quitRequested = false;
    auto menuBar = MenuBarFromResource(kMBarID, kMenuActionsID, {{"quit", [&]() { quitRequested = true; }}});

    ViewPtr content = LoadViewFromResource(kMainWindowCUIv);
    if (!content) content = Text("CUIv resource not found");
    auto* url = FindView<TextFieldView>(content, "url", "TextField");
    auto* fetchButton = FindView<ButtonView>(content, "fetch", "Button");
    auto* status = FindView<TextView>(content, "status", "Text");
    auto* busy = FindView<ChasingArrowsView>(content, "busy", "ChasingArrows");
    auto* body = FindView<TextEditorView>(content, "body", "TextEditor");
    if (busy) busy->setHidden(true);
    // Cloudflare's trace page reports the TLS version this Mac negotiated.
    if (url) url->setText("https://www.cloudflare.com/cdn-cgi/trace");

    auto show = [&](const std::string& message) {
        if (status) status->setTextContent(message);
    };

    bool fetchRequested = false;
    if (fetchButton) fetchButton->setAction([&]() { fetchRequested = true; });

    WindowInfo info = LoadWindowInfoFromResource(kMainWindowCUIv);
    ClassicWindow window(info.title.empty() ? "Secure Fetch" : info.title, info.width, info.height, content);
    gWindow = &window;
    gHttp.SetYieldHook(keepDrawing);

    while (!quitRequested && window.processEvent()) {
        if (!fetchRequested) continue;
        fetchRequested = false;
        std::string address = url ? url->text() : "";
        if (address.compare(0, 8, "https://") != 0) {
            show("Type an address starting with https://");
            continue;
        }
        show("Connecting… the first handshake takes a few seconds on a real Mac.");
        if (busy) busy->setHidden(false);
        unsigned long started = TickCount();
        gHttp.Get(address, [&](HttpResponse& response) {
            unsigned long seconds10 = (TickCount() - started) * 10 / 60;
            char line[96];
            if (response.Success) {
                snprintf(line, sizeof line, "HTTP %u in %lu.%lu s, %lu bytes.", response.StatusCode,
                    seconds10 / 10, seconds10 % 10, (unsigned long)response.Content.size());
                show(line);
                // TextEdit wants Mac line endings and tops out at 32 KB.
                std::string text = response.Content.substr(0, 30000);
                for (char& c : text) if (c == '\n') c = '\r';
                if (body) body->setText(text);
            } else {
                show("Failed: " + (response.ErrorMsg.empty() ? std::string("no response") : response.ErrorMsg));
            }
        });
        if (busy) busy->setHidden(true);
    }
    gWindow = nullptr;
    setMenuBar(nullptr);
    return 0;
}

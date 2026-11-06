#include "StarWarsBrowser.h"
#include "AllFilmsOperation.generated.h"
#include "AsyncGraphQLClient.h"
#include <Dialogs.h>
#include <Fonts.h>
#include <Memory.h>
#include <Menus.h>
#include <TextEdit.h>

// sample_services in Code Beige's MCP supplies this address. Slirp's 10.0.2.2 is
// the emulator host; Code Beige forwards HTTP to the public HTTPS SWAPI service.
// Code Beige's live preview runs on that host itself.
#ifdef CLASSIC_PREVIEW
static const char* kEndpoint = "http://127.0.0.1:7341/starwars/graphql";
#else
static const char* kEndpoint = "http://10.0.2.2:7341/starwars/graphql";
#endif

// What AllFilms::send reports back with when its response is in the cache.
enum { kFilmsLoaded = 1 };

static void log(const std::string& message) {
#ifndef CLASSIC_PREVIEW  // a file called "Unix:StarWars.log" on a modern Mac
    FILE* file = std::fopen("Unix:StarWars.log", "a");
    if (file) { std::fprintf(file, "tick=%lu %s\n", static_cast<unsigned long>(TickCount()), message.c_str()); std::fclose(file); }
#else
    (void)message;
#endif
}

static int starWarsMain() {
    // Grow the heap to the whole partition before anything allocates.
    MaxApplZone();
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus();
    TEInit(); InitDialogs(nullptr); InitCursor();
    StarWarsBrowser browser;
    if (!browser.valid()) { log("ERROR: missing view resources"); return 1; }

    // The films come through Code Beige's GraphQL code: AllFilms (generated from
    // graphql/AllFilms.query.graphql) sends the query on the client's worker
    // thread, the response is normalized into the cache, and read() gives it
    // back as Film structs (graphql/Film.fragment.graphql).
    GraphQL::GraphQLCache cache;
    GraphQL::AsyncGraphQLClient::initialize(kEndpoint);
    using StarWars::Operations::AllFilms;

    bool quit = false;
    bool reload = true;
    unsigned long reloadAfter = TickCount() + 5;
    // A moment before sending, so "Loading" shows first (with no Thread
    // Manager the client sends right away and waits for the answer).
    auto requestReload = [&]() {
        reload = true; reloadAfter = TickCount() + 5;
        browser.loading();
    };
    browser.onReload = requestReload;
    auto menu = ClassicUI::MenuBarFromResource(128, 128, {
        {"quit", [&]() { quit = true; }}, {"reload", requestReload}
    });
    // Open the window at the title and size the document gives it (CUIw).
    ClassicUI::WindowInfo info = ClassicUI::LoadWindowInfoFromResource(128);
    if (info.title.empty()) info.title = "Star Wars";
    ClassicUI::ClassicWindow window(info.title, info.width, info.height, browser.root);
    requestReload();
    log(std::string("launch endpoint=") + kEndpoint);
    while (!quit && window.processEvent()) {
        if (reload && TickCount() >= reloadAfter) {
            reload = false;
            AllFilms::send(AllFilms::Variables{}, kFilmsLoaded);
        }
        GraphQL::AsyncGraphQLClient::processCompletions(cache, [&](int, bool ok, const std::string& error) {
            auto data = ok ? AllFilms::read(cache, AllFilms::Variables{}) : std::nullopt;
            if (data && data->allFilms && !data->allFilms->films.empty()) {
                browser.setFilms(data->allFilms->films);
                browser.loaded();
                log("loaded films=" + std::to_string(browser.films.size()));
            } else {
                browser.failed();
                log("ERROR: " + (ok ? std::string("the API returned no films") : error));
            }
        });
    }
    log("quit");
    GraphQL::AsyncGraphQLClient::shutdown();
    ClassicUI::setMenuBar(nullptr);
    return 0;
}

int main() { return starWarsMain(); }

#ifdef CLASSIC_PREVIEW
#include "PreviewApp.h"

// Code Beige's live preview: the same app, its resources compiled in, its own
// loop on a thread of its own, the films fetched live through Code Beige.
void registerGeneratedResources();

PreviewApp* createPreviewApp() {
    registerGeneratedResources();
    return previewRunningMain(starWarsMain);
}

void destroyPreviewApp(PreviewApp* app) { delete app; }
#endif

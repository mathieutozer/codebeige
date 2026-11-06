#include "ClassicUI.h"
#include "ResourceView.h"
#include "LaunchProof.h"
#include <Dialogs.h>
#include <Fonts.h>
#include <Menus.h>
#include <Quickdraw.h>
#include <Resources.h>
#include <TextEdit.h>
#include <Windows.h>
#include <cstdio>

using namespace ClassicUI;

int main() {
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(nullptr);
    InitCursor();
    bool quitRequested = false;
    auto menuBar = MenuBarFromResource(128, 128, {
        {"quit", [&]() { quitRequested = true; }}
    });
    auto content = LoadViewFromResource(128);
    if (!content) return 1; // Never report success for a missing resource tree.
    // Open the window at the title and size the document gives it (CUIw).
    WindowInfo info = LoadWindowInfoFromResource(128);
    if (info.title.empty()) info.title = "Welcome to Code Beige";
    ClassicWindow window(info.title, info.width, info.height, content);
    unsigned long previous = 0;
    unsigned long heartbeat = 0;
    RunLoop::shared().addRepeatingTask([&]() {
        unsigned long now = TickCount();
        if (heartbeat && now - previous < 60) return;
        previous = now;
        FILE* proof = std::fopen("Unix:BeigeSample.ready", "w");
        if (proof) {
            std::fprintf(proof, "%s %lu\n", CODE_BEIGE_LAUNCH_NONCE, ++heartbeat);
            std::fclose(proof);
        }
    });
    while (!quitRequested && window.processEvent()) {}
    setMenuBar(nullptr);
    return 0;
}

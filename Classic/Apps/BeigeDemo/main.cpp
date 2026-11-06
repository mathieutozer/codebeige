/*
 * BeigeDemo - Demonstrates loading UI from Code Beige resources
 *
 * This app loads its menu bar from MBAR/MENU resources and its window
 * content from CUIv resources, all generated from a .beige document
 * by the classicui2rez converter at build time.
 */

#include "ClassicUI.h"
#include "ResourceView.h"
#include "SerialDebug.h"

#include <Quickdraw.h>
#include <Fonts.h>
#include <Windows.h>
#include <Menus.h>
#include <TextEdit.h>
#include <Dialogs.h>
#include <Events.h>
#include <Resources.h>
#include <ToolUtils.h>
#include <Sound.h>

using namespace ClassicUI;

// Resource IDs matching the generated .r file
enum {
    kMBarID = 128,
    kMenuActionsID = 128,
    kMainWindowCUIv = 128
};

int main() {
    DEBUG_LOG("CDDemo: main() enter");

    // Initialize Mac Toolbox
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(nullptr);
    InitCursor();
    DEBUG_LOG("CDDemo: toolbox init done");

    // Connect the resource action IDs for both menu clicks and shortcuts.
    bool quitRequested = false;
    auto menuBar = MenuBarFromResource(kMBarID, kMenuActionsID, {
        {"quit", [&]() { quitRequested = true; }}
    });
    DEBUG_LOG("CDDemo: menu bar loaded");

    // Load window content from CUIv resource
    ViewPtr content = LoadViewFromResource(kMainWindowCUIv);
    DEBUG_LOG("CDDemo: resource loaded, content=%s", content ? "ok" : "null");
    if (!content) {
        // Fallback: show a simple text label if resource loading fails
        content = Text("CUIv resource not found");
    }

    // Create and show the window using ClassicUI framework
    DEBUG_LOG("CDDemo: creating window");
    ClassicWindow window("Untitled", 400, 300, content);
    DEBUG_LOG("CDDemo: window created, entering event loop");

    // Finish the event before leaving main so normal window cleanup runs.
    while (!quitRequested && window.processEvent()) {}
    setMenuBar(nullptr);

    return 0;
}

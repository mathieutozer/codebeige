/*
 * Gallery - Classic Mac application
 *
 * This app loads its menu bar from MBAR/MENU resources and its window
 * content from CUIv resources, all generated from a .beige document
 * by the classicui2rez converter at build time.
 *
 * State and actions come from Generated/GalleryTCA.h, the TCA scaffold
 * Code Beige writes from the document's bindings and actions: the
 * status line's text is the state, the tabs, date picker, column list
 * and pop-up menu report their events as actions. The scaffold is
 * schema only — Code Beige regenerates it — so the reducer that keeps
 * the status text current is hand-written in GalleryReducer.h, next to
 * this file, and included below. The views reach the store through
 * Generated/Wiring.cpp's wireBindings and wireMenuBar, so there is no
 * hand-written FindView glue here.
 */

#include "ClassicUI.h"
#include "ResourceView.h"
#include "ColumnListView.h"
#include "SerialDebug.h"

#include "Generated/GalleryTCA.h"
#include "GalleryReducer.h"
#include "Generated/Wiring.cpp"

#include <Quickdraw.h>
#include <Fonts.h>
#include <Windows.h>
#include <Memory.h>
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
    kMainWindowCUIv = 128
};

static int galleryMain() {
    DEBUG_LOG("Gallery: main() enter");

    // Grow the heap to the whole partition before anything allocates.
    MaxApplZone();
    // Initialize Mac Toolbox
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(nullptr);
    InitCursor();
    DEBUG_LOG("Gallery: toolbox init done");

    // Load window content from CUIv resource
    ViewPtr content = LoadViewFromResource(kMainWindowCUIv);
    DEBUG_LOG("Gallery: resource loaded, content=%s", content ? "ok" : "null");
    if (!content) {
        // Fallback: show a simple text label if resource loading fails
        content = Text("CUIv resource not found");
    }

    // The column list's rows are static sample data, not state: fill them
    // here, the way the generated wiring's manual-wiring comment says.
    // Selecting a row is an action like everything else below.
    if (auto* list = viewAs<ColumnListViewImpl>(
            findByActionId(content, "listSelected").get(), "ColumnListView")) {
        static const char* const kViews[][2] = {
            {"Push Button", "Button"}, {"Default", "Button"},
            {"Checkbox", "Checkbox"}, {"Radio one", "Radio button"},
            {"Radio two", "Radio button"}, {"Chicago", "Pop-up menu"},
            {"Text field", "Text field"}, {"Progress", "Progress bar"},
            {"Busy", "Chasing arrows"}, {"Plain text", "Text"},
            {"Separator", "Separator"}, {"Text editor", "Text editor"},
            {"This list", "Column list"}, {"Groups", "Group box"},
            {"These tabs", "Tab bar"}, {"Date picker", "Date picker"},
        };
        std::vector<ColumnListRow> rows;
        for (const auto& entry : kViews) {
            ColumnListRow row;
            row.id = entry[0];
            row.cells.push_back(CellContent::MakeText(entry[0]));
            row.cells.push_back(CellContent::MakeText(entry[1]));
            rows.push_back(row);
        }
        list->setRows(rows);
    }

    // The document's state (Generated/GalleryTCA.h) starts on the status
    // line the window title's CUIw gives the app; the hand-written
    // reducer (GalleryReducer.h) keeps it current as the views send
    // their actions.
    GalleryState state;
    state.statusText = "Every ClassicUI view, built from the Classic SDK checkout.";
    TCA::Store<GalleryState, GalleryAction> store(state, GalleryReducer);

    // Wire the views to the store: the status line draws state.statusText
    // (its binding's subscribe), and the tab bar, date picker, column list
    // and pop-up menu send their actions on interaction.
    wireBindings(content, store);
    DEBUG_LOG("Gallery: views wired");

    // Load menus and connect action IDs from the .beige document.
    // Both File > Quit and Command-Q dispatch through the built-in "quit"
    // action, which ends the event loop below.
    auto menuBar = wireMenuBar(kMBarID, store);
    DEBUG_LOG("Gallery: menu bar loaded");

    // Create and show the window using ClassicUI framework
    DEBUG_LOG("Gallery: creating window");
    // Open the window at the title and size the document gives it (CUIw).
    WindowInfo info = LoadWindowInfoFromResource(kMainWindowCUIv);
    if (info.title.empty()) info.title = "Gallery";
    ClassicWindow window(info.title, info.width, info.height, content);
    DEBUG_LOG("Gallery: window created, entering event loop");

    while (window.processEvent()) {}
    setMenuBar(nullptr);

    return 0;
}

int main() { return galleryMain(); }

#ifdef CLASSIC_PREVIEW
#include "PreviewApp.h"

// Code Beige's live preview: the same app, its resources compiled in, its own
// loop on a thread of its own.
void registerGeneratedResources();

PreviewApp* createPreviewApp() {
    registerGeneratedResources();
    return previewRunningMain(galleryMain);
}

void destroyPreviewApp(PreviewApp* app) { delete app; }
#endif

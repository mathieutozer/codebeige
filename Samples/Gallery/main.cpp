/*
 * Gallery - Classic Mac application
 *
 * This app loads its menu bar from MBAR/MENU resources and its window
 * content from CUIv resources, all generated from a .beige document
 * by the classicui2rez converter at build time.
 */

#include "ClassicUI.h"
#include "ResourceView.h"
#include "ColumnListView.h"
#include "PopupMenu.h"
#include "SerialDebug.h"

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
    kMenuActionsID = 128,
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

    // Load menus and connect action IDs from the .beige document.
    // Both File > Quit and Command-Q dispatch through this binding.
    bool quitRequested = false;
    auto menuBar = MenuBarFromResource(kMBarID, kMenuActionsID, {
        {"quit", [&]() { quitRequested = true; }}
    });
    DEBUG_LOG("Gallery: menu bar loaded");

    // Load window content from CUIv resource
    ViewPtr content = LoadViewFromResource(kMainWindowCUIv);
    DEBUG_LOG("Gallery: resource loaded, content=%s", content ? "ok" : "null");
    if (!content) {
        // Fallback: show a simple text label if resource loading fails
        content = Text("CUIv resource not found");
    }

    // Fill the list with every view in the gallery, and report choices
    // in the status line. Views are found by the action IDs Code Beige gives them.
    auto* status = FindView<TextView>(content, "status", "Text");
    auto report = [status](const std::string& message) {
        if (status) status->setTextContent(message);
    };
    if (auto* tabs = FindView<TabBarView>(content, "tabs", "TabBar")) {
        tabs->setOnTabChange([report](int, const std::string& title) {
            report("Showing the " + title + " tab.");
        });
    }
    if (auto* picker = FindView<DatePickerView>(content, "datePicker", "DatePicker")) {
        picker->setOnChange([report](int year, int month, int day) {
            report("Picked " + std::to_string(day) + "/" + std::to_string(month) + "/" +
                   std::to_string(year) + ".");
        });
    }
    if (auto* list = FindView<ColumnListViewImpl>(content, "columns", "ColumnListView")) {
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
        list->onSelection([report](const std::string& id) { report("Selected " + id + "."); });
    }
    if (auto* popup = FindView<PopupMenuView>(content, "popup", "PopupMenu")) {
        popup->onChange([report](int, const std::string& title) { report("Chose " + title + "."); });
    }

    // Create and show the window using ClassicUI framework
    DEBUG_LOG("Gallery: creating window");
    // Open the window at the title and size the document gives it (CUIw).
    WindowInfo info = LoadWindowInfoFromResource(kMainWindowCUIv);
    if (info.title.empty()) info.title = "Gallery";
    ClassicWindow window(info.title, info.width, info.height, content);
    DEBUG_LOG("Gallery: window created, entering event loop");

    // Let the event finish before returning, so window cleanup runs normally.
    while (!quitRequested && window.processEvent()) {}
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

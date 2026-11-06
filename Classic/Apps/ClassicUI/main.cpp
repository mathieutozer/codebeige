/*
 * ClassicUI Demo - Demonstrating the declarative UI framework
 *
 * This sample shows how to use the SwiftUI-inspired ClassicUI framework
 * to build a user interface on Classic Mac OS.
 */

#include "ClassicUI.h"

#include <cstdio>
#include <Quickdraw.h>
#include <Fonts.h>
#include <Windows.h>
#include <Menus.h>
#include <TextEdit.h>
#include <Dialogs.h>

using namespace ClassicUI;

// Global state for demo
static int gClickCount = 0;
static TextView* gCounterText = nullptr;
static ClassicWindow* gWindow = nullptr;
static TextView* gNotesStatusText = nullptr;

// Helper to update the counter display
static void updateCounterDisplay() {
    if (gCounterText && gWindow) {
        char buf[32];
        std::sprintf(buf, "Clicks: %d", gClickCount);
        gCounterText->setText(buf);
        gWindow->invalidate();
    }
}

void initToolbox() {
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(nullptr);
    InitCursor();
}

// Build the view hierarchy
ViewPtr buildUI() {
    // Create a text view to show click count - we'll keep a raw pointer
    // to update it later (in a real app, you'd use a more sophisticated approach)
    auto counterText = Text("Clicks: 0");
    gCounterText = counterText.get();

    const bool kEnableNotesDemo = false; // toggle to isolate TextEditor during crash triage

    std::shared_ptr<TextView> notesStatus;
    std::shared_ptr<TextEditorView> notesEditor;
    if (kEnableNotesDemo) {
        notesStatus = Text("Notes length: 0");
        gNotesStatusText = notesStatus.get();

        notesEditor = TextEditor("Type notes here...");
        YGNodeStyleSetFlexGrow(notesEditor->yogaNode(), 1.0f);
        YGNodeStyleSetWidth(notesEditor->yogaNode(), 220);
        YGNodeStyleSetHeight(notesEditor->yogaNode(), 90);
        notesEditor->contentInset(6, 6).onTextChange([notesStatus](const std::string& value) {
            char buf[64];
            std::sprintf(buf, "Notes length: %ld", static_cast<long>(value.size()));
            notesStatus->setText(buf);
            if (gWindow) {
                gWindow->invalidate();
            }
        });
    }

    return VStack({
        // Header
        Text("ClassicUI Demo"),

        Spacer(),

        // Center content
        HStack({
            Spacer(),

            VStack({
                counterText,

                HStack({
                    Button("Click Me!", []() {
                        gClickCount++;
                        updateCounterDisplay();
                    }),

                    Button("Reset", []() {
                        gClickCount = 0;
                        updateCounterDisplay();
                    })
                }, 10),

                Button("Quit", []() {
                    ExitToShell();
                }),

                // Notes demo disabled when kEnableNotesDemo is false
                notesEditor ? notesEditor : nullptr,
            notesStatus ? notesStatus : nullptr
        }, 10),

            Spacer()
        }),

        Spacer(),

        // Footer
        Text("Built with Yoga layout")
    }, 10);
}

int main() {
    initToolbox();

    // Build the declarative UI
    ViewPtr content = buildUI();

    // Create window with content
    ClassicWindow window("ClassicUI Demo", 360, 280, content);
    gWindow = &window;

    // Run the event loop
    window.run();

    gWindow = nullptr;
    return 0;
}

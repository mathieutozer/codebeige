/*
 * ClassicApp.cpp - Implementation of simple App class
 */

#include "ClassicApp.h"
#include <Quickdraw.h>
#include <Fonts.h>
#include <Windows.h>
#include <Menus.h>
#include <TextEdit.h>
#include <Dialogs.h>

namespace ClassicUI {

static void initToolbox() {
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(nullptr);
    InitCursor();
}

static void appLog(const char* msg) {
#ifndef RELEASE_BUILD
    FILE* f = std::fopen("Unix:boot.log", "a");
    if (!f) f = std::fopen(":boot.log", "a");
    if (!f) f = std::fopen("boot.log", "a");
    if (f) {
        std::fprintf(f, "APP: %s\n", msg);
        std::fclose(f);
    }
#else
    (void)msg;
#endif
}

int App::run() {
    appLog("run enter");

    // Initialize Mac Toolbox
    initToolbox();
    appLog("toolbox done");

    // Initialize threading for cooperative multitasking
    Thread::initialize();
    appLog("thread init done");

    // Build initial content
    ViewPtr content = mContentBuilder ? mContentBuilder() : nullptr;
    appLog(content ? "content built OK" : "content is null");

    // Create window
    appLog("creating ClassicWindow");
    ClassicWindow window(mTitle, mWidth, mHeight, content);
    appLog("window created");

    // Build and install menu bar
    if (mMenuBarBuilder) {
        appLog("building menubar");
        MenuBarPtr menuBar = mMenuBarBuilder();
        if (menuBar) {
            menuBar->install();
        }
        appLog("menubar done");
    }

    // Call launch handler
    if (mOnLaunch) {
        mOnLaunch();
    }

    appLog("entering event loop");

    // Event loop
    while (window.processEvent()) {
        // Check quit condition
        if (mShouldQuit && mShouldQuit()) {
            break;
        }

        // Give worker threads CPU time
        Thread::yield();

        // Call idle handler
        if (mOnIdle) {
            mOnIdle();
        }
    }

    // Call shutdown handler
    if (mOnShutdown) {
        mOnShutdown();
    }

    // Cleanup threading
    Thread::shutdown();

    return 0;
}

} // namespace ClassicUI

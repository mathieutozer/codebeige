/*
 * ClassicWindow - Window that hosts a View hierarchy
 *
 * Provides a Classic Mac window with event handling, resizing,
 * and view management.
 */

#pragma once

#include "View.h"

#include <Windows.h>

#include <functional>
#include <map>
#include <string>

namespace ClassicUI {

class ClassicWindow {
public:
    // Create window with specified size (centered on screen)
    ClassicWindow(const std::string& title, int width, int height, ViewPtr content,
                  bool hasZoomBox = false);

    // Create window with explicit bounds (for restoring saved position)
    ClassicWindow(const std::string& title, const Rect& bounds, ViewPtr content,
                  bool hasZoomBox = false);

    ~ClassicWindow();

    // Run the event loop (blocking)
    void run();

    // Non-blocking: process one event, returns false when window should close
    bool processEvent();

    // Force redraw
    void invalidate();

    // Replace content view (for navigation between screens)
    void setContent(ViewPtr newContent);

    // Get window dimensions
    int width() const { return mWidth; }
    int height() const { return mHeight; }

    // Get current window bounds (global coordinates, for saving position)
    Rect bounds() const;

    // Access the native window
    WindowPtr nativeWindow() const { return mWindow; }

    // Set a callback for when this window's close box is clicked.
    // For secondary windows, this fires instead of quitting.
    ClassicWindow& onClose(std::function<void()> handler) {
        mOnClose = std::move(handler);
        return *this;
    }

    // Whether this window has been marked for closing
    bool shouldClose() const { return mShouldClose; }

    // Window registry: maps native WindowPtrs to ClassicWindow instances
    // so multi-window event dispatch can find the right target.
    static std::map<WindowPtr, ClassicWindow*>& registry() {
        static std::map<WindowPtr, ClassicWindow*> sRegistry;
        return sRegistry;
    }

    static ClassicWindow* lookup(WindowPtr wp) {
        auto& reg = registry();
        auto it = reg.find(wp);
        return it != reg.end() ? it->second : nullptr;
    }

private:
    WindowPtr mWindow = nullptr;
    ViewPtr mContent;
    int mWidth;
    int mHeight;
    bool mHasZoomBox = false;
    bool mShouldClose = false;
    bool mUseExplicitBounds = false;
    Rect mExplicitBounds = {0, 0, 0, 0};
    std::function<void()> mOnClose;

    // Full redraw flag - set when content structure changes (not just bound values)
    // When true, drawContent() erases the entire window before drawing.
    // When false, only individual views that need redraw erase their own areas.
    bool mNeedsFullRedraw = true;  // Start true for initial draw

    void createWindow(const std::string& title);
    void layoutContent();
    void drawContent();
    void handleMouseDown(Point globalPt);
    void handleResize(int newWidth, int newHeight);
};

} // namespace ClassicUI

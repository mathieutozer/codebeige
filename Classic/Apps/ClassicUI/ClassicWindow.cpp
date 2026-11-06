/*
 * ClassicWindow - Implementation
 */

#include "ClassicWindow.h"
#include "RunLoop.h"
#include "TextEditor.h"
#include "TextField.h"
#include "ListView.h"
#ifdef CLASSICUI_HAS_COLUMN_LIST_VIEW
#include "ColumnListView.h"
#endif
#include "MenuBar.h"
#include "SerialDebug.h"

#include <Windows.h>
#include <Events.h>

#include <cstring>
#include <cstdio>

namespace ClassicUI {

ClassicWindow::ClassicWindow(const std::string& title, int width, int height, ViewPtr content,
                             bool hasZoomBox)
    : mContent(std::move(content))
    , mWidth(width)
    , mHeight(height)
    , mHasZoomBox(hasZoomBox)
    , mUseExplicitBounds(false)
{
    DEBUG_ENTER();
    createWindow(title);
    registry()[mWindow] = this;
    layoutContent();

    // Create controls for views that need them
    Rect contentBounds = {0, 0, static_cast<short>(mHeight), static_cast<short>(mWidth)};
    mContent->createControls(mWindow, contentBounds);
    DEBUG_EXIT();
}

ClassicWindow::ClassicWindow(const std::string& title, const Rect& bounds, ViewPtr content,
                             bool hasZoomBox)
    : mContent(std::move(content))
    , mWidth(bounds.right - bounds.left)
    , mHeight(bounds.bottom - bounds.top)
    , mHasZoomBox(hasZoomBox)
    , mUseExplicitBounds(true)
    , mExplicitBounds(bounds)
{
    DEBUG_ENTER();
    createWindow(title);
    registry()[mWindow] = this;
    layoutContent();

    // Create controls for views that need them
    Rect contentBounds = {0, 0, static_cast<short>(mHeight), static_cast<short>(mWidth)};
    mContent->createControls(mWindow, contentBounds);
    DEBUG_EXIT();
}

ClassicWindow::~ClassicWindow() {
    if (mWindow) {
        registry().erase(mWindow);
    }
    if (mContent) {
        mContent->destroyControls();
    }
    if (mWindow) {
        DisposeWindow(mWindow);
    }
}

void ClassicWindow::setContent(ViewPtr newContent) {
    // Destroy controls from old content
    if (mContent) {
        mContent->destroyControls();
    }

    // Set new content
    mContent = std::move(newContent);

    // Layout and create controls for new content
    if (mContent && mWindow) {
        layoutContent();
        Rect contentBounds = {0, 0, static_cast<short>(mHeight), static_cast<short>(mWidth)};
        mContent->createControls(mWindow, contentBounds);
    }

    // Mark for full redraw since content structure changed
    mNeedsFullRedraw = true;

    // Trigger redraw
    invalidate();
}

void ClassicWindow::createWindow(const std::string& title) {
    DEBUG_ENTER();

    Rect windowBounds;
    if (mUseExplicitBounds) {
        // Use provided bounds (but still clamp to screen)
        windowBounds = mExplicitBounds;
    } else {
        // Calculate window bounds centered on screen, clamped to fit
        Rect screenBounds = qd.screenBits.bounds;

        int screenWidth = screenBounds.right - screenBounds.left;
        int screenHeight = screenBounds.bottom - screenBounds.top;

        // Account for menu bar and window chrome
        const int kMenuBarHeight = 20;
        const int kTitleBarHeight = 20;  // Window title bar
        const int kWindowBorder = 4;     // Window frame/shadow
        const int kPadding = 12;         // Breathing room

        // Calculate maximum usable content dimensions
        int maxWidth = screenWidth - (kPadding * 2) - (kWindowBorder * 2);
        int maxHeight = screenHeight - kMenuBarHeight - kTitleBarHeight - (kPadding * 2) - kWindowBorder;

        // Clamp requested size to available space
        int width = mWidth;
        int height = mHeight;
        if (width > maxWidth) width = maxWidth;
        if (height > maxHeight) height = maxHeight;

        // Enforce minimum usable size
        const int kMinWidth = 200;
        const int kMinHeight = 150;
        if (width < kMinWidth) width = kMinWidth;
        if (height < kMinHeight) height = kMinHeight;

        // Update stored dimensions
        mWidth = width;
        mHeight = height;

        // Center on screen (accounting for menu bar)
        int availableTop = kMenuBarHeight + kPadding;
        int availableBottom = screenHeight - kPadding - kWindowBorder;
        int totalHeight = height + kTitleBarHeight;

        windowBounds.left = (screenWidth - width) / 2;
        windowBounds.top = availableTop + (availableBottom - availableTop - totalHeight) / 2;
        windowBounds.right = windowBounds.left + width;
        windowBounds.bottom = windowBounds.top + height;
    }

    // Convert title to Pascal string
    Str255 pstr;
    size_t len = title.length();
    if (len > 255) len = 255;
    pstr[0] = len;
    std::memcpy(&pstr[1], title.c_str(), len);

    // Create color document window with grow box (and optionally zoom box)
    // Must use NewCWindow (not NewWindow) to get a CGrafPort that supports
    // RGBForeColor/RGBBackColor for GA appearance drawing.
    // zoomDocProc = 8 (document window with zoom box)
    // documentProc = 0 (standard document window)
    short windowProc = mHasZoomBox ? zoomDocProc : documentProc;
    mWindow = NewCWindow(
        nullptr,            // storage (let system allocate)
        &windowBounds,
        pstr,
        true,               // visible
        windowProc,         // window type
        (WindowPtr)-1,      // in front
        true,               // has close box
        0                   // refCon
    );

    SetPort(mWindow);

    DEBUG_EXIT();
}

Rect ClassicWindow::bounds() const {
    Rect result = {0, 0, 0, 0};
    if (mWindow) {
        // Return the window's content bounds in global coordinates.
        // This matches the `boundsRect` passed to `NewWindow`.
        Rect portRect = mWindow->portRect;
        GrafPtr oldPort;
        GetPort(&oldPort);
        SetPort(mWindow);

        Point topLeft = {portRect.top, portRect.left};
        Point botRight = {portRect.bottom, portRect.right};
        LocalToGlobal(&topLeft);
        LocalToGlobal(&botRight);

        result.top = topLeft.v;
        result.left = topLeft.h;
        result.bottom = botRight.v;
        result.right = botRight.h;

        SetPort(oldPort);
    }
    return result;
}

void ClassicWindow::layoutContent() {
    if (mContent) {
        // Phase 1: Yoga calculates relative positions
        mContent->layout(mWidth, mHeight);

        // Phase 2: Convert to absolute screen coordinates
        Point origin = {0, 0};  // Window content starts at (0,0)
        mContent->resolveFrames(origin);
    }
}

void ClassicWindow::drawContent() {
    SetPort(mWindow);

    // Run Yoga layout before drawing. This ensures:
    // 1. Any dirty nodes get their layout recalculated
    // 2. Yoga sets hasNewLayout flag on affected nodes
    // 3. resolveFrames can detect layout changes and save previous bounds
    // This is key for proper incremental redraw - Yoga's dirty tracking tells us
    // exactly which views changed size/position.
    layoutContent();

    // Selective redraw strategy:
    // - Full redraw (mNeedsFullRedraw=true): Erase entire window. Used when
    //   content structure changes (navigation, rebuild).
    // - Partial redraw (mNeedsFullRedraw=false): Don't erase window. Individual
    //   views erase their own areas. Used for bound value updates where only
    //   specific views change (e.g., BoundText updating while TextField keeps
    //   its TextEdit content intact).
    if (mNeedsFullRedraw) {
        Rect portRect = mWindow->portRect;
        EraseRect(&portRect);
        mNeedsFullRedraw = false;
    }

    // Draw content (text, rectangles, etc.)
    if (mContent) {
        Rect contentBounds = {0, 0, static_cast<short>(mHeight), static_cast<short>(mWidth)};
        mContent->draw(contentBounds);
    }

    // Draw all controls in the window (buttons, etc.)
    DrawControls(mWindow);

    // Draw grow icon
    DrawGrowIcon(mWindow);
}

void ClassicWindow::invalidate() {
    if (mWindow) {
        SetPort(mWindow);
        Rect portRect = mWindow->portRect;
        InvalRect(&portRect);
    }
}

void ClassicWindow::handleMouseDown(Point globalPt) {
    // Convert to local coordinates
    SetPort(mWindow);
    Point localPt = globalPt;
    GlobalToLocal(&localPt);

    // Check if clicking in content area
    if (mContent) {
        mContent->handleClick(localPt);
    }
}

void ClassicWindow::handleResize(int newWidth, int newHeight) {
    mWidth = newWidth;
    mHeight = newHeight;

    // Re-layout content
    layoutContent();

    // Update control positions
    Rect contentBounds = {0, 0, static_cast<short>(mHeight), static_cast<short>(mWidth)};
    if (mContent) {
        mContent->updateControlBounds(contentBounds);
    }

    // Mark for full redraw since layout changed
    mNeedsFullRedraw = true;

    // Redraw
    invalidate();
}

bool ClassicWindow::processEvent() {
    EventRecord event;
    static int eventLogCount = 0;

    // Set current window so setNeedsRedraw() can call InvalRect correctly
    setCurrentWindow(mWindow);

    // Use run loop's sleep time, but reduce it if there are pending async ops
    RunLoop& runLoop = RunLoop::shared();
    int sleepTime = runLoop.hasPendingAsync() ? 1 : runLoop.sleepTime();

    Boolean gotEvent = WaitNextEvent(everyEvent, &event, sleepTime, nullptr);

    if (gotEvent) {
        if (eventLogCount < 10) {
            char buf[128];
            std::sprintf(buf, "processEvent got event what=%d", event.what);
            DEBUG_LOG("%s", buf);
            eventLogCount++;
        }
        switch (event.what) {
            case mouseDown: {
                WindowPtr whichWindow;
                short part = FindWindow(event.where, &whichWindow);

                // Handle menu bar clicks first (before window-specific handling)
                if (part == inMenuBar) {
                    long menuResult = MenuSelect(event.where);
                    MenuBarView* menuBar = getMenuBar();
                    if (menuBar) {
                        menuBar->handleSelection(menuResult);
                    }
                    break;
                }

                // Look up the target window in the registry
                ClassicWindow* target = lookup(whichWindow);
                if (target) {
                    switch (part) {
                        case inContent:
                            SelectWindow(whichWindow);
                            target->handleMouseDown(event.where);
                            break;

                        case inDrag: {
                            Rect dragBounds = qd.screenBits.bounds;
                            InsetRect(&dragBounds, 4, 4);
                            DragWindow(whichWindow, event.where, &dragBounds);
                            break;
                        }

                        case inGoAway:
                            if (TrackGoAway(whichWindow, event.where)) {
                                if (target == this) {
                                    // Main window close → exit event loop
                                    mShouldClose = true;
                                } else {
                                    // Secondary window close → fire onClose callback
                                    if (target->mOnClose) target->mOnClose();
                                    target->mShouldClose = true;
                                }
                            }
                            break;

                        case inGrow: {
                            Rect sizeRect = {100, 100, 2000, 2000}; // min/max size
                            long newSize = GrowWindow(whichWindow, event.where, &sizeRect);
                            if (newSize != 0) {
                                short newWidth = newSize & 0xFFFF;
                                short newHeight = (newSize >> 16) & 0xFFFF;
                                SizeWindow(whichWindow, newWidth, newHeight, true);
                                target->handleResize(newWidth, newHeight);
                            }
                            break;
                        }

                        case inZoomIn:
                        case inZoomOut:
                            if (TrackBox(whichWindow, event.where, part)) {
                                SetPort(whichWindow);
                                EraseRect(&whichWindow->portRect);
                                ZoomWindow(whichWindow, part, true);
                                Rect portRect = whichWindow->portRect;
                                short newWidth = portRect.right - portRect.left;
                                short newHeight = portRect.bottom - portRect.top;
                                target->handleResize(newWidth, newHeight);
                            }
                            break;
                    }
                }
                break;
            }

            case updateEvt: {
                WindowPtr updateWindow = (WindowPtr)event.message;
                ClassicWindow* updateTarget = lookup(updateWindow);
                if (updateTarget) {
                    BeginUpdate(updateWindow);
                    updateTarget->drawContent();
                    EndUpdate(updateWindow);
                }
                break;
            }

            case keyDown:
            case autoKey: {
                char key = event.message & charCodeMask;

                // Handle command-key shortcuts via the menu system
                if (event.modifiers & cmdKey) {
                    // Check for menu shortcuts
                    long menuResult = MenuKey(key);
                    if (menuResult != 0) {
                        MenuBarView* menuBar = getMenuBar();
                        if (menuBar) {
                            menuBar->handleSelection(menuResult);
                            break;
                        }
                        // No MenuBarView — fall through to key-based fallback
                    }

                    // Cmd-W: close the frontmost window
                    if (key == 'w' || key == 'W') {
                        WindowPtr frontWin = FrontWindow();
                        ClassicWindow* frontTarget = lookup(frontWin);
                        if (frontTarget && frontTarget != this) {
                            // Secondary window — fire its close callback
                            if (frontTarget->mOnClose) frontTarget->mOnClose();
                            frontTarget->mShouldClose = true;
                        } else {
                            // Main window — close the app
                            mShouldClose = true;
                        }
                        break;
                    }

                    // Fallback: Cmd-Q always quits (even without a menu)
                    if (key == 'q' || key == 'Q') {
                        mShouldClose = true;
                        break;
                    }
                }

                // handleKeyEvent returns true if the key was handled.
                // No invalidate() needed - TEKey draws characters directly,
                // avoiding the overhead of full window redraw on each keystroke.
                // Try ColumnListView first, then ListView, then TextField, then TextEditor
#ifdef CLASSICUI_HAS_COLUMN_LIST_VIEW
                if (!ColumnListViewImpl::handleKeyEvent(event)) {
#endif
                    if (!ListViewImpl::handleKeyEvent(event)) {
                        if (!TextFieldView::handleKeyEvent(event)) {
                            TextEditorView::handleKeyEvent(event);
                        }
                    }
#ifdef CLASSICUI_HAS_COLUMN_LIST_VIEW
                }
#endif
                break;
            }

            case activateEvt: {
                WindowPtr activateWindow = (WindowPtr)event.message;
                ClassicWindow* activateTarget = lookup(activateWindow);
                if (activateTarget) {
                    if (event.modifiers & activeFlag) {
                        TextFieldView::windowActivated(activateWindow);
                        TextEditorView::windowActivated(activateWindow);
                    } else {
                        TextFieldView::windowDeactivated(activateWindow);
                        TextEditorView::windowDeactivated(activateWindow);
                    }
                }
                break;
            }
        }
    } else {
        // Null event (idle time) - process idle tasks
        if (eventLogCount < 10) {
            DEBUG_LOG("processEvent null event");
            eventLogCount++;
        }
        runLoop.processIdleTasks();
#ifdef CLASSICUI_HAS_COLUMN_LIST_VIEW
        ColumnListViewImpl::idleTick();
#endif
        ListViewImpl::idleTick();
        TextFieldView::idleTick();
        TextEditorView::idleTick();
    }

    return !mShouldClose;
}

void ClassicWindow::run() {
    while (processEvent()) {
        // Event loop continues until window should close
    }
}

} // namespace ClassicUI

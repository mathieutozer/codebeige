/*
 * ClassicApp.h - Declarative app setup for Classic Mac applications
 *
 * Provides SwiftUI-inspired App types that handle boilerplate:
 * - Toolbox initialization
 * - Thread management
 * - Event loop
 * - Window creation
 *
 * Simple App (no state management):
 *
 *   int main() {
 *       return ClassicUI::App()
 *           .title("My App")
 *           .size(400, 300)
 *           .content([]() { return MakeText("Hello!"); })
 *           .run();
 *   }
 *
 * TCA App (with state management):
 *
 *   int main() {
 *       return ClassicUI::TCAApp<AppState, AppAction>()
 *           .title("Star Wars")
 *           .size(500, 350)
 *           .initialState(AppState{})
 *           .reducer(appReducer)
 *           .content([](auto& store) { return buildUI(store); })
 *           .menuBar([](auto& store) { return buildMenuBar(store); })
 *           .shouldQuit([](const auto& s) { return s.shouldQuit; })
 *           .onLaunch([](auto& store) { store.send(Initialize{}); })
 *           .onIdle([](auto& ctx) { processCompletions(ctx); })
 *           .onShutdown([]() { cleanup(); })
 *           .run();
 *   }
 */

#pragma once

#include "ClassicUI.h"
#include "../ComposableArchitecture/ComposableArchitecture.h"
#include "../Threading/Thread.h"
#include <functional>
#include <optional>
#include <string>

// Classic Mac Toolbox headers (needed for TCAApp template's initToolbox)
#include <Quickdraw.h>
#include <Fonts.h>
#include <Windows.h>
#include <Menus.h>
#include <TextEdit.h>
#include <Dialogs.h>
#include <Memory.h>

namespace ClassicUI {

// Type alias for menu bar
using MenuBarPtr = std::shared_ptr<MenuBarView>;

// ============================================================================
// App - Simple application without TCA state management
// ============================================================================

class App {
public:
    App& title(std::string t) {
        mTitle = std::move(t);
        return *this;
    }

    App& size(int width, int height) {
        mWidth = width;
        mHeight = height;
        return *this;
    }

    App& menuBar(std::function<MenuBarPtr()> builder) {
        mMenuBarBuilder = std::move(builder);
        return *this;
    }

    App& content(std::function<ViewPtr()> builder) {
        mContentBuilder = std::move(builder);
        return *this;
    }

    App& onLaunch(std::function<void()> handler) {
        mOnLaunch = std::move(handler);
        return *this;
    }

    App& onIdle(std::function<void()> callback) {
        mOnIdle = std::move(callback);
        return *this;
    }

    App& onShutdown(std::function<void()> handler) {
        mOnShutdown = std::move(handler);
        return *this;
    }

    App& shouldQuit(std::function<bool()> predicate) {
        mShouldQuit = std::move(predicate);
        return *this;
    }

    int run();

private:
    std::string mTitle = "Untitled";
    int mWidth = 400;
    int mHeight = 300;
    std::function<MenuBarPtr()> mMenuBarBuilder;
    std::function<ViewPtr()> mContentBuilder;
    std::function<void()> mOnLaunch;
    std::function<void()> mOnIdle;
    std::function<void()> mOnShutdown;
    std::function<bool()> mShouldQuit;
};

// ============================================================================
// TCAApp - Application with TCA state management
// ============================================================================

// Forward declaration
template<typename State, typename Action>
class TCAApp;

// Context passed to callbacks, providing access to store and content rebuilding.
// Supports both windowed mode (real app) and headless mode (preview).
template<typename State, typename Action>
class AppContext {
public:
    using StoreType = TCA::Store<State, Action>;

    // Windowed mode (real app with ClassicWindow)
    AppContext(StoreType& store, ClassicWindow& window,
               std::function<ViewPtr(StoreType&)>& contentBuilder)
        : store(store)
        , mWindow(&window)
        , mContentBuilder(contentBuilder)
    {}

    // Headless mode (preview — writes rebuilt content to a ViewPtr)
    AppContext(StoreType& store, ViewPtr& rootView,
               std::function<ViewPtr(StoreType&)>& contentBuilder)
        : store(store)
        , mRootViewOutput(&rootView)
        , mContentBuilder(contentBuilder)
    {}

    StoreType& store;

    const State& state() const { return store.state(); }

    // Rebuild the entire content view
    void rebuildContent() {
        if (mContentBuilder) {
            ViewPtr newContent = mContentBuilder(store);
            if (mWindow) mWindow->setContent(newContent);
            if (mRootViewOutput) *mRootViewOutput = newContent;
        }
    }

    // Get current window bounds (global coordinates, for saving position)
    Rect windowBounds() const {
        if (mWindow) return mWindow->bounds();
        Rect empty = {0, 0, 0, 0};
        return empty;
    }

    // Opaque pointer to preview secondary windows vector.
    // Set by TCAPreviewApp in preview mode; nullptr in 68k mode.
    // Callers cast to std::vector<PreviewApp::SecondaryWindow>*.
    void* previewSecondaryWindows = nullptr;

private:
    ClassicWindow* mWindow = nullptr;
    ViewPtr* mRootViewOutput = nullptr;
    std::function<ViewPtr(StoreType&)>& mContentBuilder;
};

template<typename State, typename Action>
class TCAApp {
public:
    using StoreType = TCA::Store<State, Action>;
    using ReducerType = std::function<TCA::Effect<Action>(State&, Action)>;
    using ContextType = AppContext<State, Action>;

    TCAApp& title(std::string t) {
        mTitle = std::move(t);
        return *this;
    }

    TCAApp& size(int width, int height) {
        mWidth = width;
        mHeight = height;
        return *this;
    }

    TCAApp& initialState(State state) {
        mInitialState = std::move(state);
        return *this;
    }

    TCAApp& reducer(ReducerType r) {
        mReducer = std::move(r);
        return *this;
    }

    TCAApp& content(std::function<ViewPtr(StoreType&)> builder) {
        mContentBuilder = std::move(builder);
        return *this;
    }

    TCAApp& menuBar(std::function<MenuBarPtr(StoreType&)> builder) {
        mMenuBarBuilder = std::move(builder);
        return *this;
    }

    TCAApp& shouldQuit(std::function<bool(const State&)> predicate) {
        mShouldQuit = std::move(predicate);
        return *this;
    }

    TCAApp& onLaunch(std::function<void(StoreType&)> handler) {
        mOnLaunch = std::move(handler);
        return *this;
    }

    TCAApp& onIdle(std::function<void(ContextType&)> handler) {
        mOnIdle = std::move(handler);
        return *this;
    }

    TCAApp& onShutdown(std::function<void()> handler) {
        mOnShutdown = std::move(handler);
        return *this;
    }

    // Set explicit window bounds (for restoring saved position)
    TCAApp& bounds(Rect r) {
        mExplicitBounds = r;
        mUseExplicitBounds = true;
        return *this;
    }

#ifdef CLASSIC_PREVIEW
#include "PreviewApp.h"

    PreviewApp* preview() {
        struct TCAPreviewApp : PreviewApp {
            StoreType store;
            std::function<ViewPtr(StoreType&)> contentBuilder;
            std::function<void(ContextType&)> onIdle;
            std::function<void()> onShutdown;

            TCAPreviewApp(State initialState, ReducerType reducer,
                          std::function<ViewPtr(StoreType&)> contentBuilder,
                          std::function<void(StoreType&)> onLaunch,
                          std::function<void(ContextType&)> onIdle,
                          std::function<void()> onShutdown)
                : store(std::move(initialState), reducer)
                , contentBuilder(std::move(contentBuilder))
                , onIdle(std::move(onIdle))
                , onShutdown(std::move(onShutdown))
            {
                if (onLaunch) onLaunch(store);
                rootView = this->contentBuilder
                    ? this->contentBuilder(store) : nullptr;
                tick();
            }

            ~TCAPreviewApp() override {
                if (onShutdown) onShutdown();
            }

            void tick() override {
                if (onIdle) {
                    ContextType ctx(store, rootView, contentBuilder);
                    ctx.previewSecondaryWindows = &secondaryWindows;
                    onIdle(ctx);
                }
            }
        };

        return new TCAPreviewApp(
            std::move(mInitialState), mReducer,
            std::move(mContentBuilder), std::move(mOnLaunch),
            std::move(mOnIdle), std::move(mOnShutdown));
    }
#endif

    int run() {
        SerialDebug::detail::logTagged("TCAApp::run: initToolbox");
        // Initialize Mac Toolbox
        initToolbox();

        SerialDebug::detail::logTagged("TCAApp::run: Thread::initialize");
        // Initialize threading for cooperative multitasking
        Thread::initialize();

        SerialDebug::detail::logTagged("TCAApp::run: creating store");
        // Create the TCA store
        StoreType store(std::move(mInitialState), mReducer);

        SerialDebug::detail::logTagged("TCAApp::run: onLaunch");
        // Call launch handler BEFORE building content (so data is available)
        if (mOnLaunch) {
            mOnLaunch(store);
        }

        SerialDebug::detail::logTagged("TCAApp::run: building content");
        // Build initial content (after onLaunch, so data is loaded)
        ViewPtr content = mContentBuilder ? mContentBuilder(store) : nullptr;

        SerialDebug::detail::logTagged("TCAApp::run: creating window");
        // Create window (use explicit bounds if set, otherwise centered)
        ClassicWindow window = mUseExplicitBounds
            ? ClassicWindow(mTitle, mExplicitBounds, content)
            : ClassicWindow(mTitle, mWidth, mHeight, content);

        SerialDebug::detail::logTagged("TCAApp::run: building menuBar");
        // Build and install menu bar (keep alive for duration of app)
        MenuBarPtr menuBar;
        if (mMenuBarBuilder) {
            menuBar = mMenuBarBuilder(store);
            if (menuBar) {
                menuBar->install();
            }
        }

        SerialDebug::detail::logTagged("TCAApp::run: entering event loop");
        // Create app context for callbacks
        ContextType ctx(store, window, mContentBuilder);

        // Event loop
        while (window.processEvent()) {
            // Check quit condition
            if (mShouldQuit && mShouldQuit(store.state())) {
                break;
            }

            // Give worker threads CPU time
            Thread::yield();

            // Call idle handler (for polling dependencies, triggering rebuilds, etc.)
            if (mOnIdle) {
                mOnIdle(ctx);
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

private:
    std::string mTitle = "Untitled";
    int mWidth = 400;
    int mHeight = 300;
    Rect mExplicitBounds = {0, 0, 0, 0};
    bool mUseExplicitBounds = false;
    State mInitialState;
    ReducerType mReducer;
    std::function<ViewPtr(StoreType&)> mContentBuilder;
    std::function<MenuBarPtr(StoreType&)> mMenuBarBuilder;
    std::function<bool(const State&)> mShouldQuit;
    std::function<void(StoreType&)> mOnLaunch;
    std::function<void(ContextType&)> mOnIdle;
    std::function<void()> mOnShutdown;

    void initToolbox() {
        static bool sInitialized = false;
        if (sInitialized) return;
        sInitialized = true;

        // Expand the application heap to its maximum size immediately.
        // Without this, the heap starts at ~19KB and Retro68's malloc
        // doesn't trigger automatic heap growth, causing OOM crashes.
        MaxApplZone();

        InitGraf(&qd.thePort);
        InitFonts();
        InitWindows();
        InitMenus();
        TEInit();
        InitDialogs(nullptr);
        InitCursor();
    }
};

} // namespace ClassicUI

/*
 * ScrollView.h - Scrollable container with custom GA scrollbar drawing
 *
 * Custom-drawn scrollbar matching the classic Mac Grayscale Appearance.
 * Uses QuickDraw primitives so rendering works in all 3 environments:
 * real 68k, mock/test (FrameBuffer), and preview (ClassicPreviewEngine).
 *
 * Example usage:
 *
 *   auto content = MakeOutlineView(items);
 *   auto scrollable = MakeScrollView(content);
 */

#pragma once

#include "ClassicUI.h"

namespace ClassicUI {

// Part codes for scrollbar hit testing
enum ScrollbarPart {
    kScrollNoPart     = 0,
    kScrollUpArrow    = 1,
    kScrollDownArrow  = 2,
    kScrollPageUp     = 3,
    kScrollPageDown   = 4,
    kScrollThumb      = 5
};

class ScrollViewImpl : public ContainerView {
public:
    ScrollViewImpl(ViewPtr content = nullptr);
    ~ScrollViewImpl() override;

    // Set the content to scroll
    void setContent(ViewPtr content);
    ViewPtr content() const { return mContent; }

    // Scroll position
    int scrollOffset() const { return mScrollOffset; }
    void setScrollOffset(int offset);
    void scrollToTop();
    void scrollToBottom();

    const char* viewTypeName() const override { return "ScrollView"; }

    // View overrides
    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;
    void createControls(WindowPtr window, const Rect& bounds) override;
    void destroyControls() override;

    // Arrow pressed state (for visual feedback during tracking)
    bool isUpArrowPressed() const { return mUpArrowPressed; }
    bool isDownArrowPressed() const { return mDownArrowPressed; }

    // Custom drawing methods (public for snapshot testing)
    void drawScrollbar(const Rect& scrollRect);
    static void drawArrowUp(const Rect& arrowRect, bool pressed = false);
    static void drawArrowDown(const Rect& arrowRect, bool pressed = false);
    static void drawTrack(const Rect& trackRect);
    static void drawThumb(const Rect& thumbRect);

private:
    ViewPtr mContent;
    WindowPtr mWindow = nullptr;

    int mScrollOffset = 0;
    int mContentHeight = 0;
    bool mUpArrowPressed = false;
    bool mDownArrowPressed = false;

    static constexpr int kScrollbarWidth = 16;
    static constexpr int kArrowHeight = 16; // Arrow button height (includes border)
    static constexpr int kMinThumbHeight = 16;

    // Geometry helpers
    Rect scrollbarRect() const;
    Rect upArrowRect(const Rect& sbRect) const;
    Rect downArrowRect(const Rect& sbRect) const;
    Rect trackAreaRect(const Rect& sbRect) const;
    Rect thumbRect(const Rect& sbRect) const;
    int thumbHeight() const;

    // Hit testing
    ScrollbarPart hitTestScrollbar(Point pt) const;
    bool handleScrollbarClick(Point localPt);

    int contentHeight() const;
    int visibleHeight() const;
    int maxScrollOffset() const;
};

// Factory function
inline std::shared_ptr<ScrollViewImpl> ScrollView(ViewPtr content = nullptr) {
    return std::make_shared<ScrollViewImpl>(content);
}

} // namespace ClassicUI

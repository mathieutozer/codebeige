/*
 * ScrollView.cpp - Custom GA scrollbar drawing implementation
 *
 * Replaces native Control Manager scrollbar with pixel-accurate custom
 * drawing matching the classic Mac Grayscale Appearance. Drawing uses
 * QuickDraw primitives that route to FrameBuffer in test/preview.
 */

#include "ScrollView.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"

#include <yoga/Yoga.h>
#include <Quickdraw.h>

namespace ClassicUI {

ScrollViewImpl::ScrollViewImpl(ViewPtr content)
    : ContainerView({})
{
    YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionColumn);
    YGNodeStyleSetFlexGrow(mYogaNode, 1);
    YGNodeStyleSetOverflow(mYogaNode, YGOverflowScroll);

    if (content) {
        setContent(content);
    }
}

ScrollViewImpl::~ScrollViewImpl() {
}

void ScrollViewImpl::setContent(ViewPtr content) {
    // Remove old content
    if (mContent) {
        auto it = std::find(mChildren.begin(), mChildren.end(), mContent);
        if (it != mChildren.end()) {
            YGNodeRemoveChild(mYogaNode, mContent->yogaNode());
            mChildren.erase(it);
        }
    }

    mContent = content;
    if (mContent) {
        mChildren.push_back(mContent);
        mContent->setParent(this);
        YGNodeInsertChild(mYogaNode, mContent->yogaNode(), 0);
        mContent->setShowsScrollbar(false);
    }

    mScrollOffset = 0;
}

void ScrollViewImpl::setScrollOffset(int offset) {
    int maxOff = maxScrollOffset();
    if (offset < 0) offset = 0;
    if (offset > maxOff) offset = maxOff;
    mScrollOffset = offset;
}

void ScrollViewImpl::scrollToTop() {
    mScrollOffset = 0;
}

void ScrollViewImpl::scrollToBottom() {
    mScrollOffset = maxScrollOffset();
}

int ScrollViewImpl::contentHeight() const {
    if (mContent) {
        int naturalHeight = mContent->scrollableContentHeight();
        if (naturalHeight >= 0) {
            return naturalHeight;
        }
        return static_cast<int>(YGNodeLayoutGetHeight(mContent->yogaNode()));
    }
    return 0;
}

int ScrollViewImpl::visibleHeight() const {
    Rect bounds = absoluteFrame();
    return bounds.bottom - bounds.top;
}

int ScrollViewImpl::maxScrollOffset() const {
    int ch = contentHeight();
    int vh = visibleHeight();
    int maxOff = ch - vh;
    if (maxOff < 0) maxOff = 0;
    return maxOff;
}

// ============================================================================
// Geometry helpers
// ============================================================================

Rect ScrollViewImpl::scrollbarRect() const {
    Rect bounds = absoluteFrame();
    Rect sbRect;
    sbRect.left = bounds.right - kScrollbarWidth;
    sbRect.top = bounds.top;
    sbRect.right = bounds.right;
    sbRect.bottom = bounds.bottom;
    return sbRect;
}

Rect ScrollViewImpl::upArrowRect(const Rect& sbRect) const {
    Rect r;
    r.left = sbRect.left;
    r.top = sbRect.top;
    r.right = sbRect.right;
    r.bottom = sbRect.top + kArrowHeight;
    return r;
}

Rect ScrollViewImpl::downArrowRect(const Rect& sbRect) const {
    Rect r;
    r.left = sbRect.left;
    r.top = sbRect.bottom - kArrowHeight;
    r.right = sbRect.right;
    r.bottom = sbRect.bottom;
    return r;
}

Rect ScrollViewImpl::trackAreaRect(const Rect& sbRect) const {
    Rect r;
    r.left = sbRect.left;
    r.top = sbRect.top + kArrowHeight;
    r.right = sbRect.right;
    r.bottom = sbRect.bottom - kArrowHeight;
    return r;
}

int ScrollViewImpl::thumbHeight() const {
    int ch = contentHeight();
    int vh = visibleHeight();
    if (ch <= 0 || vh <= 0) return 0;

    Rect sbRect = scrollbarRect();
    int trackH = (sbRect.bottom - kArrowHeight) - (sbRect.top + kArrowHeight);
    if (trackH <= 0) return 0;

    int th = (vh * trackH) / ch;
    if (th < kMinThumbHeight) th = kMinThumbHeight;
    if (th > trackH) th = trackH;
    return th;
}

Rect ScrollViewImpl::thumbRect(const Rect& sbRect) const {
    int maxOff = maxScrollOffset();
    if (maxOff <= 0) return {0, 0, 0, 0};

    Rect track = trackAreaRect(sbRect);
    int trackH = track.bottom - track.top;
    int th = thumbHeight();
    if (th <= 0) return {0, 0, 0, 0};

    int usableH = trackH - th;
    int thumbTop = track.top;
    if (usableH > 0) {
        thumbTop += (mScrollOffset * usableH) / maxOff;
    }

    Rect r;
    r.left = sbRect.left;
    r.top = static_cast<short>(thumbTop);
    r.right = sbRect.right;
    r.bottom = static_cast<short>(thumbTop + th);
    return r;
}

// ============================================================================
// Control lifecycle (kept for content child controls)
// ============================================================================

void ScrollViewImpl::createControls(WindowPtr window, const Rect& bounds) {
    mWindow = window;
    if (mContent) {
        Rect contentBounds = bounds;
        contentBounds.right -= kScrollbarWidth;
        mContent->createControls(window, contentBounds);
    }
}

void ScrollViewImpl::destroyControls() {
    if (mContent) {
        mContent->destroyControls();
    }
    mWindow = nullptr;
}

// ============================================================================
// Custom scrollbar drawing
// ============================================================================

void ScrollViewImpl::drawArrowUp(const Rect& arrowRect, bool pressed) {
    // Interior rect (inside the 1px black border)
    short left = arrowRect.left + 1;
    short top = arrowRect.top + 1;
    short right = arrowRect.right - 1;
    short bottom = arrowRect.bottom - 1;

    // White highlight: top row and left column
    GA::SetForeColor(GA::kWhite);
    MoveTo(left, top);
    LineTo(right - 2, top);
    MoveTo(left, top);
    LineTo(left, bottom - 2);

    // Gray8 shadow: right column and bottom row
    GA::SetForeColor(GA::kGray8);
    MoveTo(right - 1, top);
    LineTo(right - 1, bottom - 1);
    MoveTo(left, bottom - 1);
    LineTo(right - 1, bottom - 1);

    // Face fill: Gray2
    if (right - 1 > left + 1 && bottom - 1 > top + 1) {
        Rect faceRect;
        faceRect.left = left + 1;
        faceRect.top = top + 1;
        faceRect.right = right - 1;
        faceRect.bottom = bottom - 1;
        GA::SetForeColor(GA::kGray2);
        PaintRect(&faceRect);
    }

    // Arrow icon coordinates relative to interior origin
    short ix = left;
    short iy = top;

    // Up arrow from reference pixel data:
    // Row 3 (iy+2): tip at col 6
    RGBColor outline = GA::GetColor(GA::kScrollOutline);
    RGBColor fill = GA::GetColor(GA::kScrollArrowFill);

    GA::PaintColorPixel(ix + 6, iy + 2, outline);

    // Row 4: outline-fill-outline
    GA::PaintColorPixel(ix + 5, iy + 3, outline);
    GA::PaintColorPixel(ix + 6, iy + 3, fill);
    GA::PaintColorPixel(ix + 7, iy + 3, outline);

    // Row 5
    GA::PaintColorPixel(ix + 4, iy + 4, outline);
    GA::PaintColorPixel(ix + 5, iy + 4, fill);
    GA::PaintColorPixel(ix + 6, iy + 4, fill);
    GA::PaintColorPixel(ix + 7, iy + 4, fill);
    GA::PaintColorPixel(ix + 8, iy + 4, outline);

    // Row 6
    GA::PaintColorPixel(ix + 3, iy + 5, outline);
    for (short c = 4; c <= 8; c++) GA::PaintColorPixel(ix + c, iy + 5, fill);
    GA::PaintColorPixel(ix + 9, iy + 5, outline);

    // Row 7
    GA::PaintColorPixel(ix + 2, iy + 6, outline);
    for (short c = 3; c <= 9; c++) GA::PaintColorPixel(ix + c, iy + 6, fill);
    GA::PaintColorPixel(ix + 10, iy + 6, outline);

    // Row 8 (base bar): outline 1-4, fill 5-7, outline 8-11
    for (short c = 1; c <= 4; c++) GA::PaintColorPixel(ix + c, iy + 7, outline);
    for (short c = 5; c <= 7; c++) GA::PaintColorPixel(ix + c, iy + 7, fill);
    for (short c = 8; c <= 11; c++) GA::PaintColorPixel(ix + c, iy + 7, outline);

    // Rows 9-11 (stem)
    for (int row = 8; row <= 10; row++) {
        GA::PaintColorPixel(ix + 4, iy + row, outline);
        for (short c = 5; c <= 7; c++) GA::PaintColorPixel(ix + c, iy + row, fill);
        GA::PaintColorPixel(ix + 8, iy + row, outline);
    }

    // Row 12: bottom of stem
    for (short c = 4; c <= 8; c++) GA::PaintColorPixel(ix + c, iy + 11, outline);
}

void ScrollViewImpl::drawArrowDown(const Rect& arrowRect, bool pressed) {
    short left = arrowRect.left + 1;
    short top = arrowRect.top + 1;
    short right = arrowRect.right - 1;
    short bottom = arrowRect.bottom - 1;

    // White highlight: top row and left column
    GA::SetForeColor(GA::kWhite);
    MoveTo(left, top);
    LineTo(right - 2, top);
    MoveTo(left, top);
    LineTo(left, bottom - 2);

    // Gray8 shadow: right column and bottom row
    GA::SetForeColor(GA::kGray8);
    MoveTo(right - 1, top);
    LineTo(right - 1, bottom - 1);
    MoveTo(left, bottom - 1);
    LineTo(right - 1, bottom - 1);

    // Face fill: Gray2
    if (right - 1 > left + 1 && bottom - 1 > top + 1) {
        Rect faceRect;
        faceRect.left = left + 1;
        faceRect.top = top + 1;
        faceRect.right = right - 1;
        faceRect.bottom = bottom - 1;
        GA::SetForeColor(GA::kGray2);
        PaintRect(&faceRect);
    }

    short ix = left;
    short iy = top;

    RGBColor outline = GA::GetColor(GA::kScrollOutline);
    RGBColor fill = GA::GetColor(GA::kScrollArrowFill);

    // Down arrow (vertically mirrored up arrow):
    // Row 3: top of stem
    for (short c = 4; c <= 8; c++) GA::PaintColorPixel(ix + c, iy + 2, outline);

    // Rows 4-6: stem
    for (int row = 3; row <= 5; row++) {
        GA::PaintColorPixel(ix + 4, iy + row, outline);
        for (short c = 5; c <= 7; c++) GA::PaintColorPixel(ix + c, iy + row, fill);
        GA::PaintColorPixel(ix + 8, iy + row, outline);
    }

    // Row 7 (base bar): outline 1-4, fill 5-7, outline 8-11
    for (short c = 1; c <= 4; c++) GA::PaintColorPixel(ix + c, iy + 6, outline);
    for (short c = 5; c <= 7; c++) GA::PaintColorPixel(ix + c, iy + 6, fill);
    for (short c = 8; c <= 11; c++) GA::PaintColorPixel(ix + c, iy + 6, outline);

    // Row 8
    GA::PaintColorPixel(ix + 2, iy + 7, outline);
    for (short c = 3; c <= 9; c++) GA::PaintColorPixel(ix + c, iy + 7, fill);
    GA::PaintColorPixel(ix + 10, iy + 7, outline);

    // Row 9
    GA::PaintColorPixel(ix + 3, iy + 8, outline);
    for (short c = 4; c <= 8; c++) GA::PaintColorPixel(ix + c, iy + 8, fill);
    GA::PaintColorPixel(ix + 9, iy + 8, outline);

    // Row 10
    GA::PaintColorPixel(ix + 4, iy + 9, outline);
    for (short c = 5; c <= 7; c++) GA::PaintColorPixel(ix + c, iy + 9, fill);
    GA::PaintColorPixel(ix + 8, iy + 9, outline);

    // Row 11
    GA::PaintColorPixel(ix + 5, iy + 10, outline);
    GA::PaintColorPixel(ix + 6, iy + 10, fill);
    GA::PaintColorPixel(ix + 7, iy + 10, outline);

    // Row 12: tip
    GA::PaintColorPixel(ix + 6, iy + 11, outline);
}

void ScrollViewImpl::drawTrack(const Rect& trackRect) {
    // 25% dither pattern: Gray8 dots on Gray2 background
    // Interior (inside 1px black border left/right)
    short innerLeft = trackRect.left + 1;
    short innerRight = trackRect.right - 1;

    RGBColor gray2 = GA::GetColor(GA::kGray2);
    RGBColor gray8 = GA::GetColor(GA::kGray8);

    for (short y = trackRect.top; y < trackRect.bottom; y++) {
        int rowParity = (y - trackRect.top) & 1;
        for (short x = innerLeft; x < innerRight; x++) {
            int col = x - innerLeft;
            bool isDot;
            if (rowParity == 0) {
                isDot = (col % 4 == 3);
            } else {
                isDot = (col % 4 == 1);
            }
            GA::PaintColorPixel(x, y, isDot ? gray8 : gray2);
        }
    }
}

void ScrollViewImpl::drawThumb(const Rect& tRect) {
    // Interior (inside 1px black border left/right)
    short left = tRect.left + 1;
    short top = tRect.top;
    short right = tRect.right - 1;
    short bottom = tRect.bottom;
    short innerW = right - left;
    short innerH = bottom - top;
    if (innerW <= 0 || innerH <= 0) return;

    RGBColor purple1 = GA::GetColor(GA::kPurple1);
    RGBColor sbOutline = GA::GetColor(GA::kScrollOutline);
    RGBColor gray5 = GA::GetColor(GA::kGray5);
    RGBColor arrowFill = GA::GetColor(GA::kScrollArrowFill);
    RGBColor grooveDark = GA::GetColor(GA::kScrollGrooveDark);

    // Top row: Purple1 highlight
    for (short x = left; x < right - 1; x++) {
        GA::PaintColorPixel(x, top, purple1);
    }
    // Top-right corner of top row
    GA::PaintColorPixel(right - 1, top, sbOutline);

    // Left column: Purple1 highlight
    for (short y = top; y < bottom - 1; y++) {
        GA::PaintColorPixel(left, y, purple1);
    }

    // Right column: ScrollOutline shadow
    for (short y = top; y < bottom; y++) {
        GA::PaintColorPixel(right - 1, y, sbOutline);
    }

    // Bottom row: ScrollOutline shadow
    for (short x = left; x < right; x++) {
        GA::PaintColorPixel(x, bottom - 1, sbOutline);
    }

    // Face fill: Gray5
    for (short y = top + 1; y < bottom - 1; y++) {
        for (short x = left + 1; x < right - 1; x++) {
            GA::PaintColorPixel(x, y, gray5);
        }
    }

    // Horizontal groove lines in center
    // Grooves span from left+4 to left+9 (6 pixels wide)
    short grooveLeft = left + 4;
    short grooveRight = left + 9;
    if (grooveRight > right - 2) grooveRight = right - 2;

    // Number of groove rows (max 10, leaving 2px top/bottom margin)
    int grooveRows = innerH - 4;
    if (grooveRows > 10) grooveRows = 10;
    if (grooveRows <= 0) return;

    // Center grooves vertically within the thumb face
    short grooveStartY = top + 2 + (innerH - 4 - grooveRows) / 2;

    for (int i = 0; i < grooveRows; i++) {
        short gy = grooveStartY + i;
        if (gy >= bottom - 1) break;

        RGBColor lineColor;
        if (i == 0) {
            lineColor = arrowFill; // First line: medium purple
        } else if (i % 2 == 1) {
            lineColor = purple1;   // Odd: light highlight
        } else {
            lineColor = grooveDark; // Even: dark groove
        }

        for (short x = grooveLeft; x <= grooveRight; x++) {
            GA::PaintColorPixel(x, gy, lineColor);
        }
    }
}

void ScrollViewImpl::drawScrollbar(const Rect& scrollRect) {
    int ch = contentHeight();
    int vh = visibleHeight();

    // Black border frame
    ForeColor(blackColor);
    FrameRect(&scrollRect);

    if (ch <= vh) {
        // No scrolling needed - fill with inactive face
        Rect innerRect = scrollRect;
        InsetRect(&innerRect, 1, 1);
        GA::SetForeColor(GA::kGray2);
        PaintRect(&innerRect);
        return;
    }

    // Draw arrow buttons
    Rect upRect = upArrowRect(scrollRect);
    Rect downRect = downArrowRect(scrollRect);
    drawArrowUp(upRect, mUpArrowPressed);
    drawArrowDown(downRect, mDownArrowPressed);

    // Draw track area
    Rect track = trackAreaRect(scrollRect);
    drawTrack(track);

    // Draw thumb
    Rect thumb = thumbRect(scrollRect);
    if (thumb.bottom > thumb.top) {
        drawThumb(thumb);
    }
}

// ============================================================================
// Drawing
// ============================================================================

void ScrollViewImpl::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();

    EraseRect(&bounds);

    mContentHeight = contentHeight();

    // Determine content area (excluding scrollbar)
    Rect contentArea = bounds;
    if (mContentHeight > visibleHeight()) {
        contentArea.right -= kScrollbarWidth;
    }

    // Set up clipping for content area
    Rect clipRect = contentArea;

    RgnHandle oldClip = NewRgn();
    GetClip(oldClip);
    RgnHandle contentClip = NewRgn();
    RectRgn(contentClip, &clipRect);
    SetClip(contentClip);

    // Draw content with scroll offset
    if (mContent) {
        Rect contentFrame;
        contentFrame.left = clipRect.left;
        contentFrame.top = clipRect.top;
        contentFrame.right = clipRect.right;
        contentFrame.bottom = clipRect.bottom;
        mContent->setAbsoluteFrame(contentFrame);
        mContent->setParentScrollOffset(mScrollOffset);
        mContent->draw(clipRect);
    }

    // Restore clipping
    SetClip(oldClip);
    DisposeRgn(contentClip);
    DisposeRgn(oldClip);

    // Draw scrollbar if needed
    if (mContentHeight > visibleHeight()) {
        Rect sbRect = scrollbarRect();
        drawScrollbar(sbRect);
    }

    PenNormal();
    ForeColor(blackColor);
    clearNeedsRedraw();
}

// ============================================================================
// Hit testing and click handling
// ============================================================================

ScrollbarPart ScrollViewImpl::hitTestScrollbar(Point pt) const {
    Rect sbRect = scrollbarRect();

    if (!PtInRect(pt, &sbRect)) return kScrollNoPart;

    int ch = contentHeight();
    int vh = visibleHeight();
    if (ch <= vh) return kScrollNoPart;

    Rect upRect = upArrowRect(sbRect);
    if (PtInRect(pt, &upRect)) return kScrollUpArrow;

    Rect downRect = downArrowRect(sbRect);
    if (PtInRect(pt, &downRect)) return kScrollDownArrow;

    Rect thumb = thumbRect(sbRect);
    if (thumb.bottom > thumb.top && PtInRect(pt, &thumb)) return kScrollThumb;

    Rect track = trackAreaRect(sbRect);
    if (PtInRect(pt, &track)) {
        if (pt.v < thumb.top) return kScrollPageUp;
        return kScrollPageDown;
    }

    return kScrollNoPart;
}

bool ScrollViewImpl::handleClick(Point localPt) {
    Rect bounds = absoluteFrame();
    if (!PtInRect(localPt, &bounds)) return false;

    if (handleScrollbarClick(localPt)) return true;

    if (mContent) {
        return mContent->handleClick(localPt);
    }
    return false;
}

bool ScrollViewImpl::handleScrollbarClick(Point localPt) {
    ScrollbarPart part = hitTestScrollbar(localPt);
    if (part == kScrollNoPart) return false;

    int maxOff = maxScrollOffset();
    if (maxOff <= 0) return true;

    int pageSize = visibleHeight() - 20;
    if (pageSize < 20) pageSize = 20;

    if (part == kScrollThumb) {
        Rect sbRect = scrollbarRect();
        Rect track = trackAreaRect(sbRect);
        int trackH = track.bottom - track.top;
        int th = thumbHeight();
        int usableH = trackH - th;

        Rect thumb = thumbRect(sbRect);
        int dragOffset = localPt.v - thumb.top;

        Point mousePt;
        while (StillDown()) {
            GetMouse(&mousePt);
            int newThumbTop = mousePt.v - dragOffset;
            if (newThumbTop < track.top) newThumbTop = track.top;
            if (newThumbTop > track.top + usableH) newThumbTop = track.top + usableH;

            int newValue = usableH > 0 ?
                ((newThumbTop - track.top) * maxOff) / usableH : 0;
            if (newValue != mScrollOffset) {
                mScrollOffset = newValue;
                Rect contentBounds = absoluteFrame();
                InvalRect(&contentBounds);
            }
        }
    } else if (part == kScrollUpArrow) {
        while (StillDown()) {
            Point mousePt;
            GetMouse(&mousePt);
            if (hitTestScrollbar(mousePt) == kScrollUpArrow) {
                if (mScrollOffset > 0) {
                    mScrollOffset -= 20;
                    if (mScrollOffset < 0) mScrollOffset = 0;
                    Rect contentBounds = absoluteFrame();
                    InvalRect(&contentBounds);
                }
            }
        }
    } else if (part == kScrollDownArrow) {
        while (StillDown()) {
            Point mousePt;
            GetMouse(&mousePt);
            if (hitTestScrollbar(mousePt) == kScrollDownArrow) {
                if (mScrollOffset < maxOff) {
                    mScrollOffset += 20;
                    if (mScrollOffset > maxOff) mScrollOffset = maxOff;
                    Rect contentBounds = absoluteFrame();
                    InvalRect(&contentBounds);
                }
            }
        }
    } else if (part == kScrollPageUp) {
        mScrollOffset -= pageSize;
        if (mScrollOffset < 0) mScrollOffset = 0;
        Rect contentBounds = absoluteFrame();
        InvalRect(&contentBounds);
    } else if (part == kScrollPageDown) {
        mScrollOffset += pageSize;
        if (mScrollOffset > maxOff) mScrollOffset = maxOff;
        Rect contentBounds = absoluteFrame();
        InvalRect(&contentBounds);
    }

    return true;
}

} // namespace ClassicUI

/*
 * Text - Implementation
 */

#include "Text.h"

#include <Quickdraw.h>
#include <Fonts.h>

#include <cstring>

namespace ClassicUI {

/// Measure text width using QuickDraw's StringWidth after setting the font.
/// This gives the exact rendered width rather than a rough estimate.
static int measureTextWidth(const std::string& text, int fontSize, bool bold) {
    // Save current font state so we don't pollute the GrafPort
    // (e.g., the Window Manager uses port state to draw title bars)
    short savedFont = qd.thePort->txFont;
    short savedSize = qd.thePort->txSize;
    short savedFace = qd.thePort->txFace;

    TextFont(1); // Geneva
    TextSize(fontSize);
    TextFace(bold ? 1 : 0);

    Str255 pstr;
    size_t len = text.length();
    if (len > 255) len = 255;
    pstr[0] = len;
    std::memcpy(&pstr[1], text.c_str(), len);

    int width = StringWidth(pstr);

    // Restore font state
    TextFont(savedFont);
    TextSize(savedSize);
    TextFace(savedFace);

    return width;
}

TextView::TextView(const std::string& text)
    : mText(text)
{
    // Use QuickDraw measurement for accurate Yoga sizing
    int measuredWidth = measureTextWidth(mText, mFontSize, mBold);
    int estimatedHeight = mFontSize + 4;

    YGNodeStyleSetWidth(mYogaNode, measuredWidth);
    YGNodeStyleSetHeight(mYogaNode, estimatedHeight);
}

void TextView::draw(const Rect& parentBounds) {
    // Use pre-computed absolute frame from resolveFrames phase
    Rect bounds = absoluteFrame();

    // Set font
    TextFont(1); // Geneva
    TextSize(mFontSize);
    if (mBold) {
        TextFace(1); // bold style = 1
    } else {
        TextFace(0);
    }

    // Convert to Pascal string for drawing
    Str255 pstr;
    size_t len = mText.length();
    if (len > 255) len = 255;
    pstr[0] = len;
    std::memcpy(&pstr[1], mText.c_str(), len);

    // Erase: if layout changed, Yoga gave us a new frame — erase the old
    // frame too so stale pixels from the previous position are cleared.
    if (layoutChanged()) {
        Rect prevFrame = previousFrame();
        if (prevFrame.right > prevFrame.left && prevFrame.bottom > prevFrame.top) {
            EraseRect(&prevFrame);
        }
        clearLayoutChanged();
    }
    EraseRect(&bounds);

    // Draw text at baseline
    MoveTo(bounds.left, bounds.bottom - 3);
    DrawString(pstr);

    clearNeedsRedraw();
}

void TextView::setText(const std::string& text) {
    if (mText == text) return;
    mText = text;
    // Use QuickDraw for accurate width
    int measuredWidth = measureTextWidth(mText, mFontSize, mBold);
    YGNodeStyleSetWidth(mYogaNode, measuredWidth);
    setNeedsLayout();
}

void TextView::setTextContent(const std::string& text) {
    // Delegate to setText so the full Yoga layout pipeline runs:
    // setNeedsLayout → layoutContent → resolveFrames (saves previousFrame)
    // → draw (erases old + new frames).
    setText(text);
}

TextView& TextView::fontSize(int size) {
    mFontSize = size;
    // Re-measure width with updated font size
    int measuredWidth = measureTextWidth(mText, mFontSize, mBold);
    YGNodeStyleSetWidth(mYogaNode, measuredWidth);
    YGNodeStyleSetHeight(mYogaNode, size + 4);
    return *this;
}

TextView& TextView::bold() {
    mBold = true;
    // Re-measure width with bold style
    int measuredWidth = measureTextWidth(mText, mFontSize, mBold);
    YGNodeStyleSetWidth(mYogaNode, measuredWidth);
    return *this;
}

} // namespace ClassicUI

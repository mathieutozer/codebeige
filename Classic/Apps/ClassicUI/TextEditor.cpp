/*
 * TextEditor - Implementation
 */

#include "TextEditor.h"
#include "AsyncImage.h"
#include "SerialDebug.h"

#include <Quickdraw.h>
#include <Windows.h>
#include <Controls.h>
#include <TextEdit.h>
#include <Scrap.h>
#include <Events.h>

#include <cstring>
#include <cstdio>
#include <algorithm>

// Scroll logging disabled for now
#define SCROLL_LOG(...) ((void)0)

namespace ClassicUI {

// Static members
TextEditorView* TextEditorView::sActiveEditor = nullptr;
ControlActionUPP TextEditorView::sScrollActionUPP = nullptr;
std::set<TextEditorView*> TextEditorView::sValidEditors;

// Scrollbar constants
static const short kScrollbarWidth = 16;
static const short kScrollPageLines = 5;  // Lines to scroll per page click
static const short kGrowBoxSize = 15;     // Size of window grow box to avoid

// Control part constants for scrollbar (must be before handleClick)
static const short kInUpButton = 20;
static const short kInDownButton = 21;
static const short kInPageUp = 22;
static const short kInPageDown = 23;
static const short kInThumb = 129;  // inThumb/kControlIndicatorPart

// Global for scroll action callback (needed for classic Mac callbacks)
static TextEditorView* sScrollingEditor = nullptr;

TextEditorView::TextEditorView(const std::string& text)
    : mText(text)
{
    YGNodeStyleSetWidth(mYogaNode, 220);
    YGNodeStyleSetHeight(mYogaNode, 100);
    sValidEditors.insert(this);  // Track for callback safety
}

TextEditorView::~TextEditorView() {
    sValidEditors.erase(this);  // Remove from valid set before destruction
    destroyControls();
}

void TextEditorView::applyStyle() {
    if (!mTextHandle) return;

    TEPtr te = *mTextHandle;
    te->txFont = mFontID;
    te->txSize = mFontSize;
    te->txFace = mFontFace;
}

void TextEditorView::createControls(WindowPtr window, const Rect& bounds) {
    destroyControls();

    mWindow = window;
    mBounds = bounds;
    char buf[128];
    std::sprintf(buf, "TextEditorView::createControls bounds=(%d,%d)-(%d,%d)", bounds.left, bounds.top, bounds.right, bounds.bottom);
    DEBUG_LOG("%s", buf);

    // Calculate view rect, leaving room for scrollbar if needed
    Rect viewRect = bounds;
    viewRect.top += mVInset;
    viewRect.bottom -= mVInset;
    viewRect.left += mHInset;
    if (mScrollMode != ScrollMode::None) {
        viewRect.right -= kScrollbarWidth;
        viewRect.bottom -= kGrowBoxSize;
    } else {
        viewRect.right -= mHInset;
    }

    Rect destRect = viewRect;
    destRect.bottom = 32767; // allow text to flow vertically

    SetPort(window);
    // Note: TEStyleNew causes hangs/crashes, so we use regular TENew
    // Styled text (different font sizes) not supported, but we can draw
    // strikethrough manually via QuickDraw
    mTextHandle = TENew(&destRect, &viewRect);
    if (!mTextHandle) {
        DEBUG_LOG("TextEditorView::createControls TENew failed");
        return;
    }

    applyStyle();
    setText(mText);

    // Note: Style runs (different font sizes per block) are not applied here
    // because TESetStyle requires TEStyleNew which causes system hangs.
    // Strikethrough is handled separately via QuickDraw line drawing in draw().

    TESetSelect(0, (*mTextHandle)->teLength, mTextHandle);

    // Create scrollbar after TextEdit is ready
    if (mShowScrollbarBorder) {
        createScrollbar();
    } else {
        updateScrollbar();
    }

    if (mAutoFocus) {
        activate();
    }

    DEBUG_LOG("TextEditorView::createControls finished");
}

void TextEditorView::destroyControls() {
    destroyScrollbar();

    if (mTextHandle) {
        if (mIsActive) {
            TEDeactivate(mTextHandle);
        }
        TEDispose(mTextHandle);
        mTextHandle = nullptr;
    }

    if (sActiveEditor == this) {
        sActiveEditor = nullptr;
    }

    mWindow = nullptr;
    mIsActive = false;
}

void TextEditorView::updateControlBounds(const Rect& bounds) {
    mBounds = bounds;
    if (!mTextHandle) {
        return;
    }

    // Calculate view rect, leaving room for scrollbar if needed
    Rect viewRect = bounds;
    viewRect.top += mVInset;
    viewRect.bottom -= mVInset;
    viewRect.left += mHInset;
    if (mScrollMode != ScrollMode::None) {
        viewRect.right -= kScrollbarWidth;
        viewRect.bottom -= kGrowBoxSize;
    } else {
        viewRect.right -= mHInset;
    }

    Rect destRect = viewRect;
    destRect.bottom = 32767;

    TEPtr te = *mTextHandle;
    te->viewRect = viewRect;
    te->destRect = destRect;

    TECalText(mTextHandle);

    // Update scrollbar position and size (leave room for grow box)
    if (mVScrollbar) {
        Rect scrollRect;
        scrollRect.left = bounds.right - kScrollbarWidth;
        scrollRect.top = bounds.top;
        scrollRect.right = bounds.right;
        scrollRect.bottom = bounds.bottom - kGrowBoxSize;
        MoveControl(mVScrollbar, scrollRect.left, scrollRect.top);
        SizeControl(mVScrollbar, scrollRect.right - scrollRect.left, scrollRect.bottom - scrollRect.top);
    }

    updateScrollbar();
    redraw();
}

void TextEditorView::redraw() {
    if (mWindow) {
        InvalRect(&mBounds);
    }
}

void TextEditorView::draw(const Rect& parentBounds) {
    // Use pre-computed absolute frame from resolveFrames phase
    Rect bounds = absoluteFrame();
    mBounds = bounds;

    // Calculate text area (excluding scrollbar)
    bool wantsScrollbar = (mScrollMode != ScrollMode::None);
    if (wantsScrollbar) {
        updateScrollbar();
    }
    Rect textAreaBounds = bounds;
    if (wantsScrollbar) {
        textAreaBounds.right -= kScrollbarWidth;
    }

    // Background and border for text area
    PenState penState;
    GetPenState(&penState);
    PenNormal();
    EraseRect(&textAreaBounds);
    if (mShowBorder) {
        FrameRect(&textAreaBounds);
    }

    if (mShowFocusRing && mIsActive && !wantsScrollbar) {
        // Only draw focus ring when there's no scrollbar
        // The scrollbar provides visual boundary when present
        Rect focusRect = textAreaBounds;
        InsetRect(&focusRect, -1, -1);
        FrameRect(&focusRect);
    }
    SetPenState(&penState);

    if (mTextHandle && mWindow) {
        SetPort(mWindow);
        Rect clip = textAreaBounds;
        if (mShowBorder) {
            InsetRect(&clip, 1, 1);  // Clip inside the border
        }
        ClipRect(&clip);
        TEUpdate(&textAreaBounds, mTextHandle);

        // Draw strikethrough lines for completed todos
        if (!mStrikethroughRanges.empty()) {
            TEPtr te = *mTextHandle;
            short textLen = te->teLength;
            short fontAscent = te->fontAscent;
            Rect destRect = te->destRect;

            PenNormal();

            for (const auto& range : mStrikethroughRanges) {
                short rangeStart = range.first;
                short rangeEnd = range.first + range.second;

                // Bounds check - skip invalid ranges
                if (rangeStart < 0 || rangeStart >= textLen) continue;
                if (rangeEnd > textLen) rangeEnd = textLen;
                if (rangeStart >= rangeEnd) continue;

                // Get the start and end points using TEGetPoint
                // TEGetPoint returns the point at the baseline of the character
                Point startPt = TEGetPoint(rangeStart, mTextHandle);
                Point endPt = TEGetPoint(rangeEnd, mTextHandle);

                // Calculate Y position - TEGetPoint.v is at baseline
                // Move up by 2/3 of ascent to center the line through the text
                short y = startPt.v - (fontAscent * 2 / 3);

                // If start and end are on same line, draw single line
                if (startPt.v == endPt.v) {
                    MoveTo(startPt.h, y);
                    LineTo(endPt.h, y);
                } else {
                    // Multi-line: draw from start to right edge, then left to end
                    MoveTo(startPt.h, y);
                    LineTo(destRect.right - 4, y);

                    // Draw end line from left edge
                    short endY = endPt.v - (fontAscent * 2 / 3);
                    MoveTo(destRect.left, endY);
                    LineTo(endPt.h, endY);
                }
            }
        }

        // Draw inline images at character positions
        if (!mInlineImages.empty()) {
            TEPtr te = *mTextHandle;
            short textLen = te->teLength;

            for (auto& imgData : mInlineImages) {
                // Bounds check
                if (imgData.position < 0 || imgData.position >= textLen) continue;
                if (!imgData.image) continue;

                // Get position using TEGetPoint (returns baseline position)
                Point pt = TEGetPoint(imgData.position, mTextHandle);

                // Position image so baseline is at bottom
                Rect imgBounds;
                imgBounds.left = pt.h;
                imgBounds.top = pt.v - imgData.height;
                imgBounds.right = pt.h + imgData.width;
                imgBounds.bottom = pt.v;

                // Only draw if visible in clip region
                if (imgBounds.bottom > clip.top && imgBounds.top < clip.bottom) {
                    imgData.image->drawAt(imgBounds);
                }
            }
        }

        ClipRect(&mWindow->portRect);
    }

    if (wantsScrollbar) {
        if (mShowScrollbarBorder && mVScrollbar) {
            updateScrollbar();
        } else {
            drawCustomScrollbar(scrollbarRect());
        }
    }

    clearNeedsRedraw();
}

void TextEditorView::setText(const std::string& text) {
    mText = text;
    if (!mTextHandle || !mWindow) {
        return;
    }

    SetPort(mWindow);
    TESetSelect(0, (*mTextHandle)->teLength, mTextHandle);
    TEDelete(mTextHandle);
    if (!text.empty()) {
        TEInsert(text.c_str(), text.length(), mTextHandle);
    }
    TECalText(mTextHandle);
    notifyChangeIfNeeded();

    // Update scrollbar to reflect new content size
    updateScrollbar();
}

void TextEditorView::setTextPreservingCursor(const std::string& text) {
    if (!mTextHandle || !mWindow) {
        mText = text;
        return;
    }

    // Save cursor position and old text
    TEPtr te = *mTextHandle;
    short oldSelStart = te->selStart;
    short oldSelEnd = te->selEnd;
    std::string oldText = this->text();
    short oldLength = static_cast<short>(oldText.length());

    if (oldText == text) {
        return;
    }

    // Set the new text
    setText(text);

    short newLength = static_cast<short>(text.length());

    auto clampToNewLength = [newLength](long pos) -> short {
        if (pos < 0) return 0;
        if (pos > newLength) return newLength;
        return static_cast<short>(pos);
    };

    auto mapPos = [&](short oldPos) -> short {
        if (oldPos <= 0) return 0;
        if (oldPos >= oldLength) return newLength;

        size_t aLen = oldText.length();
        size_t bLen = text.length();
        size_t minLen = std::min(aLen, bLen);

        size_t prefix = 0;
        while (prefix < minLen && oldText[prefix] == text[prefix]) {
            prefix++;
        }

        size_t suffix = 0;
        while (suffix < (minLen - prefix) &&
               oldText[aLen - 1 - suffix] == text[bLen - 1 - suffix]) {
            suffix++;
        }

        size_t oldPosU = static_cast<size_t>(oldPos);

        // Position in the unchanged prefix: keep as-is.
        if (oldPosU <= prefix) {
            return clampToNewLength(static_cast<long>(oldPos));
        }

        // Position in the unchanged suffix: shift by overall length delta.
        if (oldPosU >= aLen - suffix) {
            long delta = static_cast<long>(bLen) - static_cast<long>(aLen);
            return clampToNewLength(static_cast<long>(oldPos) + delta);
        }

        // Position inside the edited region: keep offset from change start, clamped.
        size_t oldMidLen = (aLen - suffix) - prefix;
        size_t newMidLen = (bLen - suffix) - prefix;
        size_t offset = oldPosU - prefix;
        if (offset > oldMidLen) offset = oldMidLen;
        if (offset > newMidLen) offset = newMidLen;
        return clampToNewLength(static_cast<long>(prefix + offset));
    };

    short newSelStart = mapPos(oldSelStart);
    short newSelEnd = mapPos(oldSelEnd);

    setSelection(newSelStart, newSelEnd);
}

short TextEditorView::selectionStart() const {
    if (!mTextHandle) return 0;
    return (*mTextHandle)->selStart;
}

short TextEditorView::selectionEnd() const {
    if (!mTextHandle) return 0;
    return (*mTextHandle)->selEnd;
}

std::string TextEditorView::text() const {
    if (!mTextHandle) {
        return mText;
    }

    TEPtr te = *mTextHandle;
    Handle hText = te->hText;
    if (!hText) {
        return mText;
    }

    long len = te->teLength;
    HLock(hText);
    char* data = *hText;
    std::string result(data, data + len);
    HUnlock(hText);
    return result;
}

void TextEditorView::setSelection(short start, short end) {
    if (!mTextHandle) return;
    if (mWindow) {
        SetPort(mWindow);
    }
    TESetSelect(start, end, mTextHandle);
    redraw();
}

void TextEditorView::selectAll() {
    if (!mTextHandle) return;
    if (mWindow) {
        SetPort(mWindow);
    }
    TESetSelect(0, (*mTextHandle)->teLength, mTextHandle);
    redraw();
}

TextEditorView& TextEditorView::onTextChange(std::function<void(const std::string&)> handler) {
    mChangeHandler = std::move(handler);
    return *this;
}

TextEditorView& TextEditorView::onPaste(std::function<void(const std::string&)> handler) {
    mPasteHandler = std::move(handler);
    return *this;
}

TextEditorView& TextEditorView::onSelectionChange(std::function<void(short, short)> handler) {
    mSelectionChangeHandler = std::move(handler);
    return *this;
}

TextEditorView& TextEditorView::readOnly(bool flag) {
    mReadOnly = flag;
    return *this;
}

TextEditorView& TextEditorView::font(short fontID, short size, Style face) {
    mFontID = fontID;
    mFontSize = size;
    mFontFace = face;
    applyStyle();
    if (mTextHandle) {
        TECalText(mTextHandle);
    }
    redraw();
    return *this;
}

TextEditorView& TextEditorView::contentInset(short horizontal, short vertical) {
    mHInset = horizontal;
    mVInset = vertical;
    if (mTextHandle) {
        updateControlBounds(mBounds);
    }
    return *this;
}

TextEditorView& TextEditorView::autoFocus(bool flag) {
    mAutoFocus = flag;
    return *this;
}

TextEditorView& TextEditorView::showsFocusRing(bool flag) {
    mShowFocusRing = flag;
    return *this;
}

TextEditorView& TextEditorView::showsScrollbarBorder(bool flag) {
    if (mShowScrollbarBorder != flag) {
        mShowScrollbarBorder = flag;
        // Recreate controls to switch between native and custom scrollbars
        if (mWindow) {
            Rect bounds = mBounds;
            destroyControls();
            createControls(mWindow, bounds);
        }
    }
    return *this;
}

void TextEditorView::setStyleRuns(const std::vector<StyleRun>& runs) {
    mStyleRuns = runs;
    // Note: TESetStyle requires TEStyleNew which causes system hangs.
    // Style runs are stored but not applied. Different font sizes for
    // headings are not supported. Strikethrough is handled separately
    // via setStrikethroughRanges() and QuickDraw line drawing.
}

void TextEditorView::setStrikethroughRanges(const std::vector<std::pair<short, short>>& ranges) {
    if (mStrikethroughRanges == ranges) return;
    mStrikethroughRanges = ranges;
    redraw();
}

void TextEditorView::setInlineImages(const std::vector<InlineImageData>& images) {
    mInlineImages.clear();

    for (const auto& imgData : images) {
        InlineImageData data;
        data.position = imgData.position;
        data.url = imgData.url;
        data.width = imgData.width;
        data.height = imgData.height;

        // Create AsyncImage and set up redraw callback
        data.image = std::make_shared<AsyncImage>(imgData.url, imgData.width, imgData.height);

        // Capture this pointer for callback - check validity before using
        TextEditorView* self = this;
        data.image->onPhaseChange([self](AsyncImagePhase phase) {
            // Only redraw if this TextEditor is still valid (not destroyed)
            if (phase == AsyncImagePhase::Success && sValidEditors.count(self)) {
                self->redraw();
            }
        });

        // Start fetching immediately (don't wait for draw)
        // This ensures images below the fold are loaded
        data.image->startFetch();

        mInlineImages.push_back(std::move(data));
    }

    redraw();
}

void TextEditorView::activate() {
    if (!mTextHandle || !mWindow) {
        return;
    }

    if (sActiveEditor && sActiveEditor != this) {
        sActiveEditor->deactivate();
    }

    // Deactivate any active TextField so it doesn't steal key events
    TextFieldView::deactivateAll();

    SetPort(mWindow);
    TEActivate(mTextHandle);

    sActiveEditor = this;
    mIsActive = true;
}

void TextEditorView::deactivate() {
    if (!mTextHandle || !mIsActive || !mWindow) {
        return;
    }

    SetPort(mWindow);
    TEDeactivate(mTextHandle);

    mIsActive = false;
    if (sActiveEditor == this) {
        sActiveEditor = nullptr;
    }
}

void TextEditorView::notifyChangeIfNeeded() {
    std::string currentText = text();
    bool changed = currentText != mText;
    if (changed) {
        mText = currentText;
        // Don't call redraw() here - TEKey already draws the character directly.
        // Calling redraw() triggers InvalRect which causes flickering.
    }

    if (mChangeHandler && changed) {
        mChangeHandler(mText);
    }
}

bool TextEditorView::handleClick(Point localPt) {
    if (!mTextHandle || !mWindow) {
        return false;
    }

    if (mScrollMode != ScrollMode::None && !mShowScrollbarBorder) {
        if (handleCustomScrollbarClick(localPt)) {
            return true;
        }
    }

    // Check if click is in scrollbar area - handle all parts ourselves for reliable behavior
    if (mVScrollbar) {
        Rect scrollRect = (*mVScrollbar)->contrlRect;
        if (PtInRect(localPt, &scrollRect)) {
            SetPort(mWindow);

            // Determine which part was clicked
            short part = TestControl(mVScrollbar, localPt);
            SCROLL_LOG("handleClick: scrollbar part=%d", part);

            if (part == kInThumb) {
                // Custom thumb tracking for real-time scroll updates
                // Calculate thumb position from control value
                short scrollMax = GetControlMaximum(mVScrollbar);
                if (scrollMax <= 0) return true;

                // Track rect is the scrollbar minus arrows (each arrow ~16 pixels)
                Rect trackRect = scrollRect;
                trackRect.top += 16;
                trackRect.bottom -= 16;
                short trackHeight = trackRect.bottom - trackRect.top;

                // Calculate thumb size (proportional to visible content)
                short thumbHeight = 16;  // minimum thumb size
                if (mScrollTotalLines > 0) {
                    thumbHeight = (mScrollVisibleLines * trackHeight) / mScrollTotalLines;
                    if (thumbHeight < 16) thumbHeight = 16;
                    if (thumbHeight > trackHeight) thumbHeight = trackHeight;
                }

                short usableHeight = trackHeight - thumbHeight;
                if (usableHeight <= 0) return true;

                // Calculate current thumb position
                short currentValue = GetControlValue(mVScrollbar);
                short thumbTop = trackRect.top + (currentValue * usableHeight) / scrollMax;
                short dragOffset = localPt.v - thumbTop;

                // Drag loop with real-time updates
                while (StillDown()) {
                    Point mousePt;
                    GetMouse(&mousePt);

                    short newThumbTop = mousePt.v - dragOffset;
                    if (newThumbTop < trackRect.top) newThumbTop = trackRect.top;
                    if (newThumbTop > trackRect.top + usableHeight) newThumbTop = trackRect.top + usableHeight;

                    short newValue = ((newThumbTop - trackRect.top) * scrollMax + usableHeight/2) / usableHeight;
                    if (newValue < 0) newValue = 0;
                    if (newValue > scrollMax) newValue = scrollMax;

                    if (newValue != mScrollValue) {
                        SetControlValue(mVScrollbar, newValue);
                        scrollToLine(newValue);
                    }
                }
            } else if (part == kInUpButton) {
                // Scroll up one line at a time while held
                do {
                    Point mousePt;
                    GetMouse(&mousePt);
                    if (TestControl(mVScrollbar, mousePt) == kInUpButton) {
                        short currentValue = GetControlValue(mVScrollbar);
                        if (currentValue > 0) {
                            SetControlValue(mVScrollbar, currentValue - 1);
                            scrollToLine(currentValue - 1);
                        }
                    }
                    // Small delay for reasonable scroll speed
                    unsigned long dummy;
                    Delay(3, &dummy);
                } while (StillDown());
            } else if (part == kInDownButton) {
                // Scroll down one line at a time while held
                do {
                    Point mousePt;
                    GetMouse(&mousePt);
                    if (TestControl(mVScrollbar, mousePt) == kInDownButton) {
                        short currentValue = GetControlValue(mVScrollbar);
                        short maxValue = GetControlMaximum(mVScrollbar);
                        if (currentValue < maxValue) {
                            SetControlValue(mVScrollbar, currentValue + 1);
                            scrollToLine(currentValue + 1);
                        }
                    }
                    unsigned long dummy;
                    Delay(3, &dummy);
                } while (StillDown());
            } else if (part == kInPageUp) {
                // Page up
                short currentValue = GetControlValue(mVScrollbar);
                short newValue = currentValue - std::max<short>(1, mScrollVisibleLines);
                if (newValue < 0) newValue = 0;
                SetControlValue(mVScrollbar, newValue);
                scrollToLine(newValue);
            } else if (part == kInPageDown) {
                // Page down
                short currentValue = GetControlValue(mVScrollbar);
                short maxValue = GetControlMaximum(mVScrollbar);
                short newValue = currentValue + std::max<short>(1, mScrollVisibleLines);
                if (newValue > maxValue) newValue = maxValue;
                SetControlValue(mVScrollbar, newValue);
                scrollToLine(newValue);
            }
            return true;
        }
    }

    activate();

    SetPort(mWindow);
    TEClick(localPt, false, mTextHandle);
    notifyChangeIfNeeded();

    // Notify selection change after click
    if (mSelectionChangeHandler) {
        TEPtr te = *mTextHandle;
        mSelectionChangeHandler(te->selStart, te->selEnd);
    }

    return true;
}

static bool isPrintableChar(char key) {
    return key >= 32 || key == 0x0D || key == 0x0A || key == 0x08;
}

bool TextEditorView::handleKeyEvent(const EventRecord& event) {
    if (!sActiveEditor || !sActiveEditor->mTextHandle || !sActiveEditor->mWindow) {
        return false;
    }

    TextEditorView* editor = sActiveEditor;
    SetPort(editor->mWindow);

    char key = event.message & charCodeMask;

    if (event.modifiers & cmdKey) {
        switch (key) {
            case 'a':
            case 'A':
                editor->selectAll();
                // selectAll uses TESetSelect which doesn't redraw, so we need to
                editor->redraw();
                return true;
            case 'c':
            case 'C':
                TECopy(editor->mTextHandle);
                return true;
            case 'x':
            case 'X':
                if (editor->mReadOnly) return true;
                TECut(editor->mTextHandle);
                editor->notifyChangeIfNeeded();
                editor->updateScrollbar();  // May have changed line count
                editor->redraw();  // Cut changes visible content
                return true;
            case 'v':
            case 'V': {
                if (editor->mReadOnly) return true;
                TEFromScrap();
                TEPaste(editor->mTextHandle);
                // Update internal text cache
                std::string currentText = editor->text();
                bool changed = currentText != editor->mText;
                if (changed) {
                    editor->mText = currentText;
                }
                // Call paste handler if set, otherwise fall back to change handler
                if (editor->mPasteHandler && changed) {
                    editor->mPasteHandler(editor->mText);
                } else if (editor->mChangeHandler && changed) {
                    editor->mChangeHandler(editor->mText);
                }
                editor->updateScrollbar();  // May have changed line count
                scrollToInsertionPoint(editor, editor->mTextHandle, editor->mWindow);
                editor->redraw();  // Paste changes visible content
                return true;
            }
            case 0x1C: {  // Left arrow
                // Cmd+Left: Move to start of current line
                TEHandle te = editor->mTextHandle;
                short curPos = (*te)->selStart;
                short lineStart = 0;

                // Find which line we're on and get its start
                short nLines = (*te)->nLines;
                for (short i = 0; i < nLines; i++) {
                    short thisLineStart = (*te)->lineStarts[i];
                    short nextLineStart = (i + 1 < nLines) ? (*te)->lineStarts[i + 1] : (*te)->teLength;
                    if (curPos >= thisLineStart && curPos < nextLineStart) {
                        lineStart = thisLineStart;
                        break;
                    }
                    // Handle cursor at very end of text
                    if (curPos == (*te)->teLength && i == nLines - 1) {
                        lineStart = thisLineStart;
                    }
                }

                TESetSelect(lineStart, lineStart, te);
                editor->redraw();
                return true;
            }
            case 0x1D: {  // Right arrow
                // Cmd+Right: Move to end of current line
                TEHandle te = editor->mTextHandle;
                short curPos = (*te)->selStart;
                short lineEnd = (*te)->teLength;

                // Find which line we're on and get its end
                short nLines = (*te)->nLines;
                for (short i = 0; i < nLines; i++) {
                    short thisLineStart = (*te)->lineStarts[i];
                    short nextLineStart = (i + 1 < nLines) ? (*te)->lineStarts[i + 1] : (*te)->teLength;
                    if (curPos >= thisLineStart && curPos < nextLineStart) {
                        // End of line is start of next line (or teLength), minus 1 if there's a newline
                        lineEnd = nextLineStart;
                        // Don't include the newline character itself
                        if (lineEnd > thisLineStart && i + 1 < nLines) {
                            lineEnd--;
                        }
                        break;
                    }
                    if (curPos == (*te)->teLength && i == nLines - 1) {
                        lineEnd = (*te)->teLength;
                    }
                }

                TESetSelect(lineEnd, lineEnd, te);
                editor->redraw();
                return true;
            }
            case 0x1E:  // Up arrow
                // Cmd+Up: Move to start of document
                TESetSelect(0, 0, editor->mTextHandle);
                editor->redraw();
                return true;
            case 0x1F:  // Down arrow
                // Cmd+Down: Move to end of document
                TESetSelect(32767, 32767, editor->mTextHandle);
                editor->redraw();
                return true;
            default:
                return false; // let app handle other command keys
        }
    }

    if (editor->mReadOnly && isPrintableChar(key)) {
        return false;
    }

    // Get line count before the key press for optimization
    short lineCountBefore = (*editor->mTextHandle)->nLines;

    // TEKey draws the character directly - no need for full redraw
    TEKey(key, editor->mTextHandle);

    // Notify change handler (this updates mText cache and calls user callback)
    editor->notifyChangeIfNeeded();

    // Only update scrollbar if line count changed (newline added/removed)
    // This is the main performance optimization - avoid recalculating
    // scrollbar values on every single keystroke
    short lineCountAfter = (*editor->mTextHandle)->nLines;
    if (lineCountAfter != lineCountBefore) {
        editor->updateScrollbar();
    }

    // Ensure insertion point stays visible as user types
    scrollToInsertionPoint(editor, editor->mTextHandle, editor->mWindow);

    // No redraw() call here! TEKey already drew the character.
    // This eliminates the main source of flickering and slowness.

    return true;
}

void TextEditorView::idleTick() {
    if (sActiveEditor && sActiveEditor->mTextHandle && sActiveEditor->mWindow) {
        SetPort(sActiveEditor->mWindow);
        TEIdle(sActiveEditor->mTextHandle);
    }
}

void TextEditorView::windowActivated(WindowPtr window) {
    if (sActiveEditor && sActiveEditor->mWindow == window && sActiveEditor->mTextHandle) {
        sActiveEditor->activate();
    }
}

void TextEditorView::windowDeactivated(WindowPtr window) {
    if (sActiveEditor && sActiveEditor->mWindow == window && sActiveEditor->mTextHandle) {
        sActiveEditor->deactivate();
    }
}

void TextEditorView::deactivateAll() {
    if (sActiveEditor) {
        sActiveEditor->deactivate();
    }
}

// Static methods for menu-driven edit commands
bool TextEditorView::hasActiveEditor() {
    return sActiveEditor && sActiveEditor->mTextHandle && sActiveEditor->mWindow;
}

bool TextEditorView::activeEditorHasSelection() {
    if (!hasActiveEditor()) return false;
    TEPtr te = *sActiveEditor->mTextHandle;
    return te->selStart < te->selEnd;
}

short TextEditorView::activeEditorSelStart() {
    if (!hasActiveEditor()) return 0;
    return (*sActiveEditor->mTextHandle)->selStart;
}

short TextEditorView::activeEditorScrollPos() {
    if (!hasActiveEditor()) return 0;
    return sActiveEditor->mScrollValue;
}

void TextEditorView::doCut() {
    if (!hasActiveEditor() || sActiveEditor->mReadOnly) return;
    TextEditorView* editor = sActiveEditor;
    SetPort(editor->mWindow);
    TECut(editor->mTextHandle);
    ZeroScrap();
    TEToScrap();
    editor->notifyChangeIfNeeded();
    editor->updateScrollbar();
    editor->redraw();
}

void TextEditorView::doCopy() {
    if (!hasActiveEditor()) return;
    TextEditorView* editor = sActiveEditor;
    SetPort(editor->mWindow);
    TECopy(editor->mTextHandle);
    ZeroScrap();
    TEToScrap();
}

void TextEditorView::doPaste() {
    if (!hasActiveEditor() || sActiveEditor->mReadOnly) return;
    TextEditorView* editor = sActiveEditor;
    SetPort(editor->mWindow);
    TEFromScrap();
    TEPaste(editor->mTextHandle);
    // Update internal text cache
    std::string currentText = editor->text();
    bool changed = currentText != editor->mText;
    if (changed) {
        editor->mText = currentText;
    }
    // Call paste handler if set, otherwise fall back to change handler
    if (editor->mPasteHandler && changed) {
        editor->mPasteHandler(editor->mText);
    } else if (editor->mChangeHandler && changed) {
        editor->mChangeHandler(editor->mText);
    }
    editor->updateScrollbar();
    editor->redraw();
}

void TextEditorView::doClear() {
    if (!hasActiveEditor() || sActiveEditor->mReadOnly) return;
    TextEditorView* editor = sActiveEditor;
    SetPort(editor->mWindow);
    TEDelete(editor->mTextHandle);
    editor->notifyChangeIfNeeded();
    editor->updateScrollbar();
    editor->redraw();
}

void TextEditorView::doSelectAll() {
    if (!hasActiveEditor()) return;
    TextEditorView* editor = sActiveEditor;
    SetPort(editor->mWindow);
    TESetSelect(0, (*editor->mTextHandle)->teLength, editor->mTextHandle);
    editor->redraw();
}

TextEditorView& TextEditorView::scrollMode(ScrollMode mode) {
    mScrollMode = mode;
    // If controls already exist, recreate them with new scroll mode
    if (mTextHandle && mWindow) {
        Rect bounds = mBounds;
        destroyControls();
        createControls(mWindow, bounds);
    }
    return *this;
}

Rect TextEditorView::scrollbarRect() const {
    Rect scrollRect = mBounds;
    scrollRect.left = mBounds.right - kScrollbarWidth;
    scrollRect.top = mBounds.top;
    scrollRect.right = mBounds.right;
    scrollRect.bottom = mBounds.bottom - kGrowBoxSize;
    return scrollRect;
}

Rect TextEditorView::scrollbarTrackRect(const Rect& scrollRect) const {
    Rect trackRect = scrollRect;
    InsetRect(&trackRect, 3, 3);
    return trackRect;
}

short TextEditorView::scrollbarThumbHeight(const Rect& trackRect) const {
    short trackHeight = trackRect.bottom - trackRect.top;
    if (trackHeight <= 0) return 0;
    if (mScrollMax <= 0) return trackHeight;

    short visible = std::max<short>(1, mScrollVisibleLines);
    short total = std::max<short>(visible, static_cast<short>(mScrollTotalLines));
    long height = (static_cast<long>(visible) * trackHeight) / (visible + mScrollMax);
    if (height < 8) height = 8;
    if (height > trackHeight) height = trackHeight;
    return static_cast<short>(height);
}

Rect TextEditorView::scrollbarThumbRect(const Rect& trackRect) const {
    Rect thumb = trackRect;
    short thumbHeight = scrollbarThumbHeight(trackRect);
    short usable = (trackRect.bottom - trackRect.top) - thumbHeight;
    short thumbTop = trackRect.top;
    if (usable > 0 && mScrollMax > 0) {
        long offset = (static_cast<long>(mScrollValue) * usable + (mScrollMax / 2)) / mScrollMax;
        thumbTop = trackRect.top + static_cast<short>(offset);
    }
    thumb.top = thumbTop;
    thumb.bottom = thumbTop + thumbHeight;
    return thumb;
}

short TextEditorView::scrollValueFromThumbTop(const Rect& trackRect, short thumbHeight, short thumbTop) const {
    if (mScrollMax <= 0) {
        return 0;
    }
    short usable = (trackRect.bottom - trackRect.top) - thumbHeight;
    if (usable <= 0) {
        return 0;
    }

    short clamped = thumbTop - trackRect.top;
    if (clamped < 0) clamped = 0;
    if (clamped > usable) clamped = usable;

    long value = (static_cast<long>(clamped) * mScrollMax + (usable / 2)) / usable;
    return static_cast<short>(value);
}

void TextEditorView::drawCustomScrollbar(const Rect& scrollRect) {
    if (!mWindow) {
        return;
    }
    SetPort(mWindow);

    Rect trackRect = scrollbarTrackRect(scrollRect);
    if (trackRect.bottom <= trackRect.top) {
        return;
    }

    PenState penState;
    GetPenState(&penState);
    PenNormal();

    RGBColor oldFore, oldBack;
    GetForeColor(&oldFore);
    GetBackColor(&oldBack);

    RGBColor white = {0xFFFF, 0xFFFF, 0xFFFF};
    RGBColor trackFill = {0xDDDD, 0xDDDD, 0xDDDD};
    RGBColor trackOutline = {0x7777, 0x7777, 0x7777};
    RGBColor thumbFill = {0xAAAA, 0xAAAA, 0xAAAA};
    RGBColor thumbLight = {0xFFFF, 0xFFFF, 0xFFFF};
    RGBColor thumbDark = {0x5555, 0x5555, 0x5555};
    RGBColor arrowColor = {0x4444, 0x4444, 0x4444};

    // Clear track area to white
    RGBBackColor(&white);
    EraseRect(&scrollRect);  // Use back color for a clean wipe
    RGBForeColor(&trackFill);
    PaintRect(&trackRect);
    RGBForeColor(&trackOutline);
    FrameRect(&trackRect);

    // If no scrolling needed, leave it blank (no thumb or ticks)
    if (mScrollMax <= 0) {
        RGBForeColor(&oldFore);
        RGBBackColor(&oldBack);
        SetPenState(&penState);
        return;
    }

    // Simple arrow triangles at top/bottom
    RGBForeColor(&arrowColor);
    MoveTo(trackRect.left + 4, trackRect.top + 6);
    LineTo(trackRect.left + 8, trackRect.top + 2);
    LineTo(trackRect.left + 12, trackRect.top + 6);
    LineTo(trackRect.left + 4, trackRect.top + 6);
    MoveTo(trackRect.left + 4, trackRect.bottom - 6);
    LineTo(trackRect.left + 8, trackRect.bottom - 2);
    LineTo(trackRect.left + 12, trackRect.bottom - 6);
    LineTo(trackRect.left + 4, trackRect.bottom - 6);

    // Thumb
    Rect thumbRect = scrollbarThumbRect(trackRect);
    if (thumbRect.bottom > thumbRect.top) {
        RGBForeColor(&thumbFill);
        PaintRect(&thumbRect);
        // Simple bevel: light on top/left, dark on bottom/right
        RGBForeColor(&thumbLight);
        MoveTo(thumbRect.left, thumbRect.bottom - 1);
        LineTo(thumbRect.left, thumbRect.top);
        LineTo(thumbRect.right - 1, thumbRect.top);
        RGBForeColor(&thumbDark);
        MoveTo(thumbRect.right - 1, thumbRect.top);
        LineTo(thumbRect.right - 1, thumbRect.bottom - 1);
        LineTo(thumbRect.left, thumbRect.bottom - 1);
    }

    RGBForeColor(&oldFore);
    RGBBackColor(&oldBack);
    SetPenState(&penState);
}

bool TextEditorView::handleCustomScrollbarClick(Point localPt) {
    if (mScrollMode == ScrollMode::None) {
        return false;
    }

    Rect scrollRect = scrollbarRect();
    if (!PtInRect(localPt, &scrollRect)) {
        return false;
    }

    SetPort(mWindow);
    Rect trackRect = scrollbarTrackRect(scrollRect);
    short thumbHeight = scrollbarThumbHeight(trackRect);
    Rect thumbRect = scrollbarThumbRect(trackRect);

    auto clampScroll = [&](short line) -> short {
        if (line < 0) return 0;
        if (line > mScrollMax) return mScrollMax;
        return line;
    };

    if (thumbHeight <= 0) {
        return true;  // nothing to scroll, consume click
    }

    if (PtInRect(localPt, &thumbRect)) {
        short dragOffset = localPt.v - thumbRect.top;
        while (StillDown()) {
            Point mousePt;
            GetMouse(&mousePt);
            short desiredTop = mousePt.v - dragOffset;
            short newValue = scrollValueFromThumbTop(trackRect, thumbHeight, desiredTop);
            newValue = clampScroll(newValue);
            if (newValue != mScrollValue) {
                scrollToLine(newValue);
                updateScrollbar();
                drawCustomScrollbar(scrollRect);  // live feedback while dragging
            }
        }
    } else if (localPt.v < thumbRect.top) {
        scrollToLine(clampScroll(mScrollValue - std::max<short>(1, mScrollVisibleLines)));
        updateScrollbar();
        redraw();
    } else if (localPt.v > thumbRect.bottom) {
        scrollToLine(clampScroll(mScrollValue + std::max<short>(1, mScrollVisibleLines)));
        updateScrollbar();
        redraw();
    }
    return true;
}

void TextEditorView::createScrollbar() {
    if (mScrollMode == ScrollMode::None || !mWindow) {
        return;
    }

    // Calculate scrollbar rect (right edge of bounds)
    // Leave room at bottom for window grow box
    Rect scrollRect;
    scrollRect.left = mBounds.right - kScrollbarWidth;
    scrollRect.top = mBounds.top;
    scrollRect.right = mBounds.right;
    scrollRect.bottom = mBounds.bottom - kGrowBoxSize;

    // Create the vertical scrollbar control
    Str255 title = "\p";  // Empty title for scrollbar
    mVScrollbar = NewControl(
        mWindow,
        &scrollRect,
        title,
        true,           // visible
        0,              // initial value
        0,              // min
        0,              // max (will be set by updateScrollbar)
        16,             // scrollBarProc = 16 for standard scrollbar
        0               // refCon
    );

    if (mVScrollbar) {
        // Initialize scrollbar values
        mLastLineCount = 0;
        mLastScrollValue = 0;
        updateScrollbar();
    }
}

void TextEditorView::destroyScrollbar() {
    if (mVScrollbar) {
        DisposeControl(mVScrollbar);
        mVScrollbar = nullptr;
    }
    if (sScrollingEditor == this) {
        sScrollingEditor = nullptr;
    }
}

void TextEditorView::updateScrollbar() {
    if (!mTextHandle || mScrollMode == ScrollMode::None) {
        mScrollMax = 0;
        mScrollVisibleLines = 0;
        mScrollTotalLines = 0;
        mScrollValue = 0;
        return;
    }

    TEPtr te = *mTextHandle;
    short lineCount = te->nLines;

    // Check if text ends with carriage return - if so, there's one more "line"
    if (te->teLength > 0) {
        Handle hText = te->hText;
        if (hText && (*hText)[te->teLength - 1] == '\r') {
            lineCount++;
        }
    }

    // Calculate visible lines
    short viewHeight = te->viewRect.bottom - te->viewRect.top;
    short lineHeight = te->lineHeight;
    short visibleLines = (lineHeight > 0) ? (viewHeight / lineHeight) : 1;

    // Calculate max scroll value (total lines - visible lines)
    short maxScroll = lineCount - visibleLines;
    if (maxScroll < 0) maxScroll = 0;

    // Calculate current scroll position (in lines)
    short currentLine = 0;
    if (lineHeight > 0) {
        currentLine = (te->viewRect.top - te->destRect.top) / lineHeight;
    }
    if (currentLine < 0) currentLine = 0;
    if (currentLine > maxScroll) currentLine = maxScroll;

    // Cache for custom scrollbar rendering
    mScrollMax = maxScroll;
    mScrollVisibleLines = visibleLines;
    mScrollTotalLines = lineCount;
    mScrollValue = currentLine;
    mLastLineCount = lineCount;
    mLastScrollValue = currentLine;

    if (mVScrollbar) {
        // Only update Control Manager if values actually changed
        // This avoids unnecessary redrawing and improves performance
        short oldMax = GetControlMaximum(mVScrollbar);
        short oldValue = GetControlValue(mVScrollbar);

        if (maxScroll != oldMax) {
            SetControlMaximum(mVScrollbar, maxScroll);
        }
        if (currentLine != oldValue) {
            SetControlValue(mVScrollbar, currentLine);
        }
    }
}

void TextEditorView::scrollToLine(short line) {
    if (!mTextHandle || !mWindow) {
        return;
    }

    TEPtr te = *mTextHandle;
    short lineHeight = te->lineHeight;
    if (lineHeight <= 0) return;

    // Calculate current scroll position
    short currentLine = (te->viewRect.top - te->destRect.top) / lineHeight;

    // Calculate how many lines to scroll
    short delta = line - currentLine;
    if (delta == 0) return;

    // Scroll the text
    SetPort(mWindow);
    TEScroll(0, -delta * lineHeight, mTextHandle);

    // Update scrollbar to reflect new position
    mScrollValue = line;
    if (mVScrollbar) {
        SetControlValue(mVScrollbar, line);
    }
    mLastScrollValue = line;
}

// Free function to avoid adding to TextEditor class (causes release build hang)
void scrollToInsertionPoint(TextEditorView* editor, TEHandle textHandle, WindowPtr window) {
    if (!textHandle || !window) {
        return;
    }

    TEPtr te = *textHandle;
    short lineHeight = te->lineHeight;
    if (lineHeight <= 0) return;

    short insertionPos = te->selEnd;
    short insertionLine = 0;

    for (short i = 0; i < te->nLines; i++) {
        short lineStart = te->lineStarts[i];
        short lineEnd = (i + 1 < te->nLines) ? te->lineStarts[i + 1] : te->teLength;
        if (insertionPos >= lineStart && insertionPos <= lineEnd) {
            insertionLine = i;
            break;
        }
        insertionLine = i;
    }

    short currentScrollLine = (te->viewRect.top - te->destRect.top) / lineHeight;
    short viewHeight = te->viewRect.bottom - te->viewRect.top;
    short visibleLines = viewHeight / lineHeight;

    short firstVisibleLine = currentScrollLine;
    short lastVisibleLine = currentScrollLine + visibleLines - 1;

    if (insertionLine < firstVisibleLine) {
        editor->scrollToLine(insertionLine);
        editor->updateScrollbar();
    } else if (insertionLine > lastVisibleLine) {
        short newScrollLine = insertionLine - visibleLines + 1;
        if (newScrollLine < 0) newScrollLine = 0;
        editor->scrollToLine(newScrollLine);
        editor->updateScrollbar();
    }
}

void TextEditorView::scrollActionProc(ControlHandle control, short part) {
    SCROLL_LOG("scrollActionProc called: part=%d", part);

    if (!sScrollingEditor || !sScrollingEditor->mTextHandle) {
        SCROLL_LOG("scrollActionProc: no editor or text handle");
        return;
    }

    TextEditorView* editor = sScrollingEditor;
    TEPtr te = *editor->mTextHandle;
    short lineHeight = te->lineHeight;
    SCROLL_LOG("scrollActionProc: lineHeight=%d", lineHeight);
    if (lineHeight <= 0) return;

    short currentValue = GetControlValue(control);
    short maxValue = GetControlMaximum(control);
    short delta = 0;

    SCROLL_LOG("scrollActionProc: currentValue=%d, maxValue=%d", currentValue, maxValue);

    switch (part) {
        case kInUpButton:     // inUpButton = 20
            delta = -1;
            SCROLL_LOG("scrollActionProc: up button");
            break;
        case kInDownButton:   // inDownButton = 21
            delta = 1;
            SCROLL_LOG("scrollActionProc: down button");
            break;
        case kInPageUp:       // inPageUp = 22
            delta = -kScrollPageLines;
            SCROLL_LOG("scrollActionProc: page up");
            break;
        case kInPageDown:     // inPageDown = 23
            delta = kScrollPageLines;
            SCROLL_LOG("scrollActionProc: page down");
            break;
        case kInThumb:        // Thumb being dragged - real-time update
            SCROLL_LOG("scrollActionProc: thumb drag, value=%d", currentValue);
            // Control Manager updates the value continuously during drag
            // Just scroll to the current value for real-time feedback
            editor->scrollToLine(currentValue);
            return;
        default:
            SCROLL_LOG("scrollActionProc: unknown part %d, returning", part);
            return;
    }

    short newValue = currentValue + delta;
    if (newValue < 0) newValue = 0;
    if (newValue > maxValue) newValue = maxValue;

    SCROLL_LOG("scrollActionProc: delta=%d, newValue=%d", delta, newValue);

    if (newValue != currentValue) {
        SCROLL_LOG("scrollActionProc: calling scrollToLine(%d)", newValue);
        editor->scrollToLine(newValue);
    }
}

} // namespace ClassicUI

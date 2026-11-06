/*
 * TextField.cpp - Single-line text input implementation
 */

#include "TextField.h"
#include "TextEditor.h"
#include <cstring>

namespace ClassicUI {

// Static members
TextFieldView* TextFieldView::sActiveField = nullptr;
std::set<TextFieldView*> TextFieldView::sValidFields;

TextFieldView::TextFieldView(const std::string& text)
    : mText(text)
{
    sValidFields.insert(this);

    // Set default height for single-line field
    YGNodeStyleSetHeight(mYogaNode, 22);
}

TextFieldView::~TextFieldView() {
    sValidFields.erase(this);
    if (sActiveField == this) {
        sActiveField = nullptr;
    }
    destroyControls();
}

void TextFieldView::createControls(WindowPtr window, const Rect& bounds) {
    if (mTextHandle) return;  // Already created

    mWindow = window;
    mBounds = bounds;

    // Inset the text rect for the border
    Rect textRect = bounds;
    if (mShowBorder) {
        InsetRect(&textRect, 3, 3);
    } else {
        InsetRect(&textRect, 2, 2);
    }

    // Save and set port
    GrafPtr savedPort;
    GetPort(&savedPort);
    SetPort(window);

    // Set font before creating TextEdit
    TextFont(mFontID);
    TextSize(mFontSize);

    // Create single-line TextEdit record
    mTextHandle = TENew(&textRect, &textRect);

    if (mTextHandle) {
        // Set initial text
        if (!mText.empty()) {
            TESetText(mText.c_str(), mText.length(), mTextHandle);
        }

        // Configure for single line - disable word wrap
        (*mTextHandle)->crOnly = -1;  // Only break on CR, not on width
    }

    SetPort(savedPort);
}

void TextFieldView::destroyControls() {
    if (mTextHandle) {
        if (mIsActive) {
            deactivate();
        }
        TEDispose(mTextHandle);
        mTextHandle = nullptr;
    }
    mWindow = nullptr;
}

void TextFieldView::updateControlBounds(const Rect& bounds) {
    mBounds = bounds;

    if (mTextHandle && mWindow) {
        Rect textRect = bounds;
        if (mShowBorder) {
            InsetRect(&textRect, 3, 3);
        } else {
            InsetRect(&textRect, 2, 2);
        }

        GrafPtr savedPort;
        GetPort(&savedPort);
        SetPort(mWindow);

        (*mTextHandle)->viewRect = textRect;
        (*mTextHandle)->destRect = textRect;

        SetPort(savedPort);
    }
}

void TextFieldView::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();
    mBounds = bounds;

    if (!mWindow) {
        // Controls not yet created, will be drawn after createControls
        clearNeedsRedraw();
        return;
    }

    GrafPtr savedPort;
    GetPort(&savedPort);
    SetPort(mWindow);

    // Draw border if enabled
    if (mShowBorder) {
        // White fill
        EraseRect(&bounds);

        // PowerPlant LGAEditTextImp border (inlined to avoid
        // cross-segment function call limit - see GOTCHAS.md)

        // 1. Gray5 top-left shadow at frame edge (skip if focused -
        //    the focus ring drawn last will cover it anyway)
        if (!mIsActive) {
            RGBColor gray5 = {43690, 43690, 43690};  // kGray5 ~67%
            RGBForeColor(&gray5);
            // Left edge (stop 1px short of bottom)
            MoveTo(bounds.left, bounds.bottom - 2);
            LineTo(bounds.left, bounds.top);
            // Top edge (stop 1px short of right)
            LineTo(bounds.right - 2, bounds.top);

            // White bottom-right highlight at frame edge
            RGBColor white = {65535, 65535, 65535};
            RGBForeColor(&white);
            // Bottom edge (start 1px from left)
            MoveTo(bounds.left + 1, bounds.bottom - 1);
            LineTo(bounds.right - 1, bounds.bottom - 1);
            // Right edge (start 1px from top)
            LineTo(bounds.right - 1, bounds.top + 1);
        }

        // 2. Black 1px FrameRect at 1px inset
        Rect borderRect = bounds;
        InsetRect(&borderRect, 1, 1);
        ForeColor(blackColor);
        FrameRect(&borderRect);

        // 3. Focus ring when active: 2px Gray8 rounded rect at frame
        //    edge, drawn last so it covers both shadow and border
        if (mIsActive) {
            RGBColor gray8 = {30583, 30583, 30583};  // kGray8 ~47%
            RGBForeColor(&gray8);
            PenSize(2, 2);
            FrameRoundRect(&bounds, 4, 4);
            PenSize(1, 1);
            ForeColor(blackColor);
        }
    } else {
        EraseRect(&bounds);
    }

    // Update TextEdit bounds
    Rect textRect = bounds;
    if (mShowBorder) {
        InsetRect(&textRect, 3, 3);
    } else {
        InsetRect(&textRect, 2, 2);
    }

    if (mTextHandle) {
        (*mTextHandle)->viewRect = textRect;
        (*mTextHandle)->destRect = textRect;

        // Draw placeholder if empty and not active
        if (mText.empty() && !mIsActive && !mPlaceholder.empty()) {
            // Draw placeholder text (italic to differentiate)
            TextFont(mFontID);
            TextSize(mFontSize);
            TextFace(italic);
            MoveTo(textRect.left + 1, textRect.top + mFontSize);
            DrawText(mPlaceholder.c_str(), 0, mPlaceholder.length());
            TextFace(0);
        } else {
            // Draw text content
            TEUpdate(&textRect, mTextHandle);
        }
    } else {
        // Fallback: draw text directly when TextEdit is unavailable
        // (e.g. in native test/preview environment)
        TextFont(mFontID);
        TextSize(mFontSize);
        if (mText.empty() && !mIsActive && !mPlaceholder.empty()) {
            TextFace(italic);
            MoveTo(textRect.left + 1, textRect.top + mFontSize);
            DrawText(mPlaceholder.c_str(), 0, mPlaceholder.length());
            TextFace(0);
        } else if (!mText.empty()) {
            ForeColor(blackColor);
            MoveTo(textRect.left + 1, textRect.top + mFontSize);
            DrawText(mText.c_str(), 0, mText.length());
        }
    }

    SetPort(savedPort);
    clearNeedsRedraw();
}

bool TextFieldView::handleClick(Point localPt) {
    if (!mTextHandle || !mWindow) return false;

    Rect bounds = absoluteFrame();
    Point globalPt = localPt;

    // Check if click is in our bounds
    if (!PtInRect(globalPt, &bounds)) {
        return false;
    }

    // Activate if not already active
    if (!mIsActive) {
        activate();
    }

    GrafPtr savedPort;
    GetPort(&savedPort);
    SetPort(mWindow);

    // Let TextEdit handle the click
    // Check shift key via KeyMap for extend-selection
    KeyMap keys;
    GetKeys(keys);
    bool shiftDown = (keys[1] & 0x01) != 0;  // Shift key is bit 0 of long 1
    TEClick(globalPt, shiftDown, mTextHandle);

    SetPort(savedPort);

    return true;
}

void TextFieldView::activate() {
    if (mIsActive) return;

    // Deactivate any other active field
    if (sActiveField && sActiveField != this) {
        sActiveField->deactivate();
    }

    // Deactivate any active TextEditor so it doesn't steal key events
    TextEditorView::deactivateAll();

    mIsActive = true;
    sActiveField = this;

    if (mTextHandle && mWindow) {
        GrafPtr savedPort;
        GetPort(&savedPort);
        SetPort(mWindow);
        TEActivate(mTextHandle);
        SetPort(savedPort);
    }

    setNeedsRedraw();
}

void TextFieldView::deactivate() {
    if (!mIsActive) return;

    mIsActive = false;
    if (sActiveField == this) {
        sActiveField = nullptr;
    }

    if (mTextHandle && mWindow) {
        GrafPtr savedPort;
        GetPort(&savedPort);
        SetPort(mWindow);
        TEDeactivate(mTextHandle);
        SetPort(savedPort);
    }

    setNeedsRedraw();
}

void TextFieldView::focus() {
    activate();
}

void TextFieldView::blur() {
    deactivate();
}

void TextFieldView::setText(const std::string& text) {
    mText = text;

    if (mTextHandle && mWindow) {
        GrafPtr savedPort;
        GetPort(&savedPort);
        SetPort(mWindow);

        TESetSelect(0, 32767, mTextHandle);  // Select all
        TEDelete(mTextHandle);
        if (!text.empty()) {
            TEInsert(text.c_str(), text.length(), mTextHandle);
        }

        SetPort(savedPort);
    }

    setNeedsRedraw();
}

std::string TextFieldView::text() const {
    if (mTextHandle) {
        Handle textH = (*mTextHandle)->hText;
        long len = (*mTextHandle)->teLength;
        if (textH && len > 0) {
            HLock(textH);
            std::string result(*textH, len);
            HUnlock(textH);
            return result;
        }
    }
    return mText;
}

TextFieldView& TextFieldView::onChange(ChangeHandler handler) {
    mChangeHandler = std::move(handler);
    return *this;
}

TextFieldView& TextFieldView::onSubmit(SubmitHandler handler) {
    mSubmitHandler = std::move(handler);
    return *this;
}

TextFieldView& TextFieldView::placeholder(const std::string& text) {
    mPlaceholder = text;
    return *this;
}

TextFieldView& TextFieldView::font(short fontID, short size) {
    mFontID = fontID;
    mFontSize = size;
    return *this;
}

void TextFieldView::notifyChangeIfNeeded() {
    if (!mTextHandle) return;

    std::string newText = text();
    if (newText != mText) {
        mText = newText;
        if (mChangeHandler) {
            mChangeHandler(mText);
        }
    }
}

// Static: Handle key events for active field
bool TextFieldView::handleKeyEvent(const EventRecord& event) {
    if (!sActiveField || !sValidFields.count(sActiveField)) {
        sActiveField = nullptr;
        return false;
    }

    TextFieldView* field = sActiveField;
    if (!field->mTextHandle || !field->mWindow) return false;

    char key = event.message & charCodeMask;
    bool cmdDown = (event.modifiers & cmdKey) != 0;

    // Handle return/enter - call submit handler if set
    if (key == '\r' || key == '\n' || key == 3) {
        if (field->mSubmitHandler) {
            field->mSubmitHandler(field->text());
        }
        return true;  // Consume
    }

    GrafPtr savedPort;
    GetPort(&savedPort);
    SetPort(field->mWindow);

    // Handle command key shortcuts
    if (cmdDown) {
        bool handled = true;
        switch (key) {
            case 'a':
            case 'A':
                // Cmd+A: Select all
                TESetSelect(0, 32767, field->mTextHandle);
                break;

            case 0x1C:  // Left arrow
                // Cmd+Left: Move to start
                TESetSelect(0, 0, field->mTextHandle);
                break;

            case 0x1D:  // Right arrow
                // Cmd+Right: Move to end
                TESetSelect(32767, 32767, field->mTextHandle);
                break;

            default:
                handled = false;
                break;
        }

        if (handled) {
            SetPort(savedPort);
            field->setNeedsRedraw();
            return true;
        }
    }

    TEKey(key, field->mTextHandle);

    SetPort(savedPort);

    // Notify of change (this may trigger BoundViews to redraw themselves,
    // but we don't call setNeedsRedraw here because TEKey already drew
    // the character inline - that's the TextEdit fast path)
    field->notifyChangeIfNeeded();

    return true;
}

// Static: Blink cursor
void TextFieldView::idleTick() {
    if (!sActiveField || !sValidFields.count(sActiveField)) {
        sActiveField = nullptr;
        return;
    }

    if (sActiveField->mTextHandle) {
        TEIdle(sActiveField->mTextHandle);
    }
}

// Static: Window activation
void TextFieldView::windowActivated(WindowPtr window) {
    // Re-activate field if it was in this window
    if (sActiveField && sValidFields.count(sActiveField) &&
        sActiveField->mWindow == window && sActiveField->mTextHandle) {
        GrafPtr savedPort;
        GetPort(&savedPort);
        SetPort(window);
        TEActivate(sActiveField->mTextHandle);
        SetPort(savedPort);
    }
}

void TextFieldView::windowDeactivated(WindowPtr window) {
    if (sActiveField && sValidFields.count(sActiveField) &&
        sActiveField->mWindow == window && sActiveField->mTextHandle) {
        GrafPtr savedPort;
        GetPort(&savedPort);
        SetPort(window);
        TEDeactivate(sActiveField->mTextHandle);
        SetPort(savedPort);
    }
}

void TextFieldView::deactivateAll() {
    if (sActiveField && sValidFields.count(sActiveField)) {
        sActiveField->deactivate();
    }
}

} // namespace ClassicUI

/*
 * TextEditor - Editable text view backed by TextEdit
 *
 * Provides a multi-line editable text area with scrollbar support,
 * styled text rendering, and inline image display.
 */

#pragma once

#include "View.h"

#include <Quickdraw.h>
#include <Windows.h>
#include <Controls.h>
#include <TextEdit.h>

#include <functional>
#include <vector>
#include <string>
#include <memory>
#include <set>

namespace ClassicUI {

// Forward declarations
class AsyncImage;

// Style run for a range of text (used with styled TextEdit)
struct StyleRun {
    short start;      // Character offset
    short length;     // Number of characters
    short fontSize;   // Font size for this run
    Style face;       // Style flags (bold, italic, etc.)
};

// Inline image data for rendering emoji/images at character positions
struct InlineImageData {
    short position;      // Character offset in text
    std::string url;     // URL to load image from
    short width;
    short height;
    std::shared_ptr<AsyncImage> image;  // Loaded image (may be null while loading)
};

// Scrollbar configuration options
enum class ScrollMode {
    None,           // No scrollbars
    VerticalOnly,   // Only vertical scrollbar (most common for text)
    Both            // Both vertical and horizontal scrollbars
};

class TextEditorView : public View {
    // Friend function to allow scroll-to-insertion-point without adding a method
    // (adding methods to this class causes release build hangs due to size limits)
    friend void scrollToInsertionPoint(TextEditorView*, TEHandle, WindowPtr);
public:
    TextEditorView(const std::string& text = "");
    ~TextEditorView() override;

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

    void createControls(WindowPtr window, const Rect& bounds) override;
    void destroyControls() override;
    void updateControlBounds(const Rect& bounds) override;

    const char* viewTypeName() const override { return "TextEditor"; }

    void setText(const std::string& text);
    void setTextPreservingCursor(const std::string& text);
    std::string text() const;

    short selectionStart() const;
    short selectionEnd() const;
    void setSelection(short start, short end);
    void selectAll();

    TextEditorView& onTextChange(std::function<void(const std::string&)> handler);
    TextEditorView& onPaste(std::function<void(const std::string&)> handler);
    TextEditorView& onSelectionChange(std::function<void(short selStart, short selEnd)> handler);
    TextEditorView& readOnly(bool flag = true);
    TextEditorView& font(short fontID, short size, Style face = 0);
    TextEditorView& contentInset(short horizontal, short vertical);
    TextEditorView& autoFocus(bool flag = true);
    TextEditorView& showsFocusRing(bool flag = true);
    TextEditorView& showsBorder(bool flag = true) { mShowBorder = flag; return *this; }
    TextEditorView& showsScrollbarBorder(bool flag = true);
    TextEditorView& scrollMode(ScrollMode mode);  // Configure scrollbar behavior

    // Styled text support
    void setStyleRuns(const std::vector<StyleRun>& runs);
    void setStrikethroughRanges(const std::vector<std::pair<short, short>>& ranges);
    void setInlineImages(const std::vector<InlineImageData>& images);
    void clearInlineImages() { mInlineImages.clear(); redraw(); }

    bool isActive() const { return mIsActive; }

    static bool handleKeyEvent(const EventRecord& event);
    static void idleTick();
    static void windowActivated(WindowPtr window);
    static void windowDeactivated(WindowPtr window);
    static void deactivateAll();

    // Menu-driven edit commands (operate on active editor)
    static bool hasActiveEditor();
    static bool activeEditorHasSelection();
    static short activeEditorSelStart();
    static short activeEditorScrollPos();
    static void doCut();
    static void doCopy();
    static void doPaste();
    static void doClear();
    static void doSelectAll();

    // Scrollbar access for friend function
    void scrollToLine(short line);
    void updateScrollbar();

private:
    void activate();
    void deactivate();
    void applyStyle();
    void redraw();
    void notifyChangeIfNeeded();

    // Borderless scrollbar helpers
    Rect scrollbarRect() const;
    Rect scrollbarTrackRect(const Rect& scrollRect) const;
    short scrollbarThumbHeight(const Rect& trackRect) const;
    Rect scrollbarThumbRect(const Rect& trackRect) const;
    short scrollValueFromThumbTop(const Rect& trackRect, short thumbHeight, short thumbTop) const;
    void drawCustomScrollbar(const Rect& scrollRect);
    bool handleCustomScrollbarClick(Point localPt);

    // Scrollbar management
    void createScrollbar();
    void destroyScrollbar();
    static void scrollActionProc(ControlHandle control, short part);

    TEHandle mTextHandle = nullptr;
    WindowPtr mWindow = nullptr;
    Rect mBounds = {0, 0, 0, 0};
    std::string mText;
    std::function<void(const std::string&)> mChangeHandler;
    std::function<void(const std::string&)> mPasteHandler;
    std::function<void(short, short)> mSelectionChangeHandler;
    short mHInset = 4;
    short mVInset = 4;
    short mFontID = 0;   // system font
    short mFontSize = 12;
    Style mFontFace = 0;
    bool mIsActive = false;
    bool mReadOnly = false;
    bool mAutoFocus = false;
    bool mShowFocusRing = true;
    bool mShowBorder = false;  // Default to borderless for cleaner UI
    bool mShowScrollbarBorder = true;   // Use native scrollbar by default

    // Styled text support
    std::vector<StyleRun> mStyleRuns;
    std::vector<std::pair<short, short>> mStrikethroughRanges;  // start, length pairs
    std::vector<InlineImageData> mInlineImages;  // Images to draw at character positions

    // Scrollbar state
    ScrollMode mScrollMode = ScrollMode::VerticalOnly;
    ControlHandle mVScrollbar = nullptr;
    short mLastLineCount = 0;      // Cached for optimization
    short mLastScrollValue = 0;    // Cached to avoid redundant updates
    short mScrollMax = 0;
    short mScrollVisibleLines = 0;
    short mScrollTotalLines = 0;
    short mScrollValue = 0;

    static TextEditorView* sActiveEditor;
    static ControlActionUPP sScrollActionUPP;  // Cached UPP for scroll action
    static std::set<TextEditorView*> sValidEditors;  // Track live instances for callback safety
};

// Friend function declaration
void scrollToInsertionPoint(TextEditorView* editor, TEHandle textHandle, WindowPtr window);

// Factory function
inline std::shared_ptr<TextEditorView> TextEditor(const std::string& text = "") {
    return std::make_shared<TextEditorView>(text);
}

} // namespace ClassicUI

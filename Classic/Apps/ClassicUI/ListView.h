/*
 * ListView - Mac Toolbox List Manager wrapper for selectable lists
 *
 * Provides a scrollable list of items with selection callbacks and
 * optional row images. Supports inline editing when onItemEdit callback
 * is provided (Finder-style rename on Return key or click-on-selected).
 */

#pragma once

#include "View.h"

#include <Lists.h>
#include <Controls.h>
#include <TextEdit.h>

#include <functional>
#include <vector>
#include <string>
#include <memory>

namespace ClassicUI {

// Forward declaration
class AsyncImage;

class ListViewImpl : public View {
public:
    using SelectionCallback = std::function<void(int index, const std::string& item)>;
    using EditCallback = std::function<void(int index, const std::string& newValue)>;

    ListViewImpl();
    ~ListViewImpl() override;

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

    void createControls(WindowPtr window, const Rect& bounds) override;
    void destroyControls() override;
    void updateControlBounds(const Rect& bounds) override;

    const char* viewTypeName() const override { return "ListView"; }

    // Set items in the list
    void setItems(const std::vector<std::string>& items);
    void setItems(const std::vector<std::string>& items, const std::vector<std::string>& imageURLs);
    const std::vector<std::string>& items() const { return mItems; }

    // Set image URLs separately (must match items count)
    void setImageURLs(const std::vector<std::string>& imageURLs);

    // Selection
    int selectedIndex() const;
    void setSelectedIndex(int index);
    std::string selectedItem() const;

    // Callbacks
    ListViewImpl& onSelection(SelectionCallback callback);

    // Inline editing - providing this callback enables Finder-style editing
    // (Return key or click-on-selected-item to edit)
    ListViewImpl& onItemEdit(EditCallback callback);
    bool isEditable() const { return mEditCallback != nullptr; }

    // Configuration
    ListViewImpl& singleSelection(bool flag = true);
    ListViewImpl& showScrollbar(bool flag = true);
    ListViewImpl& showsBorder(bool flag = true) { mShowBorder = flag; return *this; }

    // Inline editing control
    bool isEditing() const { return mEditTE != nullptr; }
    void beginEditing(int index);
    void endEditing(bool save);
    void cancelEditing() { endEditing(false); }

    // Key event handling (called by ClassicWindow)
    static bool handleKeyEvent(const EventRecord& event);
    static void idleTick();  // For TE caret blinking

private:
    void rebuildList();
    void updateListSize();
    void rebuildImages();
    void drawImages(const Rect& bounds);
    void updateScrollbar();
    bool handleScrollbarClick(Point localPt);
    void scrollToRow(short row);
    short visibleRows() const;
    short totalRows() const;
    short currentScrollRow() const;

    std::vector<std::string> mItems;
    std::vector<std::string> mImageURLs;
    std::vector<std::shared_ptr<AsyncImage>> mImages;
    ListHandle mListHandle = nullptr;
    WindowPtr mWindow = nullptr;
    Rect mBounds = {0, 0, 0, 0};
    SelectionCallback mSelectionCallback;
    bool mSingleSelection = true;
    bool mShowScrollbar = true;
    bool mShowBorder = false;  // Default to borderless for cleaner UI
    int mLastSelectedIndex = -1;

    // Custom scrollbar control (separate from List Manager's built-in)
    ControlHandle mVScrollbar = nullptr;
    short mScrollValue = 0;

    // Inline editing state
    EditCallback mEditCallback;
    TEHandle mEditTE = nullptr;
    int mEditingIndex = -1;
    Rect mEditRect = {0, 0, 0, 0};

    // For detecting click-on-selected (delayed edit trigger)
    int mPendingEditIndex = -1;
    unsigned long mPendingEditTime = 0;
    static constexpr unsigned long kEditClickDelay = 30;  // ~0.5 seconds at 60 ticks/sec

    // Static tracking for active editing ListView and focused list
    static ListViewImpl* sActiveEditor;
    static ListViewImpl* sFocusedList;  // List that receives Return to start editing

    // Helpers
    Rect getCellRect(int index) const;
    void drawEditBox();

    static constexpr short kCellHeight = 16;  // Height of each list cell
    static constexpr short kScrollbarWidth = 16;
    static constexpr short kImageSize = 16;   // Size of row images
};

// Factory function
inline std::shared_ptr<ListViewImpl> ListView() {
    return std::make_shared<ListViewImpl>();
}

} // namespace ClassicUI

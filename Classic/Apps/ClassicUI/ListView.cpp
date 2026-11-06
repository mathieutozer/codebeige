/*
 * ListView - Implementation
 */

#include "ListView.h"
#include "AsyncImage.h"
#include "SerialDebug.h"

#include <Lists.h>
#include <Controls.h>

#include <algorithm>

namespace ClassicUI {

// Static member initialization
ListViewImpl* ListViewImpl::sActiveEditor = nullptr;
ListViewImpl* ListViewImpl::sFocusedList = nullptr;

// Control part constants for scrollbar
static const short kInUpButton = 20;
static const short kInDownButton = 21;
static const short kInPageUp = 22;
static const short kInPageDown = 23;
static const short kInThumb = 129;

// Size of window grow box to avoid
static const short kGrowBoxSize = 15;

// Key codes
static const char kReturnKey = 0x0D;
static const char kEnterKey = 0x03;
static const char kEscapeKey = 0x1B;
static const char kTabKey = 0x09;

ListViewImpl::ListViewImpl() {
    // Default size - will be adjusted based on content
    YGNodeStyleSetWidth(mYogaNode, 120);
    YGNodeStyleSetHeight(mYogaNode, 100);
}

ListViewImpl::~ListViewImpl() {
    destroyControls();
}

void ListViewImpl::createControls(WindowPtr window, const Rect& bounds) {
    destroyControls();

    mWindow = window;
    mBounds = bounds;

    // Calculate view rect for the list (excluding our custom scrollbar and grow box)
    Rect viewRect = bounds;
    if (mShowBorder) {
        InsetRect(&viewRect, 1, 1);  // Border inset
    }
    if (mShowScrollbar) {
        viewRect.right -= kScrollbarWidth;  // Leave room for our scrollbar
        viewRect.bottom -= kGrowBoxSize;    // Leave room for window grow box
    }

    // Data bounds - one column, rows based on items
    Rect dataBounds = {0, 0, 0, 1};  // top, left, bottom, right
    dataBounds.bottom = static_cast<short>(mItems.size());

    // Cell size - full width of list area (no built-in scrollbar)
    Point cellSize;
    cellSize.h = viewRect.right - viewRect.left;
    cellSize.v = kCellHeight;

    SetPort(window);

    // Create the list WITHOUT built-in scrollbar (we'll add our own)
    mListHandle = LNew(
        &viewRect,
        &dataBounds,
        cellSize,
        0,                  // theProc - 0 = standard text LDEF
        window,
        true,               // drawIt
        false,              // hasGrow
        false,              // scrollHoriz
        false               // scrollVert - NO built-in scrollbar, we handle it ourselves
    );

    // Create our own scrollbar control (leave room for grow box at bottom)
    if (mShowScrollbar) {
        Rect scrollRect;
        scrollRect.left = bounds.right - kScrollbarWidth;
        if (mShowBorder) {
            scrollRect.left = bounds.right - kScrollbarWidth - 1;
        }
        scrollRect.top = bounds.top;
        scrollRect.right = bounds.right;
        scrollRect.bottom = bounds.bottom - kGrowBoxSize;
        if (mShowBorder) {
            scrollRect.top += 1;
        }

        Str255 title = "\p";
        mVScrollbar = NewControl(
            window,
            &scrollRect,
            title,
            true,           // visible
            0,              // initial value
            0,              // min
            0,              // max (will be set by updateScrollbar)
            16,             // scrollBarProc
            0               // refCon
        );
    }

    if (!mListHandle) {
        DEBUG_LOG("ListViewImpl::createControls LNew failed");
        return;
    }

    // Set selection mode
    if (mSingleSelection) {
        (*mListHandle)->selFlags = lOnlyOne;
    }

    // Populate cells with items
    for (size_t i = 0; i < mItems.size(); i++) {
        Cell cell;
        cell.h = 0;
        cell.v = static_cast<short>(i);

        const std::string& item = mItems[i];
        LSetCell(item.c_str(), static_cast<short>(item.length()), cell, mListHandle);
    }

    // Activate the list
    LActivate(true, mListHandle);

    DEBUG_LOG("ListViewImpl::createControls finished with %d items", (int)mItems.size());
}

void ListViewImpl::destroyControls() {
    // End any active editing
    if (mEditTE) {
        if (sActiveEditor == this) {
            sActiveEditor = nullptr;
        }
        TEDispose(mEditTE);
        mEditTE = nullptr;
        mEditingIndex = -1;
    }

    if (mVScrollbar) {
        DisposeControl(mVScrollbar);
        mVScrollbar = nullptr;
    }
    if (mListHandle) {
        LDispose(mListHandle);
        mListHandle = nullptr;
    }
    mWindow = nullptr;
}

void ListViewImpl::updateControlBounds(const Rect& bounds) {
    mBounds = bounds;

    if (!mListHandle || !mWindow) {
        return;
    }

    SetPort(mWindow);

    // Calculate new view rect (excluding our custom scrollbar)
    Rect viewRect = bounds;
    if (mShowBorder) {
        InsetRect(&viewRect, 1, 1);
    }
    if (mShowScrollbar) {
        viewRect.right -= kScrollbarWidth;
    }

    // Update the list's view rect
    (*mListHandle)->rView = viewRect;

    // Update cell size for new width
    Point cellSize;
    cellSize.h = viewRect.right - viewRect.left;
    cellSize.v = kCellHeight;
    LCellSize(cellSize, mListHandle);

    // Resize the list
    short listWidth = viewRect.right - viewRect.left;
    short listHeight = viewRect.bottom - viewRect.top;
    LSize(listWidth, listHeight, mListHandle);

    // Update scrollbar position
    if (mVScrollbar) {
        Rect scrollRect;
        scrollRect.left = bounds.right - kScrollbarWidth;
        if (mShowBorder) {
            scrollRect.left = bounds.right - kScrollbarWidth - 1;
        }
        scrollRect.top = bounds.top;
        scrollRect.right = bounds.right;
        scrollRect.bottom = bounds.bottom;
        if (mShowBorder) {
            scrollRect.top += 1;
            scrollRect.bottom -= 1;
        }
        MoveControl(mVScrollbar, scrollRect.left, scrollRect.top);
        SizeControl(mVScrollbar, scrollRect.right - scrollRect.left, scrollRect.bottom - scrollRect.top);
        updateScrollbar();
    }
}

void ListViewImpl::draw(const Rect& parentBounds) {
    // Use pre-computed absolute frame from resolveFrames phase
    Rect bounds = absoluteFrame();

    // Check pending edit timer
    if (mPendingEditIndex >= 0 && mPendingEditTime > 0) {
        if (TickCount() >= mPendingEditTime) {
            int indexToEdit = mPendingEditIndex;
            mPendingEditIndex = -1;
            mPendingEditTime = 0;
            beginEditing(indexToEdit);
        }
    }

    // Sync list's internal state if bounds changed
    if (mListHandle && (bounds.left != mBounds.left || bounds.top != mBounds.top ||
                        bounds.right != mBounds.right || bounds.bottom != mBounds.bottom)) {
        mBounds = bounds;

        // If editing, cancel it since bounds changed
        if (mEditTE) {
            endEditing(false);
        }

        // Calculate new view rect (excluding our custom scrollbar and grow box)
        Rect viewRect = bounds;
        if (mShowBorder) {
            InsetRect(&viewRect, 1, 1);
        }
        if (mShowScrollbar) {
            viewRect.right -= kScrollbarWidth;
            viewRect.bottom -= kGrowBoxSize;
        }

        // Update the list's internal view rect
        (*mListHandle)->rView = viewRect;

        // Update cell size for new width
        Point cellSize;
        cellSize.h = viewRect.right - viewRect.left;
        cellSize.v = kCellHeight;
        LCellSize(cellSize, mListHandle);

        // Resize the list
        short listWidth = viewRect.right - viewRect.left;
        short listHeight = viewRect.bottom - viewRect.top;
        LSize(listWidth, listHeight, mListHandle);

        // Update scrollbar position (leave room for grow box)
        if (mVScrollbar) {
            Rect scrollRect;
            scrollRect.left = bounds.right - kScrollbarWidth;
            if (mShowBorder) {
                scrollRect.left = bounds.right - kScrollbarWidth - 1;
            }
            scrollRect.top = bounds.top;
            scrollRect.right = bounds.right;
            scrollRect.bottom = bounds.bottom - kGrowBoxSize;
            if (mShowBorder) {
                scrollRect.top += 1;
            }
            MoveControl(mVScrollbar, scrollRect.left, scrollRect.top);
            SizeControl(mVScrollbar, scrollRect.right - scrollRect.left, scrollRect.bottom - scrollRect.top);
        }
    } else {
        mBounds = bounds;
    }

    // Update scrollbar values
    if (mVScrollbar) {
        updateScrollbar();
    }

    // Draw border
    if (mShowBorder) {
        PenNormal();
        FrameRect(&bounds);
    }

    // Draw list content
    if (mListHandle && mWindow) {
        SetPort(mWindow);

        // Get update region (list area excluding scrollbar and grow box)
        RgnHandle updateRgn = NewRgn();
        Rect viewRect = bounds;
        if (mShowBorder) {
            InsetRect(&viewRect, 1, 1);
        }
        if (mShowScrollbar) {
            viewRect.right -= kScrollbarWidth;
            viewRect.bottom -= kGrowBoxSize;
        }
        RectRgn(updateRgn, &viewRect);

        // Clip to viewRect so list content doesn't draw outside bounds
        RgnHandle saveClip = NewRgn();
        GetClip(saveClip);
        ClipRect(&viewRect);

        LUpdate(updateRgn, mListHandle);

        // Draw row images on top of the list content
        drawImages(bounds);

        // Draw inline edit box if editing
        if (mEditTE && mEditingIndex >= 0) {
            drawEditBox();
        }

        // Restore original clip region
        SetClip(saveClip);
        DisposeRgn(saveClip);
        DisposeRgn(updateRgn);
    }

    clearNeedsRedraw();
}

bool ListViewImpl::handleClick(Point localPt) {
    if (!mListHandle || !mWindow) {
        return false;
    }

    Rect bounds = absoluteFrame();
    if (!PtInRect(localPt, &bounds)) {
        // Click outside - if editing, end the edit
        if (mEditTE) {
            endEditing(true);
        }
        return false;
    }

    SetPort(mWindow);

    // If editing, check if click is in the edit box
    if (mEditTE) {
        if (PtInRect(localPt, &mEditRect)) {
            // Click in edit box - let TE handle it
            TEClick(localPt, false, mEditTE);
            return true;
        } else {
            // Click outside edit box - end editing
            endEditing(true);
            // Fall through to handle the click normally
        }
    }

    // Check scrollbar first
    if (handleScrollbarClick(localPt)) {
        return true;
    }

    // This list now has focus (for Return key to start editing)
    sFocusedList = this;

    // Remember selection before click
    int prevSelection = selectedIndex();

    // Let the List Manager handle list clicks
    Boolean doubleClick = LClick(localPt, 0, mListHandle);

    // Check for selection change
    int newSelection = selectedIndex();

    if (newSelection != mLastSelectedIndex) {
        // Selection changed - clear any pending edit
        mPendingEditIndex = -1;
        mPendingEditTime = 0;

        mLastSelectedIndex = newSelection;
        if (mSelectionCallback && newSelection >= 0) {
            mSelectionCallback(newSelection, mItems[newSelection]);
        }
    } else if (isEditable() && newSelection >= 0 && newSelection == prevSelection && !doubleClick) {
        // Clicked on already-selected item (not a double-click)
        // Start the delayed edit timer
        mPendingEditIndex = newSelection;
        mPendingEditTime = TickCount() + kEditClickDelay;
    }

    (void)doubleClick;
    return true;
}

void ListViewImpl::setItems(const std::vector<std::string>& items) {
    mItems = items;
    mImageURLs.clear();
    mImages.clear();

    if (mListHandle && mWindow) {
        rebuildList();
    }
}

void ListViewImpl::setItems(const std::vector<std::string>& items, const std::vector<std::string>& imageURLs) {
    mItems = items;
    mImageURLs = imageURLs;
    rebuildImages();

    if (mListHandle && mWindow) {
        rebuildList();
    }
}

void ListViewImpl::setImageURLs(const std::vector<std::string>& imageURLs) {
    mImageURLs = imageURLs;
    rebuildImages();
}

void ListViewImpl::rebuildImages() {
    mImages.clear();
    mImages.reserve(mImageURLs.size());

    for (const auto& url : mImageURLs) {
        if (!url.empty()) {
            auto img = std::make_shared<AsyncImage>(url, kImageSize, kImageSize);
            mImages.push_back(img);
        } else {
            mImages.push_back(nullptr);
        }
    }
}

void ListViewImpl::drawImages(const Rect& bounds) {
    if (mImages.empty() || !mListHandle) {
        return;
    }

    // Get list info for calculating visible rows
    Rect viewRect = bounds;
    if (mShowBorder) {
        InsetRect(&viewRect, 1, 1);
    }

    // The visible field is a ListBounds (Rect) with row/column indices
    // top = first visible row, bottom = last visible row + 1
    ListBounds visible = (*mListHandle)->visible;
    short firstVisibleRow = visible.top;
    short lastVisibleRow = visible.bottom;

    // Draw images for visible rows
    for (short rowIndex = firstVisibleRow; rowIndex < lastVisibleRow && rowIndex < static_cast<short>(mImages.size()); rowIndex++) {
        auto& img = mImages[rowIndex];

        if (img) {
            // Calculate image position for this row
            // Row position relative to first visible row
            short rowOffset = rowIndex - firstVisibleRow;

            // Images go on the left side of the cell
            Rect imgBounds;
            imgBounds.left = viewRect.left + 2;
            imgBounds.top = viewRect.top + (rowOffset * kCellHeight);
            imgBounds.right = imgBounds.left + kImageSize;
            imgBounds.bottom = imgBounds.top + kImageSize;

            // Draw the async image at this absolute position
            img->drawAt(imgBounds);
        }
    }
}

void ListViewImpl::rebuildList() {
    if (!mListHandle || !mWindow) {
        return;
    }

    SetPort(mWindow);

    // Turn off drawing while we modify the list
    LSetDrawingMode(false, mListHandle);

    // Get current row count
    Rect dataBounds = (*mListHandle)->dataBounds;
    short currentRows = dataBounds.bottom - dataBounds.top;
    short newRows = static_cast<short>(mItems.size());

    // Adjust row count
    if (newRows > currentRows) {
        LAddRow(newRows - currentRows, currentRows, mListHandle);
    } else if (newRows < currentRows) {
        LDelRow(currentRows - newRows, newRows, mListHandle);
    }

    // Update cell contents
    for (size_t i = 0; i < mItems.size(); i++) {
        Cell cell;
        cell.h = 0;
        cell.v = static_cast<short>(i);

        const std::string& item = mItems[i];
        LSetCell(item.c_str(), static_cast<short>(item.length()), cell, mListHandle);
    }

    // Turn drawing back on and redraw
    LSetDrawingMode(true, mListHandle);

    // Invalidate to trigger redraw
    if (mWindow) {
        InvalRect(&mBounds);
    }
}

int ListViewImpl::selectedIndex() const {
    if (!mListHandle) {
        return -1;
    }

    Cell cell = {0, 0};
    if (LGetSelect(true, &cell, mListHandle)) {
        return cell.v;
    }
    return -1;
}

void ListViewImpl::setSelectedIndex(int index) {
    if (!mListHandle) {
        return;
    }

    // Deselect all first
    Cell cell = {0, 0};
    while (LGetSelect(true, &cell, mListHandle)) {
        LSetSelect(false, cell, mListHandle);
        cell.h = 0;
        cell.v = 0;
    }

    // Select the new cell
    if (index >= 0 && index < static_cast<int>(mItems.size())) {
        cell.h = 0;
        cell.v = static_cast<short>(index);
        LSetSelect(true, cell, mListHandle);

        // Scroll to make visible
        LAutoScroll(mListHandle);

        mLastSelectedIndex = index;
    } else {
        mLastSelectedIndex = -1;
    }

    // Redraw
    if (mWindow) {
        InvalRect(&mBounds);
    }
}

std::string ListViewImpl::selectedItem() const {
    int idx = selectedIndex();
    if (idx >= 0 && idx < static_cast<int>(mItems.size())) {
        return mItems[idx];
    }
    return "";
}

ListViewImpl& ListViewImpl::onSelection(SelectionCallback callback) {
    mSelectionCallback = std::move(callback);
    return *this;
}

ListViewImpl& ListViewImpl::singleSelection(bool flag) {
    mSingleSelection = flag;
    if (mListHandle) {
        if (flag) {
            (*mListHandle)->selFlags = lOnlyOne;
        } else {
            (*mListHandle)->selFlags = 0;
        }
    }
    return *this;
}

ListViewImpl& ListViewImpl::showScrollbar(bool flag) {
    mShowScrollbar = flag;
    // Would need to recreate the list to change scrollbar visibility
    return *this;
}

short ListViewImpl::visibleRows() const {
    if (!mListHandle) return 0;
    Rect rView = (*mListHandle)->rView;
    short viewHeight = rView.bottom - rView.top;
    return viewHeight / kCellHeight;
}

short ListViewImpl::totalRows() const {
    return static_cast<short>(mItems.size());
}

short ListViewImpl::currentScrollRow() const {
    if (!mListHandle) return 0;
    return (*mListHandle)->visible.top;
}

void ListViewImpl::updateScrollbar() {
    if (!mVScrollbar || !mListHandle) return;

    short total = totalRows();
    short visible = visibleRows();
    short maxScroll = total - visible;
    if (maxScroll < 0) maxScroll = 0;

    short current = currentScrollRow();
    if (current > maxScroll) current = maxScroll;

    SetControlMaximum(mVScrollbar, maxScroll);
    SetControlValue(mVScrollbar, current);
    mScrollValue = current;
}

void ListViewImpl::scrollToRow(short row) {
    if (!mListHandle || !mWindow) return;

    short maxScroll = totalRows() - visibleRows();
    if (maxScroll < 0) maxScroll = 0;
    if (row < 0) row = 0;
    if (row > maxScroll) row = maxScroll;

    // LScroll scrolls by delta, so calculate delta from current position
    short currentRow = currentScrollRow();
    short delta = row - currentRow;
    if (delta != 0) {
        SetPort(mWindow);
        LScroll(0, delta, mListHandle);
        mScrollValue = row;
        if (mVScrollbar) {
            SetControlValue(mVScrollbar, row);
        }
        InvalRect(&mBounds);
    }
}

bool ListViewImpl::handleScrollbarClick(Point localPt) {
    if (!mVScrollbar || !mWindow) return false;

    Rect scrollRect = (*mVScrollbar)->contrlRect;
    if (!PtInRect(localPt, &scrollRect)) return false;

    SetPort(mWindow);

    // Determine which part was clicked
    short part = TestControl(mVScrollbar, localPt);

    short maxScroll = GetControlMaximum(mVScrollbar);
    if (maxScroll <= 0) return true;  // Nothing to scroll

    if (part == kInThumb) {
        // Custom thumb tracking for real-time updates
        Rect trackRect = scrollRect;
        trackRect.top += 16;
        trackRect.bottom -= 16;
        short trackHeight = trackRect.bottom - trackRect.top;

        short visible = visibleRows();
        short total = totalRows();
        short thumbHeight = 16;
        if (total > 0) {
            thumbHeight = (visible * trackHeight) / total;
            if (thumbHeight < 16) thumbHeight = 16;
            if (thumbHeight > trackHeight) thumbHeight = trackHeight;
        }

        short usableHeight = trackHeight - thumbHeight;
        if (usableHeight <= 0) return true;

        short currentValue = GetControlValue(mVScrollbar);
        short thumbTop = trackRect.top + (currentValue * usableHeight) / maxScroll;
        short dragOffset = localPt.v - thumbTop;

        while (StillDown()) {
            Point mousePt;
            GetMouse(&mousePt);

            short newThumbTop = mousePt.v - dragOffset;
            if (newThumbTop < trackRect.top) newThumbTop = trackRect.top;
            if (newThumbTop > trackRect.top + usableHeight) newThumbTop = trackRect.top + usableHeight;

            short newValue = ((newThumbTop - trackRect.top) * maxScroll + usableHeight/2) / usableHeight;
            if (newValue < 0) newValue = 0;
            if (newValue > maxScroll) newValue = maxScroll;

            if (newValue != mScrollValue) {
                SetControlValue(mVScrollbar, newValue);
                scrollToRow(newValue);
            }
        }
    } else if (part == kInUpButton) {
        do {
            Point mousePt;
            GetMouse(&mousePt);
            if (TestControl(mVScrollbar, mousePt) == kInUpButton) {
                short current = GetControlValue(mVScrollbar);
                if (current > 0) {
                    scrollToRow(current - 1);
                }
            }
            unsigned long dummy;
            Delay(3, &dummy);
        } while (StillDown());
    } else if (part == kInDownButton) {
        do {
            Point mousePt;
            GetMouse(&mousePt);
            if (TestControl(mVScrollbar, mousePt) == kInDownButton) {
                short current = GetControlValue(mVScrollbar);
                short maxVal = GetControlMaximum(mVScrollbar);
                if (current < maxVal) {
                    scrollToRow(current + 1);
                }
            }
            unsigned long dummy;
            Delay(3, &dummy);
        } while (StillDown());
    } else if (part == kInPageUp) {
        short current = GetControlValue(mVScrollbar);
        short pageSize = std::max<short>(1, visibleRows() - 1);
        scrollToRow(current - pageSize);
    } else if (part == kInPageDown) {
        short current = GetControlValue(mVScrollbar);
        short pageSize = std::max<short>(1, visibleRows() - 1);
        scrollToRow(current + pageSize);
    }

    return true;
}

// ============================================================================
// Inline Editing Support
// ============================================================================

ListViewImpl& ListViewImpl::onItemEdit(EditCallback callback) {
    mEditCallback = std::move(callback);
    return *this;
}

Rect ListViewImpl::getCellRect(int index) const {
    Rect cellRect = {0, 0, 0, 0};
    if (!mListHandle || index < 0 || index >= static_cast<int>(mItems.size())) {
        return cellRect;
    }

    // Get the list's view rect
    Rect viewRect = (*mListHandle)->rView;

    // Calculate cell position relative to visible area
    short firstVisible = (*mListHandle)->visible.top;
    short rowOffset = static_cast<short>(index) - firstVisible;

    // Cell might be scrolled out of view
    if (rowOffset < 0 || rowOffset >= visibleRows()) {
        return cellRect;  // Return empty rect if not visible
    }

    cellRect.left = viewRect.left;
    cellRect.top = viewRect.top + (rowOffset * kCellHeight);
    cellRect.right = viewRect.right;
    cellRect.bottom = cellRect.top + kCellHeight;

    return cellRect;
}

void ListViewImpl::beginEditing(int index) {
    if (!isEditable() || !mWindow || !mListHandle) {
        return;
    }

    if (index < 0 || index >= static_cast<int>(mItems.size())) {
        return;
    }

    // End any existing edit first
    if (mEditTE) {
        endEditing(true);
    }

    // Make sure the cell is visible
    Cell cell = {0, static_cast<short>(index)};
    LAutoScroll(mListHandle);

    // Get the cell rect
    Rect cellRect = getCellRect(index);
    if (cellRect.right <= cellRect.left) {
        return;  // Cell not visible
    }

    SetPort(mWindow);

    // Inset slightly for the edit box appearance
    mEditRect = cellRect;
    InsetRect(&mEditRect, 2, 1);

    // Create TextEdit for editing
    mEditTE = TENew(&mEditRect, &mEditRect);
    if (!mEditTE) {
        return;
    }

    // Set the current text
    const std::string& currentText = mItems[index];
    TESetText(currentText.c_str(), currentText.length(), mEditTE);

    // Select all text (Finder behavior)
    TESetSelect(0, 32767, mEditTE);

    // Activate
    TEActivate(mEditTE);

    mEditingIndex = index;
    sActiveEditor = this;

    // Clear pending edit state
    mPendingEditIndex = -1;
    mPendingEditTime = 0;

    // Force redraw to show the edit box
    setNeedsRedraw();
}

void ListViewImpl::endEditing(bool save) {
    if (!mEditTE) {
        return;
    }

    if (save && mEditingIndex >= 0 && mEditingIndex < static_cast<int>(mItems.size())) {
        // Get the edited text
        CharsHandle textHandle = TEGetText(mEditTE);
        short textLength = (*mEditTE)->teLength;

        std::string newValue(reinterpret_cast<const char*>(*textHandle), textLength);

        // Only update if changed
        if (newValue != mItems[mEditingIndex]) {
            // Update our internal item
            mItems[mEditingIndex] = newValue;

            // Update the list cell
            Cell cell = {0, static_cast<short>(mEditingIndex)};
            LSetCell(newValue.c_str(), static_cast<short>(newValue.length()), cell, mListHandle);

            // Call the callback
            if (mEditCallback) {
                mEditCallback(mEditingIndex, newValue);
            }
        }
    }

    // Clean up
    TEDeactivate(mEditTE);
    TEDispose(mEditTE);
    mEditTE = nullptr;

    if (sActiveEditor == this) {
        sActiveEditor = nullptr;
    }

    int wasEditing = mEditingIndex;
    mEditingIndex = -1;

    // Redraw the cell to show the updated text
    if (mWindow && wasEditing >= 0) {
        Rect cellRect = getCellRect(wasEditing);
        if (cellRect.right > cellRect.left) {
            SetPort(mWindow);
            InvalRect(&cellRect);
        }
    }

    setNeedsRedraw();
}

void ListViewImpl::drawEditBox() {
    if (!mEditTE || !mWindow) {
        return;
    }

    SetPort(mWindow);

    // Draw the edit box background and border (Finder-style)
    Rect boxRect = mEditRect;
    InsetRect(&boxRect, -2, -1);

    // White background
    EraseRect(&boxRect);

    // Black border
    PenNormal();
    FrameRect(&boxRect);

    // Draw the TextEdit content
    TEUpdate(&mEditRect, mEditTE);
}

bool ListViewImpl::handleKeyEvent(const EventRecord& event) {
    char key = event.message & charCodeMask;

    // If actively editing, handle keys for the editor
    if (sActiveEditor && sActiveEditor->mEditTE) {
        // Handle special keys
        if (key == kReturnKey || key == kEnterKey) {
            sActiveEditor->endEditing(true);  // Confirm edit
            return true;
        }

        if (key == kEscapeKey) {
            sActiveEditor->endEditing(false);  // Cancel edit
            return true;
        }

        if (key == kTabKey) {
            // Tab could move to next item, but for now just end editing
            sActiveEditor->endEditing(true);
            return true;
        }

        // Pass other keys to TextEdit
        TEKey(key, sActiveEditor->mEditTE);
        sActiveEditor->setNeedsRedraw();
        return true;
    }

    // Not editing - check if Return should start editing on focused list
    if (sFocusedList && sFocusedList->isEditable()) {
        if (key == kReturnKey || key == kEnterKey) {
            int selected = sFocusedList->selectedIndex();
            if (selected >= 0) {
                sFocusedList->beginEditing(selected);
                return true;
            }
        }
    }

    return false;
}

void ListViewImpl::idleTick() {
    if (sActiveEditor && sActiveEditor->mEditTE) {
        TEIdle(sActiveEditor->mEditTE);
    }
}

} // namespace ClassicUI

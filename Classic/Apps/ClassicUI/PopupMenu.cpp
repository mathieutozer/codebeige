/*
 * PopupMenu - Implementation with GA appearance
 *
 * Uses manual drawing and PopUpMenuSelect for reliable popup behavior
 * across different Classic Mac OS versions.
 */

#include "PopupMenu.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"
#include "SerialDebug.h"

#include <Controls.h>
#include <Menus.h>
#include <Quickdraw.h>

#include <cstring>

namespace ClassicUI {

// Start at 200 to avoid collision with menu bar menus (which start at 128)
short PopupMenuView::sNextMenuID = 200;

PopupMenuView::PopupMenuView(std::vector<MenuItemConfig> items)
    : mItems(std::move(items))
    , mMenuID(sNextMenuID++)
{
    // Set default size
    YGNodeStyleSetWidth(mYogaNode, kDefaultWidth);
    YGNodeStyleSetHeight(mYogaNode, kPopupHeight);
}

PopupMenuView::~PopupMenuView() {
    destroyControls();
}

void PopupMenuView::buildMenu() {
    if (mMenu) {
        DeleteMenu(mMenuID);
        DisposeMenu(mMenu);
        mMenu = nullptr;
    }

    // Create an empty menu - we'll populate it with items
    Str255 menuTitle = "\p";  // Empty title for popup menus
    mMenu = NewMenu(mMenuID, menuTitle);

    if (!mMenu) {
        DEBUG_LOG("PopupMenu: Failed to create menu");
        return;
    }

    // Add items to the menu
    for (size_t i = 0; i < mItems.size(); i++) {
        const MenuItemConfig& item = mItems[i];

        if (item.isSeparator) {
            // Add separator line
            AppendMenu(mMenu, "\p(-");
        } else {
            // Convert title to Pascal string
            Str255 pItem;
            size_t len = item.title.length();
            if (len > 255) len = 255;
            pItem[0] = static_cast<unsigned char>(len);
            std::memcpy(&pItem[1], item.title.c_str(), len);

            AppendMenu(mMenu, pItem);

            // Apply initial state
            short itemNum = static_cast<short>(i + 1);  // 1-indexed

            if (item.checked) {
                CheckItem(mMenu, itemNum, true);
            }

            if (!item.enabled) {
                DisableItem(mMenu, itemNum);
            }
        }
    }

    // Insert the menu into the hierarchical menu list
    InsertMenu(mMenu, -1);
}

void PopupMenuView::createControls(WindowPtr window, const Rect& bounds) {
    mWindow = window;
    buildMenu();
}

void PopupMenuView::destroyControls() {
    if (mMenu) {
        DeleteMenu(mMenuID);
        DisposeMenu(mMenu);
        mMenu = nullptr;
    }
    mWindow = nullptr;
}

void PopupMenuView::updateControlBounds(const Rect& bounds) {
    // No control to update - we draw manually
}

void PopupMenuView::draw(const Rect& parentBounds) {
    if (!mWindow) {
        clearNeedsRedraw();
        return;
    }

    Rect bounds = absoluteFrame();

    GrafPtr savedPort;
    GetPort(&savedPort);
    SetPort(mWindow);

    // Inflate bounds to include drop shadow (1 pixel right and bottom)
    Rect eraseRect = bounds;
    eraseRect.right += 1;
    eraseRect.bottom += 1;

    // Use Yoga's layout change tracking for proper erase
    if (layoutChanged()) {
        Rect prevFrame = previousFrame();
        if (prevFrame.right > prevFrame.left && prevFrame.bottom > prevFrame.top) {
            // Inflate previous frame for its shadow too
            Rect prevEraseRect = prevFrame;
            prevEraseRect.right += 1;
            prevEraseRect.bottom += 1;

            // Create union of previous and current erase rects (both with shadow)
            Rect unionRect;
            unionRect.left = (prevEraseRect.left < eraseRect.left) ? prevEraseRect.left : eraseRect.left;
            unionRect.top = (prevEraseRect.top < eraseRect.top) ? prevEraseRect.top : eraseRect.top;
            unionRect.right = (prevEraseRect.right > eraseRect.right) ? prevEraseRect.right : eraseRect.right;
            unionRect.bottom = (prevEraseRect.bottom > eraseRect.bottom) ? prevEraseRect.bottom : eraseRect.bottom;
            EraseRect(&unionRect);
        } else {
            EraseRect(&eraseRect);
        }
        clearLayoutChanged();
    } else {
        // No layout change - just erase current bounds (with shadow)
        EraseRect(&eraseRect);
    }

    // Calculate label width if we have a label
    short labelWidth = 0;
    if (!mLabel.empty()) {
        // Approximate label width (7 pixels per char + padding)
        labelWidth = mLabel.length() * 7 + 8;
    }

    // Draw the label if present
    if (!mLabel.empty()) {
        MoveTo(bounds.left, bounds.top + 14);
        DrawText(mLabel.c_str(), 0, mLabel.length());
    }

    // Calculate popup button rect (after label)
    Rect popupRect = bounds;
    popupRect.left += labelWidth;

    // GA popup frame with beveled edges
    // Outer frame
    GA::SetForeColor(GA::kGray10);
    FrameRect(&popupRect);

    // Inner bevel - light top/left
    Rect innerRect = popupRect;
    InsetRect(&innerRect, 1, 1);
    GA::SetForeColor(GA::kWhite);
    GA::TopLeftSide(innerRect, 0, 0, 0, 0);

    // Inner bevel - dark bottom/right
    GA::SetForeColor(GA::kGray5);
    GA::BottomRightSide(innerRect, 0, 0, 0, 0);

    // Draw the selected item text
    ForeColor(blackColor);
    std::string selectedText = selectedTitle();
    if (!selectedText.empty()) {
        short textLeft = popupRect.left + 6;
        short textTop = popupRect.top + 14;
        MoveTo(textLeft, textTop);
        DrawText(selectedText.c_str(), 0, selectedText.length());
    }

    // Draw the down arrow on the right side
    short arrowX = popupRect.right - 16;
    short arrowY = popupRect.top + ((popupRect.bottom - popupRect.top) / 2);

    // GA style down-pointing triangle
    ForeColor(blackColor);
    MoveTo(arrowX, arrowY - 2);
    LineTo(arrowX + 8, arrowY - 2);
    LineTo(arrowX + 4, arrowY + 3);
    LineTo(arrowX, arrowY - 2);

    SetPort(savedPort);
    clearNeedsRedraw();
}

bool PopupMenuView::handleClick(Point localPt) {
    if (!mMenu || !mWindow) return false;

    Rect bounds = absoluteFrame();

    // Calculate label width
    short labelWidth = 0;
    if (!mLabel.empty()) {
        labelWidth = mLabel.length() * 7 + 4;
    }

    // Popup button rect (after label)
    Rect popupRect = bounds;
    popupRect.left += labelWidth;

    if (!PtInRect(localPt, &popupRect)) return false;

    // Convert to global coordinates for PopUpMenuSelect
    GrafPtr savedPort;
    GetPort(&savedPort);
    SetPort(mWindow);

    Point globalPt;
    globalPt.h = popupRect.left;
    globalPt.v = popupRect.top;
    LocalToGlobal(&globalPt);

    // Invert the popup to show it's being clicked
    InvertRect(&popupRect);

    // Show the popup menu
    // PopUpMenuSelect returns (menuID << 16) | itemNum, or 0 if no selection
    long result = PopUpMenuSelect(
        mMenu,
        globalPt.v,           // top
        globalPt.h,           // left
        mSelection            // currently selected item
    );

    // Restore appearance
    InvertRect(&popupRect);

    SetPort(savedPort);

    if (result != 0) {
        short selectedItem = result & 0xFFFF;

        if (selectedItem > 0 && selectedItem != mSelection) {
            mSelection = selectedItem;

            // Get the selected item's title
            std::string title = selectedTitle();

            // Redraw to show new selection
            setNeedsRedraw();

            // Invoke callback
            if (mChangeHandler) {
                mChangeHandler(mSelection, title);
            }

            // Execute the item's action if it has one
            if (mSelection > 0 && static_cast<size_t>(mSelection) <= mItems.size()) {
                const MenuItemConfig& item = mItems[mSelection - 1];
                if (item.action) {
                    item.action();
                }
            }
        }
    }

    return true;
}

PopupMenuView& PopupMenuView::selection(int index) {
    if (index >= 1 && static_cast<size_t>(index) <= mItems.size()) {
        mSelection = index;
        setNeedsRedraw();
    }
    return *this;
}

std::string PopupMenuView::selectedTitle() const {
    if (mSelection > 0 && static_cast<size_t>(mSelection) <= mItems.size()) {
        return mItems[mSelection - 1].title;
    }
    return "";
}

PopupMenuView& PopupMenuView::label(const std::string& text) {
    mLabel = text;
    return *this;
}

PopupMenuView& PopupMenuView::onChange(ChangeHandler handler) {
    mChangeHandler = std::move(handler);
    return *this;
}

PopupMenuView& PopupMenuView::width(float w) {
    // Like SwiftUI's .frame(width:) - sets a fixed width
    YGNodeStyleSetWidth(mYogaNode, w);
    YGNodeStyleSetMinWidth(mYogaNode, w);
    YGNodeStyleSetMaxWidth(mYogaNode, w);
    return *this;
}

void PopupMenuView::syncSelectionToControl() {
    setNeedsRedraw();
}

} // namespace ClassicUI

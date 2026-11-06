/*
 * PopupMenu - Declarative popup menu control for Classic Mac OS
 *
 * The popup menu provides a declarative way to create popup menus
 * using the same API pattern as MenuBar, but rendered as a control.
 *
 * Example usage:
 *
 *   auto popup = MakePopupMenu({
 *       MenuItem("Small"),
 *       MenuItem("Medium"),
 *       MenuItem("Large"),
 *       MenuSeparator(),
 *       MenuItem("Custom...")
 *   });
 *   popup->selection(1);  // Select "Medium" (1-indexed)
 *   popup->onChange([](int index, const std::string& title) {
 *       // Handle selection change
 *   });
 *
 * The popup menu uses the native Mac popup menu control (popupMenuProc)
 * for authentic appearance and behavior.
 */

#pragma once

#include "View.h"
#include "MenuBar.h"  // For MenuItemConfig

#include <Controls.h>
#include <Menus.h>

#include <functional>
#include <vector>
#include <string>
#include <memory>

namespace ClassicUI {

class PopupMenuView : public View {
public:
    using ChangeHandler = std::function<void(int index, const std::string& title)>;

    PopupMenuView(std::vector<MenuItemConfig> items);
    ~PopupMenuView() override;

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

    void createControls(WindowPtr window, const Rect& bounds) override;
    void destroyControls() override;
    void updateControlBounds(const Rect& bounds) override;

    const char* viewTypeName() const override { return "PopupMenu"; }

    // Get/set current selection (1-indexed, like Mac menu items)
    int selection() const { return mSelection; }
    PopupMenuView& selection(int index);

    // Get currently selected item title
    std::string selectedTitle() const;

    // Set a title/label prefix shown before the popup (optional)
    PopupMenuView& label(const std::string& text);

    // Callback when selection changes
    PopupMenuView& onChange(ChangeHandler handler);

    // Set width (height is fixed at standard popup height)
    // Like SwiftUI's .frame(width:) - sets a fixed width
    PopupMenuView& width(float w);

private:
    void buildMenu();
    void syncSelectionToControl();

    std::vector<MenuItemConfig> mItems;
    std::string mLabel;
    ChangeHandler mChangeHandler;

    MenuHandle mMenu = nullptr;
    WindowPtr mWindow = nullptr;
    int mSelection = 1;  // 1-indexed like Mac menus
    short mMenuID = 0;

    static short sNextMenuID;  // Auto-incrementing menu IDs

    // Standard popup menu control height
    static constexpr int kPopupHeight = 20;
    static constexpr int kDefaultWidth = 150;
};

// Factory function
inline std::shared_ptr<PopupMenuView> PopupMenu(std::vector<MenuItemConfig> items) {
    return std::make_shared<PopupMenuView>(std::move(items));
}

} // namespace ClassicUI

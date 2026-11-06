/*
 * MenuBar - Declarative menu bar for Classic Mac OS
 *
 * The menu system provides a declarative way to define application menus,
 * similar to the view hierarchy. Menus are created using builder functions
 * and installed via a MenuBar object.
 *
 * Example usage:
 *
 *   auto menuBar = MenuBar({
 *       AppleMenu(MenuItem("About My App", showAboutAction)),
 *       Menu("File", {
 *           MenuItem("New", newAction).shortcut('N'),
 *           MenuItem("Open", openAction).shortcut('O'),
 *           MenuSeparator(),
 *           MenuItem("Quit", quitAction).shortcut('Q')
 *       }),
 *       Menu("View", {
 *           MenuItem("Toggle Sidebar", toggleAction).shortcut('S')
 *       })
 *   });
 *   menuBar->install();
 *
 *   // In your event loop or ClassicWindow, handle menu clicks:
 *   menuBar->handleSelection(MenuSelect(event.where));
 *
 *   // Update item states dynamically:
 *   menuBar->setItemChecked(kViewMenuID, 1, sidebarVisible);
 */

#pragma once

#include <Menus.h>

#include <functional>
#include <vector>
#include <string>
#include <memory>

namespace ClassicUI {

// Action callback type
using ActionCallback = std::function<void()>;

// Menu item configuration - describes a single menu item
struct MenuItemConfig {
    std::string title;
    ActionCallback action;
    char shortcutKey = 0;      // Command key shortcut (0 = none)
    bool enabled = true;
    bool checked = false;
    bool isSeparator = false;

    // Builder methods for chaining
    MenuItemConfig& shortcut(char key) { shortcutKey = key; return *this; }
    MenuItemConfig& disabled() { enabled = false; return *this; }
    MenuItemConfig& check(bool c = true) { checked = c; return *this; }
};

// Menu configuration - describes a complete menu
struct MenuConfig {
    std::string title;
    std::vector<MenuItemConfig> items;
    short menuID = 0;          // Assigned automatically by MenuBar
    bool isAppleMenu = false;  // Special handling for Apple menu
};

// Menu action binding - maps an actionId string to a callback
struct MenuActionBinding {
    std::string actionId;
    ActionCallback callback;
};

// MenuBarView - manages the application's menu bar
class MenuBarView {
public:
    MenuBarView(std::vector<MenuConfig> menus);
    ~MenuBarView();

    // Install menus into the system menu bar (programmatic creation)
    void install();

    // Install menus from MBAR resource (visual structure from resources,
    // action callbacks from MenuConfigs for dispatch)
    void installFromResource(int mbarID);

    // Handle a menu selection from MenuSelect()
    // Returns true if a menu item was handled
    bool handleSelection(long menuResult);

    // Update item states
    void setItemChecked(short menuID, short item, bool checked);
    void setItemEnabled(short menuID, short item, bool enabled);
    void setItemText(short menuID, short item, const std::string& text);

    // Get menu handle by ID (for advanced use)
    MenuHandle getMenu(short menuID) const;

    // Check if menus have been installed
    bool isInstalled() const { return mInstalled; }

private:
    std::vector<MenuConfig> mMenus;
    std::vector<MenuHandle> mMenuHandles;
    bool mInstalled = false;
    short mNextMenuID = 128;   // Start menu IDs at 128 (Apple convention)

    // Resource-based action dispatch table: key = (menuID << 16) | itemNum
    std::vector<std::pair<long, ActionCallback>> mActionTable;
    // Menu IDs that are Apple menus (need DA handling)
    std::vector<short> mAppleMenuIDs;

    void createMenu(MenuConfig& config);
    size_t findMenuIndex(short menuID) const;

    friend MenuBarView* MenuBarFromResourceImpl(
        int mbarID, int cumaResID,
        const std::vector<MenuActionBinding>& actionBindings);
};

// Shared menu bar instance (one per application)
MenuBarView* getMenuBar();
void setMenuBar(std::shared_ptr<MenuBarView> menuBar);

// ============================================================================
// Menu Builder Functions
// ============================================================================

// Create a menu item with action
inline MenuItemConfig MenuItem(const std::string& title, ActionCallback action) {
    MenuItemConfig config;
    config.title = title;
    config.action = std::move(action);
    return config;
}

// Create a menu item without action (for popup menus where only selection matters)
inline MenuItemConfig MenuItem(const std::string& title) {
    MenuItemConfig config;
    config.title = title;
    return config;
}

// Create a separator
inline MenuItemConfig MenuSeparator() {
    MenuItemConfig config;
    config.isSeparator = true;
    return config;
}

// Create a standard menu
inline MenuConfig Menu(const std::string& title, std::vector<MenuItemConfig> items) {
    MenuConfig config;
    config.title = title;
    config.items = std::move(items);
    return config;
}

// Create the Apple menu (special - appears first with apple character)
inline MenuConfig AppleMenu(MenuItemConfig aboutItem) {
    MenuConfig config;
    // Apple character as title (0x14 in Mac Roman)
    config.title = "\024";
    config.isAppleMenu = true;
    config.items.push_back(std::move(aboutItem));
    config.items.push_back(MenuSeparator());
    return config;
}

// Create a MenuBar instance
inline std::shared_ptr<MenuBarView> MenuBar(std::vector<MenuConfig> menus) {
    return std::make_shared<MenuBarView>(std::move(menus));
}

// Create a MenuBar from MBAR + CUMa resources, wiring actionId → callback.
// Loads menu structure from MBAR resource and action mappings from CUMa resource.
std::shared_ptr<MenuBarView> MenuBarFromResource(
    int mbarID,
    int cumaResID,
    const std::vector<MenuActionBinding>& actionBindings);

using MenuBarPtr = std::shared_ptr<MenuBarView>;

} // namespace ClassicUI

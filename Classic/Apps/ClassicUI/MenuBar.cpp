/*
 * MenuBar - Implementation
 */

#include "MenuBar.h"
#include "SerialDebug.h"

#include <Menus.h>
#include <Resources.h>

#include <cstring>

namespace ClassicUI {

// Global shared menu bar instance
static std::shared_ptr<MenuBarView> sSharedMenuBar;

MenuBarView* getMenuBar() {
    return sSharedMenuBar.get();
}

void setMenuBar(std::shared_ptr<MenuBarView> menuBar) {
    sSharedMenuBar = std::move(menuBar);
}

MenuBarView::MenuBarView(std::vector<MenuConfig> menus)
    : mMenus(std::move(menus))
{
    // Assign menu IDs
    for (auto& menu : mMenus) {
        menu.menuID = mNextMenuID++;
    }
}

MenuBarView::~MenuBarView() {
    // Dispose of menu handles
    for (MenuHandle handle : mMenuHandles) {
        if (handle) {
            DeleteMenu((*handle)->menuID);
            DisposeMenu(handle);
        }
    }
    mMenuHandles.clear();

    // Clear the menu bar if we were installed
    if (mInstalled) {
        ClearMenuBar();
        DrawMenuBar();
    }
}

void MenuBarView::createMenu(MenuConfig& config) {
    // Convert title to Pascal string
    Str255 pTitle;
    size_t len = config.title.length();
    if (len > 255) len = 255;
    pTitle[0] = static_cast<unsigned char>(len);
    std::memcpy(&pTitle[1], config.title.c_str(), len);

    // Create the menu
    MenuHandle menu = NewMenu(config.menuID, pTitle);
    if (!menu) {
        DEBUG_LOG("MenuBar: Failed to create menu '%s'", config.title.c_str());
        return;
    }

    // Add items to the menu
    for (size_t i = 0; i < config.items.size(); i++) {
        const MenuItemConfig& item = config.items[i];

        if (item.isSeparator) {
            // Add separator line
            AppendMenu(menu, "\p(-");
        } else {
            // Build item string with optional keyboard shortcut
            // Format: "Item Name/K" where K is the shortcut key
            std::string itemStr = item.title;
            if (item.shortcutKey != 0) {
                itemStr += "/";
                itemStr += item.shortcutKey;
            }

            // Convert to Pascal string
            Str255 pItem;
            size_t itemLen = itemStr.length();
            if (itemLen > 255) itemLen = 255;
            pItem[0] = static_cast<unsigned char>(itemLen);
            std::memcpy(&pItem[1], itemStr.c_str(), itemLen);

            AppendMenu(menu, pItem);

            // Apply initial state
            short itemNum = static_cast<short>(i + 1);  // Menu items are 1-indexed

            if (item.checked) {
                CheckItem(menu, itemNum, true);
            }

            if (!item.enabled) {
                DisableItem(menu, itemNum);
            }
        }
    }

    // For Apple menu, add desk accessories
    if (config.isAppleMenu) {
        AppendResMenu(menu, 'DRVR');
    }

    mMenuHandles.push_back(menu);
}

void MenuBarView::install() {
    if (mInstalled) {
        return;
    }

    // Create all menus
    for (auto& config : mMenus) {
        createMenu(config);
    }

    // Insert menus into the menu bar (in order)
    for (MenuHandle menu : mMenuHandles) {
        if (menu) {
            InsertMenu(menu, 0);  // 0 = append to end
        }
    }

    // Draw the menu bar
    DrawMenuBar();
    mInstalled = true;

    // Set as global menu bar
    setMenuBar(std::shared_ptr<MenuBarView>(this, [](MenuBarView*){}));  // Non-owning
}

void MenuBarView::installFromResource(int mbarID) {
    if (mInstalled) {
        return;
    }

    // Load menu bar from MBAR resource
    Handle mbar = GetNewMBar(mbarID);
    if (!mbar) {
        DEBUG_LOG("MenuBar: Failed to load MBAR resource %d", mbarID);
        return;
    }

    ::SetMenuBar(mbar);
    DisposeHandle(mbar);

    // Add desk accessories to Apple menu
    for (const auto& config : mMenus) {
        if (config.isAppleMenu) {
            MenuHandle appleMenu = GetMenuHandle(config.menuID);
            if (appleMenu) {
                AppendResMenu(appleMenu, 'DRVR');
            }
        }
    }

    DrawMenuBar();
    mInstalled = true;

    // Set as global menu bar for dispatch
    setMenuBar(std::shared_ptr<MenuBarView>(this, [](MenuBarView*){}));  // Non-owning
}

bool MenuBarView::handleSelection(long menuResult) {
    if (menuResult == 0) {
        return false;  // No selection
    }

    // Extract menu ID (high word) and item number (low word)
    short menuID = static_cast<short>((menuResult >> 16) & 0xFFFF);
    short itemNum = static_cast<short>(menuResult & 0xFFFF);

    DEBUG_LOG("MenuBar: selection menuID=%d item=%d", menuID, itemNum);

    // Check resource-based action table first (CUMa dispatch)
    long key = (static_cast<long>(menuID) << 16) | static_cast<long>(itemNum);
    for (const auto& entry : mActionTable) {
        if (entry.first == key) {
            if (entry.second) {
                entry.second();
            }
            HiliteMenu(0);
            return true;
        }
    }

    // Check if this is an Apple menu DA selection (resource-based path)
    for (short appleID : mAppleMenuIDs) {
        if (menuID == appleID) {
            // DA items — handled by the system
            HiliteMenu(0);
            return true;
        }
    }

    // Fall through to programmatic MenuConfig dispatch
    size_t menuIndex = findMenuIndex(menuID);
    if (menuIndex >= mMenus.size()) {
        HiliteMenu(0);
        return false;
    }

    const MenuConfig& config = mMenus[menuIndex];

    // Handle Apple menu specially for desk accessories
    if (config.isAppleMenu && itemNum > static_cast<short>(config.items.size())) {
        HiliteMenu(0);
        return true;
    }

    // Find the item (items are 1-indexed, and separators count)
    if (itemNum < 1 || itemNum > static_cast<short>(config.items.size())) {
        HiliteMenu(0);
        return false;
    }

    const MenuItemConfig& item = config.items[itemNum - 1];

    if (item.isSeparator) {
        HiliteMenu(0);
        return false;
    }

    if (item.action) {
        item.action();
    }

    HiliteMenu(0);
    return true;
}

void MenuBarView::setItemChecked(short menuID, short item, bool checked) {
    size_t menuIndex = findMenuIndex(menuID);
    if (menuIndex < mMenuHandles.size() && mMenuHandles[menuIndex]) {
        CheckItem(mMenuHandles[menuIndex], item, checked);
    }
}

void MenuBarView::setItemEnabled(short menuID, short item, bool enabled) {
    size_t menuIndex = findMenuIndex(menuID);
    if (menuIndex < mMenuHandles.size() && mMenuHandles[menuIndex]) {
        if (enabled) {
            EnableItem(mMenuHandles[menuIndex], item);
        } else {
            DisableItem(mMenuHandles[menuIndex], item);
        }
    }
}

void MenuBarView::setItemText(short menuID, short item, const std::string& text) {
    size_t menuIndex = findMenuIndex(menuID);
    if (menuIndex < mMenuHandles.size() && mMenuHandles[menuIndex]) {
        Str255 pText;
        size_t len = text.length();
        if (len > 255) len = 255;
        pText[0] = static_cast<unsigned char>(len);
        std::memcpy(&pText[1], text.c_str(), len);
        SetMenuItemText(mMenuHandles[menuIndex], item, pText);
    }
}

MenuHandle MenuBarView::getMenu(short menuID) const {
    size_t menuIndex = findMenuIndex(menuID);
    if (menuIndex < mMenuHandles.size()) {
        return mMenuHandles[menuIndex];
    }
    return nullptr;
}

size_t MenuBarView::findMenuIndex(short menuID) const {
    for (size_t i = 0; i < mMenus.size(); i++) {
        if (mMenus[i].menuID == menuID) {
            return i;
        }
    }
    return mMenus.size();  // Not found
}

// ============================================================================
// Resource-based menu bar factory (CUMa dispatch)
// ============================================================================

// Internal helper read functions for CUMa binary parsing (with bounds checking)
static bool readUInt16(const unsigned char*& ptr, const unsigned char* end,
                       unsigned short& out) {
    if (ptr + 2 > end) return false;
    out = (static_cast<unsigned short>(ptr[0]) << 8) | ptr[1];
    ptr += 2;
    return true;
}

static bool readPascalString(const unsigned char*& ptr, const unsigned char* end,
                              std::string& out) {
    if (ptr >= end) return false;
    unsigned char len = *ptr++;
    if (ptr + len > end) return false;
    out.assign(reinterpret_cast<const char*>(ptr), len);
    ptr += len;
    return true;
}

// Detect Apple menus from installed MBAR by checking menu titles.
// The Apple menu title is the apple character (0x14 in Mac Roman).
static void findAppleMenus(int mbarID, std::vector<short>& appleMenuIDs) {
    Handle mbarRes = GetResource('MBAR', mbarID);
    if (!mbarRes || GetHandleSize(mbarRes) < 2) return;

    const unsigned char* data = reinterpret_cast<const unsigned char*>(*mbarRes);
    unsigned short menuCount = (data[0] << 8) | data[1];
    long resSize = GetHandleSize(mbarRes);

    for (unsigned short i = 0; i < menuCount; i++) {
        if (2 + (i + 1) * 2 > resSize) break;
        short menuResID = static_cast<short>(
            (data[2 + i * 2] << 8) | data[2 + i * 2 + 1]);
        MenuHandle menu = GetMenuHandle(menuResID);
        if (menu) {
            // MenuInfo.menuData is a Pascal string starting at offset 14
            // Check if the title is the apple character (0x14)
            unsigned char titleLen = (*menu)->menuData[0];
            if (titleLen == 1 && (*menu)->menuData[1] == 0x14) {
                appleMenuIDs.push_back(menuResID);
            }
        }
    }

    ReleaseResource(mbarRes);
}

MenuBarView* MenuBarFromResourceImpl(
    int mbarID, int cumaResID,
    const std::vector<MenuActionBinding>& actionBindings)
{
    // Create an empty MenuBarView (no programmatic menus)
    auto* view = new MenuBarView({});

    // Load menu bar from MBAR resource
    Handle mbar = GetNewMBar(mbarID);
    if (!mbar) {
        DEBUG_LOG("MenuBarFromResource: Failed to load MBAR %d", mbarID);
        delete view;
        return nullptr;
    }

    ::SetMenuBar(mbar);
    DisposeHandle(mbar);

    // Detect Apple menus from MBAR (before CUMa parsing)
    findAppleMenus(mbarID, view->mAppleMenuIDs);

    // Load CUMa resource for action dispatch mapping
    Handle cumaHandle = GetResource('CUMa', cumaResID);
    if (cumaHandle) {
        HLock(cumaHandle);
        const unsigned char* ptr =
            reinterpret_cast<const unsigned char*>(*cumaHandle);
        const unsigned char* end = ptr + GetHandleSize(cumaHandle);

        // Parse CUMa binary with bounds checking
        unsigned short version = 0;
        unsigned short entryCount = 0;
        if (readUInt16(ptr, end, version) && version == 1 &&
            readUInt16(ptr, end, entryCount)) {

            for (unsigned short i = 0; i < entryCount; i++) {
                unsigned short menuID = 0, itemNum = 0;
                if (!readUInt16(ptr, end, menuID)) break;
                if (!readUInt16(ptr, end, itemNum)) break;
                if (ptr >= end) break;
                unsigned char flags = *ptr++;
                (void)flags;  // Apple menu detection done via MBAR above

                std::string actionId;
                if (!readPascalString(ptr, end, actionId)) break;

                // Find matching callback
                for (const auto& binding : actionBindings) {
                    if (binding.actionId == actionId && binding.callback) {
                        long key = (static_cast<long>(menuID) << 16)
                                 | static_cast<long>(itemNum);
                        view->mActionTable.push_back({key, binding.callback});
                        break;
                    }
                }
            }
        }

        HUnlock(cumaHandle);
        ReleaseResource(cumaHandle);
    }

    // Add desk accessories to Apple menus
    for (short appleID : view->mAppleMenuIDs) {
        MenuHandle appleMenu = GetMenuHandle(appleID);
        if (appleMenu) {
            AppendResMenu(appleMenu, 'DRVR');
        }
    }

    DrawMenuBar();
    view->mInstalled = true;

    return view;
}

std::shared_ptr<MenuBarView> MenuBarFromResource(
    int mbarID,
    int cumaResID,
    const std::vector<MenuActionBinding>& actionBindings)
{
    MenuBarView* raw = MenuBarFromResourceImpl(
        mbarID, cumaResID, actionBindings);
    if (!raw) return nullptr;

    auto ptr = std::shared_ptr<MenuBarView>(raw);
    setMenuBar(ptr);
    return ptr;
}

} // namespace ClassicUI

/*
 * TreeController.h - NSTreeController-inspired binding for hierarchical lists
 *
 * Three parts:
 *   1. TreeNode<T> - Wraps an element with children
 *   2. TreeControllerState<T> - Pure state (roots + selection + expansion)
 *   3. BoundTreeController<State, Action, T> - View binding (subscribes to
 *      store and auto-updates an OutlineViewImpl)
 *
 * Example usage:
 *
 *   // Build tree data:
 *   TreeNode<NavItem> root;
 *   root.value = NavItem{"controls", "Controls"};
 *   root.children.push_back(TreeNode<NavItem>{NavItem{"button", "Button"}, {}});
 *
 *   // In state:
 *   TreeControllerState<NavItem> navTree;
 *
 *   // In reducer:
 *   state.navTree.roots = buildTree();
 *   state.navTree.toggle(id);
 *
 *   // One-time wiring:
 *   auto controller = std::make_unique<BoundTreeController<AppState, AppAction, NavItem>>(
 *       store, outlineView,
 *       [](const AppState& s) -> auto& { return s.navTree; },
 *       [](const NavItem& n) { return n.title; },
 *       [](const std::string& id) -> AppAction { return SelectItem{id}; },
 *       [](const std::string& id) -> AppAction { return ToggleExpand{id}; });
 */

#pragma once

#include "OutlineView.h"
#include "../ComposableArchitecture/ComposableArchitecture.h"

#include <functional>
#include <memory>
#include <string>
#include <vector>
#include <optional>
#include <algorithm>

namespace ClassicUI {

// ============================================================================
// TreeNode - Wraps an element with children
// ============================================================================

template<typename T>
struct TreeNode {
  T value;
  std::vector<TreeNode<T>> children;

  TreeNode() = default;
  TreeNode(T val, std::vector<TreeNode<T>> ch = {})
    : value(std::move(val)), children(std::move(ch)) {}

  bool hasChildren() const { return !children.empty(); }

  bool operator==(const TreeNode& other) const {
    return value == other.value && children == other.children;
  }
  bool operator!=(const TreeNode& other) const {
    return !(*this == other);
  }
};

// ============================================================================
// TreeControllerState - Pure state, reducer-friendly
// ============================================================================

template<typename T>
struct TreeControllerState {
  std::vector<TreeNode<T>> roots;
  std::optional<std::string> selectedId;
  std::vector<std::string> expandedIds;

  void expand(const std::string& id) {
    if (!isExpanded(id)) {
      expandedIds.push_back(id);
    }
  }

  void collapse(const std::string& id) {
    auto it = std::find(expandedIds.begin(), expandedIds.end(), id);
    if (it != expandedIds.end()) {
      expandedIds.erase(it);
    }
  }

  void toggle(const std::string& id) {
    if (isExpanded(id)) {
      collapse(id);
    } else {
      expand(id);
    }
  }

  bool isExpanded(const std::string& id) const {
    return std::find(expandedIds.begin(), expandedIds.end(), id)
      != expandedIds.end();
  }

  bool operator==(const TreeControllerState& other) const {
    return roots == other.roots
      && selectedId == other.selectedId
      && expandedIds == other.expandedIds;
  }
  bool operator!=(const TreeControllerState& other) const {
    return !(*this == other);
  }
};

// ============================================================================
// BoundTreeController - Subscribes to store, updates OutlineViewImpl
// ============================================================================

template<typename State, typename Action, typename T>
class BoundTreeController {
public:
  using StoreType = TCA::Store<State, Action>;
  using StateSelector = std::function<const TreeControllerState<T>&(const State&)>;
  using DisplaySelector = std::function<std::string(const T&)>;
  using SelectionAction = std::function<Action(const std::string&)>;
  using ExpandAction = std::function<Action(const std::string&)>;

  BoundTreeController(
    StoreType& store,
    std::shared_ptr<OutlineViewImpl> outlineView,
    StateSelector stateSelector,
    DisplaySelector displaySelector,
    SelectionAction selectionAction,
    ExpandAction expandAction)
    : mStore(store)
    , mOutlineView(std::move(outlineView))
    , mStateSelector(std::move(stateSelector))
    , mDisplaySelector(std::move(displaySelector))
    , mSelectionAction(std::move(selectionAction))
    , mExpandAction(std::move(expandAction))
  {
    // Populate from current state
    const auto& controllerState = mStateSelector(mStore.state());
    updateOutlineView(controllerState);

    // Subscribe for reactive updates
    mSubscriptionId = mStore.subscribe([this](const State& state) {
      const auto& controllerState = mStateSelector(state);
      updateOutlineView(controllerState);
    });

    // Route selection callback back to store
    mOutlineView->onSelection([this](const std::string& id) {
      mStore.send(mSelectionAction(id));
    });

    // Route expand/collapse callback back to store
    mOutlineView->onExpandToggle([this](const std::string& id) {
      mStore.send(mExpandAction(id));
    });
  }

  ~BoundTreeController() {
    mStore.unsubscribe(mSubscriptionId);
  }

  // Non-copyable
  BoundTreeController(const BoundTreeController&) = delete;
  BoundTreeController& operator=(const BoundTreeController&) = delete;

private:
  // Convert TreeNode<T> hierarchy to OutlineItem hierarchy
  std::vector<OutlineItem> buildOutlineItems(
    const std::vector<TreeNode<T>>& nodes)
  {
    std::vector<OutlineItem> items;
    items.reserve(nodes.size());
    for (const auto& node : nodes) {
      OutlineItem item;
      item.id = node.value.id;
      item.label = mDisplaySelector(node.value);
      if (node.hasChildren()) {
        item.children = buildOutlineItems(node.children);
      }
      items.push_back(std::move(item));
    }
    return items;
  }

  void updateOutlineView(const TreeControllerState<T>& controllerState) {
    auto outlineItems = buildOutlineItems(controllerState.roots);
    mOutlineView->setItems(outlineItems);
    mOutlineView->setExpandedIds(controllerState.expandedIds);
    if (controllerState.selectedId.has_value()) {
      mOutlineView->setSelectedId(*controllerState.selectedId);
    }
  }

  StoreType& mStore;
  std::shared_ptr<OutlineViewImpl> mOutlineView;
  StateSelector mStateSelector;
  DisplaySelector mDisplaySelector;
  SelectionAction mSelectionAction;
  ExpandAction mExpandAction;
  size_t mSubscriptionId;
};

} // namespace ClassicUI

/*
 * ArrayController.h - NSArrayController-inspired binding for flat lists
 *
 * Two parts:
 *   1. ArrayControllerState<T> - Pure state (lives in TCA state struct)
 *   2. BoundArrayController<State, Action, T> - View binding (subscribes to
 *      store and auto-updates a ListView)
 *
 * Example usage:
 *
 *   // In state:
 *   ArrayControllerState<RemindersList> listsController;
 *
 *   // In reducer:
 *   state.listsController.content.setItems(sortedLists);
 *   state.listsController.selectedId = selectedListId;
 *
 *   // One-time wiring:
 *   auto controller = std::make_unique<BoundArrayController<AppState, AppAction, RemindersList>>(
 *       store, listView,
 *       [](const AppState& s) -> auto& { return s.listsController; },
 *       [](const RemindersList& l) { return l.title; },
 *       [](const std::string& id) -> AppAction { return SelectList{id}; });
 */

#pragma once

#include "IdentifiedArray.h"
#include "ListView.h"
#include "../ComposableArchitecture/ComposableArchitecture.h"

#include <functional>
#include <memory>
#include <string>
#include <optional>

namespace ClassicUI {

// ============================================================================
// ArrayControllerState - Pure state, reducer-friendly
// ============================================================================

template<typename T>
struct ArrayControllerState {
  IdentifiedArray<T> content;
  std::optional<std::string> selectedId;

  const T* selectedElement() const {
    if (!selectedId.has_value()) return nullptr;
    return content[*selectedId];
  }

  bool operator==(const ArrayControllerState& other) const {
    return content == other.content && selectedId == other.selectedId;
  }
  bool operator!=(const ArrayControllerState& other) const {
    return !(*this == other);
  }
};

// ============================================================================
// BoundArrayController - Subscribes to store, updates ListView
// ============================================================================

template<typename State, typename Action, typename T>
class BoundArrayController {
public:
  using StoreType = TCA::Store<State, Action>;
  using StateSelector = std::function<const ArrayControllerState<T>&(const State&)>;
  using DisplaySelector = std::function<std::string(const T&)>;
  using SelectionAction = std::function<Action(const std::string&)>;

  BoundArrayController(
    StoreType& store,
    std::shared_ptr<ListViewImpl> listView,
    StateSelector stateSelector,
    DisplaySelector displaySelector,
    SelectionAction selectionAction)
    : mStore(store)
    , mListView(std::move(listView))
    , mStateSelector(std::move(stateSelector))
    , mDisplaySelector(std::move(displaySelector))
    , mSelectionAction(std::move(selectionAction))
  {
    // Populate from current state
    updateListView(mStateSelector(mStore.state()));

    // Subscribe for reactive updates
    ListViewImpl* rawList = mListView.get();
    mSubscriptionId = mStore.subscribe([this, rawList](const State& state) {
      const auto& controllerState = mStateSelector(state);
      updateListView(controllerState);
    });

    // Route selection callback back to store
    mListView->onSelection([this](int index, const std::string&) {
      const auto& controllerState = mStateSelector(mStore.state());
      if (index >= 0 && static_cast<size_t>(index) < controllerState.content.count()) {
        const auto& item = controllerState.content.at(index);
        mStore.send(mSelectionAction(item.id));
      }
    });
  }

  ~BoundArrayController() {
    mStore.unsubscribe(mSubscriptionId);
  }

  // Non-copyable
  BoundArrayController(const BoundArrayController&) = delete;
  BoundArrayController& operator=(const BoundArrayController&) = delete;

private:
  void updateListView(const ArrayControllerState<T>& controllerState) {
    // Build display strings from content
    std::vector<std::string> displayItems;
    displayItems.reserve(controllerState.content.count());
    for (const auto& item : controllerState.content) {
      displayItems.push_back(mDisplaySelector(item));
    }

    mListView->setItems(displayItems);

    // Update selection
    if (controllerState.selectedId.has_value()) {
      size_t idx = controllerState.content.indexOf(*controllerState.selectedId);
      if (idx != SIZE_MAX) {
        mListView->setSelectedIndex(static_cast<int>(idx));
      }
    }
  }

  StoreType& mStore;
  std::shared_ptr<ListViewImpl> mListView;
  StateSelector mStateSelector;
  DisplaySelector mDisplaySelector;
  SelectionAction mSelectionAction;
  size_t mSubscriptionId;
};

} // namespace ClassicUI

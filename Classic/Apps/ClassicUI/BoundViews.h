/*
 * BoundViews.h - Views that automatically bind to TCA state
 *
 * These views subscribe to state changes and automatically call setNeedsRedraw()
 * when their bound values change, enabling selective redraw without full rebuilds.
 *
 * Example usage:
 *
 *   // BoundText - updates when selector value changes
 *   auto label = BoundText(store, [](const AppState& s) {
 *       return s.buttonPressed ? "Pressed!" : "Ready";
 *   });
 *
 *   // BoundView - generic binding for any view property
 *   auto text = Text("");
 *   BindView(store, text,
 *       [](const AppState& s) { return s.userName; },
 *       [](ViewPtr v, const std::string& name) {
 *           static_cast<TextView*>(v.get())->setText(name);
 *       });
 */

#pragma once

#include "ClassicUI.h"
#include "ListView.h"
#include "TextEditor.h"
#include "../ComposableArchitecture/ComposableArchitecture.h"
#include <memory>
#include <functional>

namespace ClassicUI {

// ============================================================================
// BoundTextView - Text view that automatically updates from state
// ============================================================================

template<typename State, typename Action>
class BoundTextView : public TextView {
public:
    using StoreType = TCA::Store<State, Action>;
    using Selector = std::function<std::string(const State&)>;

    BoundTextView(StoreType& store, Selector selector)
        : TextView(selector(store.state()))
        , mStore(store)
        , mSelector(std::move(selector))
        , mCurrentValue(this->getText())
    {
        // Subscribe to store changes
        mSubscriptionId = mStore.subscribe([this](const State& state) {
            std::string newValue = mSelector(state);
            if (newValue != mCurrentValue) {
                mCurrentValue = newValue;
                // Use setTextContent to avoid triggering layout recalculation.
                // BoundTextView's size is fixed; only the displayed text changes.
                setTextContent(mCurrentValue);
                setNeedsRedraw();
            }
        });
    }

    ~BoundTextView() override {
        mStore.unsubscribe(mSubscriptionId);
    }

    // Non-copyable
    BoundTextView(const BoundTextView&) = delete;
    BoundTextView& operator=(const BoundTextView&) = delete;

    const char* viewTypeName() const override { return "BoundText"; }

private:
    StoreType& mStore;
    Selector mSelector;
    std::string mCurrentValue;
    size_t mSubscriptionId;
};

// Factory function for BoundText
template<typename State, typename Action, typename Selector>
inline std::shared_ptr<BoundTextView<State, Action>> BoundText(
    TCA::Store<State, Action>& store,
    Selector selector)
{
    return std::make_shared<BoundTextView<State, Action>>(
        store,
        std::function<std::string(const State&)>(std::move(selector))
    );
}

// ============================================================================
// ViewBinding - Manages a binding between a view and state slice
// ============================================================================
//
// For views that need more complex binding (not just text), use ViewBinding
// to set up automatic updates.

template<typename State, typename Action, typename Value>
class ViewBinding {
public:
    using StoreType = TCA::Store<State, Action>;
    using Selector = std::function<Value(const State&)>;
    using Updater = std::function<void(ViewPtr, const Value&)>;

    ViewBinding(StoreType& store, ViewPtr view, Selector selector, Updater updater)
        : mStore(store)
        , mView(view)
        , mSelector(std::move(selector))
        , mUpdater(std::move(updater))
        , mCurrentValue(mSelector(store.state()))
    {
        // Apply initial value
        mUpdater(mView, mCurrentValue);

        // Subscribe to changes
        mSubscriptionId = mStore.subscribe([this](const State& state) {
            Value newValue = mSelector(state);
            if (!(newValue == mCurrentValue)) {
                mCurrentValue = newValue;
                mUpdater(mView, mCurrentValue);
                if (mView) {
                    mView->setNeedsRedraw();
                }
            }
        });
    }

    ~ViewBinding() {
        mStore.unsubscribe(mSubscriptionId);
    }

    // Non-copyable
    ViewBinding(const ViewBinding&) = delete;
    ViewBinding& operator=(const ViewBinding&) = delete;

    // Move constructor
    ViewBinding(ViewBinding&& other) noexcept
        : mStore(other.mStore)
        , mView(std::move(other.mView))
        , mSelector(std::move(other.mSelector))
        , mUpdater(std::move(other.mUpdater))
        , mCurrentValue(std::move(other.mCurrentValue))
        , mSubscriptionId(other.mSubscriptionId)
    {
        other.mSubscriptionId = SIZE_MAX;
    }

    const Value& value() const { return mCurrentValue; }

private:
    StoreType& mStore;
    ViewPtr mView;
    Selector mSelector;
    Updater mUpdater;
    Value mCurrentValue;
    size_t mSubscriptionId;
};

// ============================================================================
// BindingRegistry - Manages multiple bindings for a view hierarchy
// ============================================================================
//
// Use this to keep bindings alive for the lifetime of a view hierarchy.
// Bindings are automatically cleaned up when the registry is destroyed.

template<typename State, typename Action>
class BindingRegistry {
public:
    using StoreType = TCA::Store<State, Action>;

    explicit BindingRegistry(StoreType& store) : mStore(store) {}

    // Bind a text view to a string selector
    void bindText(std::shared_ptr<TextView> text,
                  std::function<std::string(const State&)> selector) {
        auto binding = std::make_unique<ViewBinding<State, Action, std::string>>(
            mStore, text, std::move(selector),
            [](ViewPtr v, const std::string& value) {
                static_cast<TextView*>(v.get())->setText(value);
            }
        );
        mBindings.push_back(std::move(binding));
    }

    // Bind a view visibility to a bool selector
    void bindVisibility(ViewPtr view,
                        std::function<bool(const State&)> selector) {
        auto binding = std::make_unique<ViewBinding<State, Action, bool>>(
            mStore, view, std::move(selector),
            [](ViewPtr v, const bool& visible) {
                // For now, we use flex display to hide/show
                // TODO: Add a proper visibility property to View
                if (visible) {
                    YGNodeStyleSetDisplay(v->yogaNode(), YGDisplayFlex);
                } else {
                    YGNodeStyleSetDisplay(v->yogaNode(), YGDisplayNone);
                }
                v->setNeedsLayout();
            }
        );
        mBindings.push_back(std::move(binding));
    }

    // Generic bind with custom updater
    template<typename Value>
    void bind(ViewPtr view,
              std::function<Value(const State&)> selector,
              std::function<void(ViewPtr, const Value&)> updater) {
        auto binding = std::make_unique<ViewBinding<State, Action, Value>>(
            mStore, view, std::move(selector), std::move(updater)
        );
        mBindings.push_back(std::move(binding));
    }

private:
    StoreType& mStore;
    // Type-erased storage for bindings of different types
    struct BindingBase {
        virtual ~BindingBase() = default;
    };
    template<typename V>
    struct TypedBinding : BindingBase {
        std::unique_ptr<ViewBinding<State, Action, V>> binding;
        TypedBinding(std::unique_ptr<ViewBinding<State, Action, V>> b)
            : binding(std::move(b)) {}
    };
    std::vector<std::unique_ptr<BindingBase>> mBindings;
};

// Factory for BindingRegistry
template<typename State, typename Action>
inline std::shared_ptr<BindingRegistry<State, Action>> MakeBindingRegistry(
    TCA::Store<State, Action>& store)
{
    return std::make_shared<BindingRegistry<State, Action>>(store);
}

// ============================================================================
// MakeBoundListViewWithImagesAndSelection
// ============================================================================
//
// Creates a ListView that binds to a collection in state, with images and selection tracking.
//
// Template parameters:
//   State - The application state type
//   Action - The application action type
//   Item - The item type in the collection
//
// Parameters:
//   store - Reference to the TCA store
//   collectionSelector - Function to extract the collection from state
//   displaySelector - Function to extract display text from an item
//   imageURLSelector - Function to extract image URL from an item
//   onSelect - Callback when an item is selected
//   itemIdSelector - Function to extract unique ID from an item
//   selectedIdSelector - Function to get currently selected ID from state

template<typename State, typename Action, typename Item>
inline std::shared_ptr<ListViewImpl> MakeBoundListViewWithImagesAndSelection(
    TCA::Store<State, Action>& store,
    std::function<std::vector<Item>(const State&)> collectionSelector,
    std::function<std::string(const Item&)> displaySelector,
    std::function<std::string(const Item&)> imageURLSelector,
    std::function<void(const Item&)> onSelect,
    std::function<std::string(const Item&)> itemIdSelector,
    std::function<std::string(const State&)> selectedIdSelector)
{
    auto listView = ListView();

    // Get initial items and populate list
    const auto& items = collectionSelector(store.state());
    std::vector<std::string> displayItems;
    std::vector<std::string> imageURLs;
    for (const auto& item : items) {
        displayItems.push_back(displaySelector(item));
        imageURLs.push_back(imageURLSelector(item));
    }
    listView->setItems(displayItems, imageURLs);

    // Set initial selection
    std::string selectedId = selectedIdSelector(store.state());
    if (!selectedId.empty()) {
        for (size_t i = 0; i < items.size(); ++i) {
            if (itemIdSelector(items[i]) == selectedId) {
                listView->setSelectedIndex(static_cast<int>(i));
                break;
            }
        }
    }

    // Set up selection callback
    // Capture copies of selectors since lambdas outlive this function
    auto collSel = collectionSelector;
    auto idSel = itemIdSelector;
    listView->onSelection([&store, collSel, idSel, onSelect](int index, const std::string&) {
        const auto& currentItems = collSel(store.state());
        if (index >= 0 && static_cast<size_t>(index) < currentItems.size()) {
            onSelect(currentItems[index]);
        }
    });

    return listView;
}

// ============================================================================
// MakeBoundTextEditor
// ============================================================================
//
// Creates a TextEditorView that binds to text in state and sends actions on changes.
//
// Template parameters:
//   State - The application state type
//   Action - The application action type
//
// Parameters:
//   store - Reference to the TCA store
//   textSelector - Function to extract text from state
//   onChangeAction - Function to create action when text changes
//   onPasteAction - Function to create action when text is pasted

template<typename State, typename Action>
inline std::shared_ptr<TextEditorView> MakeBoundTextEditor(
    TCA::Store<State, Action>& store,
    std::function<std::string(const State&)> textSelector,
    std::function<Action(const std::string&)> onChangeAction,
    std::function<Action(const std::string&)> onPasteAction)
{
    auto editor = TextEditor(textSelector(store.state()));

    // Set up change callback
    editor->onTextChange([&store, onChangeAction](const std::string& newText) {
        store.send(onChangeAction(newText));
    });

    // Set up paste callback
    editor->onPaste([&store, onPasteAction](const std::string& pastedText) {
        store.send(onPasteAction(pastedText));
    });

    return editor;
}

} // namespace ClassicUI

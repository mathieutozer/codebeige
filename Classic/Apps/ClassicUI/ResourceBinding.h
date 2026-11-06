/*
 * ResourceBinding.h - Wire resource-loaded views to TCA state
 *
 * After loading a view tree from a CUIv resource, use ResourceBindingContext
 * to connect views (identified by bindingId/actionId) to a TCA store.
 *
 * Example usage:
 *
 *   auto view = LoadViewFromResource(128);
 *
 *   ResourceBindingContext<AppState, AppAction> ctx(store);
 *   ctx.bindText("counterDisplay", [](const AppState& s) {
 *       char buf[32]; sprintf(buf, "Count: %d", s.count);
 *       return std::string(buf);
 *   });
 *   ctx.onAction("increment", [&store]() {
 *       store.send(Increment{});
 *   });
 *   ctx.wire(view);
 */

#pragma once

#include "ClassicUI.h"
#include "Text.h"
#include "TextField.h"
#include "Button.h"
#include "Checkbox.h"
#include "../ComposableArchitecture/ComposableArchitecture.h"

#include <functional>
#include <map>
#include <string>
#include <vector>

namespace ClassicUI {

template<typename State, typename Action>
class ResourceBindingContext {
public:
  using StoreType = TCA::Store<State, Action>;
  using TextSelector = std::function<std::string(const State&)>;
  using BoolSelector = std::function<bool(const State&)>;

  explicit ResourceBindingContext(StoreType& store)
    : mStore(store)
  {}

  ~ResourceBindingContext() {
    // Unsubscribe all store subscriptions
    for (size_t id : mSubscriptionIds) {
      mStore.unsubscribe(id);
    }
  }

  // Non-copyable
  ResourceBindingContext(const ResourceBindingContext&) = delete;
  ResourceBindingContext& operator=(const ResourceBindingContext&) = delete;

  // ========================================================================
  // Registration API (call before wire())
  // ========================================================================

  /// Bind a text view to a string selector. The view's text updates
  /// automatically when the selected value changes.
  void bindText(const std::string& bindingId, TextSelector selector) {
    mTextBindings[bindingId] = std::move(selector);
  }

  /// Bind a checkbox to a boolean selector. The checkbox's checked state
  /// updates automatically when the selected value changes.
  void bindBoolean(const std::string& bindingId, BoolSelector selector) {
    mBoolBindings[bindingId] = std::move(selector);
  }

  /// Bind a view's visibility to a boolean selector.
  void bindVisibility(const std::string& bindingId, BoolSelector selector) {
    mVisibilityBindings[bindingId] = std::move(selector);
  }

  /// Register an action handler for buttons/menu items.
  void onAction(const std::string& actionId, ActionCallback handler) {
    mActionHandlers[actionId] = std::move(handler);
  }

  /// Register a text change handler for text fields.
  void onTextChange(
    const std::string& bindingId,
    std::function<void(const std::string&)> handler)
  {
    mTextChangeHandlers[bindingId] = std::move(handler);
  }

  /// Register a text submit handler for text fields (Return key).
  void onTextSubmit(
    const std::string& bindingId,
    std::function<void(const std::string&)> handler)
  {
    mTextSubmitHandlers[bindingId] = std::move(handler);
  }

  /// Register a checkbox change handler.
  void onCheckboxChange(
    const std::string& bindingId,
    std::function<void(bool)> handler)
  {
    mCheckboxChangeHandlers[bindingId] = std::move(handler);
  }

  // ========================================================================
  // Wiring (call after all registrations)
  // ========================================================================

  /// Walk the view tree and connect all bindings/actions.
  void wire(ViewPtr root) {
    if (root) {
      wireView(root);
    }
  }

private:
  StoreType& mStore;

  // Registration maps
  std::map<std::string, TextSelector> mTextBindings;
  std::map<std::string, BoolSelector> mBoolBindings;
  std::map<std::string, BoolSelector> mVisibilityBindings;
  std::map<std::string, ActionCallback> mActionHandlers;
  std::map<std::string, std::function<void(const std::string&)>>
    mTextChangeHandlers;
  std::map<std::string, std::function<void(const std::string&)>>
    mTextSubmitHandlers;
  std::map<std::string, std::function<void(bool)>> mCheckboxChangeHandlers;

  // Owned subscription IDs (for cleanup)
  std::vector<size_t> mSubscriptionIds;

  void wireView(ViewPtr view) {
    const std::string& bid = view->bindingId();
    const std::string& aid = view->actionId();

    // Wire action handlers (buttons)
    if (!aid.empty()) {
      auto actionIt = mActionHandlers.find(aid);
      if (actionIt != mActionHandlers.end()) {
        wireAction(view, actionIt->second);
      }
    }

    // Wire text bindings (text views)
    if (!bid.empty()) {
      auto textIt = mTextBindings.find(bid);
      if (textIt != mTextBindings.end()) {
        wireTextBinding(view, textIt->second);
      }

      // Wire boolean bindings (checkboxes)
      auto boolIt = mBoolBindings.find(bid);
      if (boolIt != mBoolBindings.end()) {
        wireBoolBinding(view, boolIt->second);
      }

      // Wire visibility bindings
      auto visIt = mVisibilityBindings.find(bid);
      if (visIt != mVisibilityBindings.end()) {
        wireVisibilityBinding(view, visIt->second);
      }

      // Wire text field change handlers
      auto changeIt = mTextChangeHandlers.find(bid);
      if (changeIt != mTextChangeHandlers.end()) {
        wireTextChange(view, changeIt->second);
      }

      // Wire text field submit handlers
      auto submitIt = mTextSubmitHandlers.find(bid);
      if (submitIt != mTextSubmitHandlers.end()) {
        wireTextSubmit(view, submitIt->second);
      }

      // Wire checkbox change handlers
      auto cbChangeIt = mCheckboxChangeHandlers.find(bid);
      if (cbChangeIt != mCheckboxChangeHandlers.end()) {
        wireCheckboxChange(view, cbChangeIt->second);
      }
    }

    // Recurse into children
    for (const auto& child : view->children()) {
      wireView(child);
    }
  }

  // ========================================================================
  // Individual wiring methods
  // ========================================================================

  void wireAction(ViewPtr view, ActionCallback handler) {
    // Try as button
    auto* button = viewAs<ButtonView>(view.get(), "Button");
    if (button) {
      button->setAction(std::move(handler));
      return;
    }
    // Buttons are the primary action target; other view types could be
    // added here in the future (e.g. onClick for any view).
  }

  void wireTextBinding(ViewPtr view, TextSelector selector) {
    auto* textView = viewAs<TextView>(view.get(), "Text");
    if (!textView) return;

    // Apply initial value
    std::string initial = selector(mStore.state());
    textView->setTextContent(initial);

    // Subscribe for updates
    // Capture raw pointer - safe because subscription is unsubscribed
    // in our destructor, which must outlive the view tree.
    TextView* rawText = textView;
    std::string lastValue = std::move(initial);

    size_t subId = mStore.subscribe(
      [rawText, selector, lastValue](const State& state) mutable {
        std::string newValue = selector(state);
        if (newValue != lastValue) {
          lastValue = newValue;
          rawText->setTextContent(lastValue);
          rawText->setNeedsRedraw();
        }
      });
    mSubscriptionIds.push_back(subId);
  }

  void wireBoolBinding(ViewPtr view, BoolSelector selector) {
    auto* checkbox = viewAs<CheckboxView>(view.get(), "Checkbox");
    if (!checkbox) return;

    // Apply initial value
    checkbox->setChecked(selector(mStore.state()));

    // Subscribe for updates
    CheckboxView* rawCb = checkbox;
    bool lastValue = selector(mStore.state());

    size_t subId = mStore.subscribe(
      [rawCb, selector, lastValue](const State& state) mutable {
        bool newValue = selector(state);
        if (newValue != lastValue) {
          lastValue = newValue;
          rawCb->setChecked(lastValue);
          rawCb->setNeedsRedraw();
        }
      });
    mSubscriptionIds.push_back(subId);
  }

  void wireVisibilityBinding(ViewPtr view, BoolSelector selector) {
    // Apply initial value
    bool visible = selector(mStore.state());
    YGNodeStyleSetDisplay(
      view->yogaNode(), visible ? YGDisplayFlex : YGDisplayNone);

    // Subscribe for updates
    ViewPtr viewRef = view;  // Keep shared_ptr alive in closure
    bool lastValue = visible;

    size_t subId = mStore.subscribe(
      [viewRef, selector, lastValue](const State& state) mutable {
        bool newValue = selector(state);
        if (newValue != lastValue) {
          lastValue = newValue;
          YGNodeStyleSetDisplay(
            viewRef->yogaNode(),
            lastValue ? YGDisplayFlex : YGDisplayNone);
          viewRef->setNeedsLayout();
        }
      });
    mSubscriptionIds.push_back(subId);
  }

  void wireTextChange(
    ViewPtr view, std::function<void(const std::string&)> handler)
  {
    auto* textField = viewAs<TextFieldView>(view.get(), "TextField");
    if (textField) {
      textField->onChange(std::move(handler));
    }
  }

  void wireTextSubmit(
    ViewPtr view, std::function<void(const std::string&)> handler)
  {
    auto* textField = viewAs<TextFieldView>(view.get(), "TextField");
    if (textField) {
      textField->onSubmit(std::move(handler));
    }
  }

  void wireCheckboxChange(ViewPtr view, std::function<void(bool)> handler) {
    auto* checkbox = viewAs<CheckboxView>(view.get(), "Checkbox");
    if (checkbox) {
      checkbox->setOnChange(std::move(handler));
    }
  }
};

} // namespace ClassicUI

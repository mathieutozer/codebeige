/*
 * ComposableArchitecture - A TCA-inspired state management library for Classic Mac OS
 *
 * This library provides a simple implementation of The Composable Architecture
 * pattern from Point-Free, adapted for C++ on Classic Mac OS.
 *
 * Key concepts:
 *   - State: A struct containing all the state for a feature
 *   - Action: An enum/variant representing all possible actions
 *   - Reducer: A function that takes state and action, returns new state + effects
 *   - Store: Holds state, receives actions, runs reducer, notifies observers
 *   - Effect: Represents side effects (async work, etc.)
 *
 * Example usage:
 *
 *   // Define state
 *   struct CounterState {
 *       int count = 0;
 *   };
 *
 *   // Define actions
 *   enum class CounterAction {
 *       Increment,
 *       Decrement
 *   };
 *
 *   // Define reducer
 *   auto counterReducer = [](CounterState& state, CounterAction action) -> Effect<CounterAction> {
 *       switch (action) {
 *           case CounterAction::Increment:
 *               state.count++;
 *               break;
 *           case CounterAction::Decrement:
 *               state.count--;
 *               break;
 *       }
 *       return Effect<CounterAction>::none();
 *   };
 *
 *   // Create store
 *   Store<CounterState, CounterAction> store(CounterState{}, counterReducer);
 *
 *   // Send actions
 *   store.send(CounterAction::Increment);
 *
 *   // Observe state changes
 *   store.subscribe([](const CounterState& state) {
 *       // Update UI
 *   });
 */

#pragma once

#include <functional>
#include <vector>
#include <memory>
#include <variant>
#include <map>
#include <cstdio>
#include <optional>
#include <type_traits>

#include "SerialDebug.h"

namespace TCA {

// ============================================================================
// Type Traits for Variant Handling
// ============================================================================

// Check if type T is one of the alternatives in variant V
template<typename T, typename Variant>
struct is_variant_alternative : std::false_type {};

template<typename T, typename... Ts>
struct is_variant_alternative<T, std::variant<Ts...>>
    : std::disjunction<std::is_same<T, Ts>...> {};

template<typename T, typename Variant>
inline constexpr bool is_variant_alternative_v = is_variant_alternative<T, Variant>::value;

// ============================================================================
// Overload Helper - enables switch-like syntax with std::visit
// ============================================================================
//
// Usage:
//   std::visit(overload{
//       [](TypeA a) { ... },
//       [](TypeB b) { ... },
//       [](auto) { ... }  // catch-all
//   }, variant);

template<class... Ts> struct overload : Ts... { using Ts::operator()...; };
template<class... Ts> overload(Ts...) -> overload<Ts...>;

} // namespace TCA (temporarily close for macros)

// ============================================================================
// Reducer Macros - Clean switch-like syntax for reducers
// ============================================================================
//
// Usage:
//   Effect<MyAction> myReducer(MyState& state, MyAction action) {
//       REDUCE(MyAction, action)
//           ON(ActionA) {
//               state.value = act.newValue;
//               NONE;
//           },
//           ON(ActionB) {
//               return EFFECT(AnotherAction{});
//           },
//       REDUCE_END(action);
//   }

// Start a reducer - defines _Action type alias and begins std::visit with overload
#define REDUCE(ActionType, action_var) \
    using _Action = ActionType; \
    return std::visit(TCA::overload{

// Define a case handler - creates a lambda for specific action type
// The variable 'act' contains the action payload
#define ON(ActionType) \
    [&](ActionType act) -> TCA::Effect<_Action>

// Return no effect - use at end of ON block
#define NONE return TCA::Effect<_Action>::none()

// Return an effect that sends another action (variadic to handle commas in initializer)
#define EFFECT(...) return TCA::Effect<_Action>::send(__VA_ARGS__)

// End the reducer with default catch-all case
#define REDUCE_END(action_var) \
        [&](auto) -> TCA::Effect<_Action> { NONE; } \
    }, action_var)

// ============================================================================
// Parent Reducer Macros - For routing to child reducers
// ============================================================================

// Route a child action variant to its reducer (simple case, no coordination)
// Usage: ROUTE(Editor::EditorAction, state.editor, Editor::editorReducer),
#define ROUTE(ChildActionType, childState, childReducer) \
    [&](ChildActionType act) -> TCA::Effect<_Action> { \
        auto effect = childReducer(childState, act); \
        return wrapChildEffect<ChildActionType, _Action>(effect); \
    }

// Route with post-coordination code (runs after child reducer)
// Usage: ROUTE_WITH(Font::FontAction, state.font, Font::fontReducer, { save prefs; }),
#define ROUTE_WITH(ChildActionType, childState, childReducer, postCode) \
    [&](ChildActionType act) -> TCA::Effect<_Action> { \
        auto effect = childReducer(childState, act); \
        postCode \
        return wrapChildEffect<ChildActionType, _Action>(effect); \
    }

// Start a nested reduce for complex parent coordination
// Usage: ROUTE_NESTED(DocumentSelection::DocumentSelectionAction)
#define ROUTE_NESTED(ChildActionType) \
    [&](ChildActionType childVariant) -> TCA::Effect<_Action> { \
        using _ChildAction = ChildActionType; \
        return std::visit([&](auto&& act) -> TCA::Effect<_Action> { \
            using _T = std::decay_t<decltype(act)>;

// Call child reducer inside ROUTE_NESTED
#define CHILD_REDUCE(childState, childReducer) \
            _ChildAction childAction = act; \
            auto _childEffect = childReducer(childState, childAction);

// Return wrapped child effect (use at end of ROUTE_NESTED)
#define ROUTE_RETURN \
            return wrapChildEffect<_ChildAction, _Action>(_childEffect);

// End nested route
#define ROUTE_NESTED_END \
        }, childVariant); \
    }

// Intercept specific action type within ROUTE_NESTED
// Usage: INTERCEPT(SelectDocument) { ... }
#define INTERCEPT(ActionType) \
    if constexpr (std::is_same_v<_T, ActionType>)

namespace TCA { // reopen namespace

// Forward declarations
template<typename ParentState, typename ParentAction, typename ChildState, typename ChildAction>
class ScopedStore;

// ============================================================================
// Effect - Represents side effects that can produce actions
// ============================================================================

template<typename Action>
class Effect {
public:
    using Runner = std::function<void(std::function<void(Action)>)>;

    // No effect
    static Effect none() {
        return Effect();
    }

    // Effect that immediately sends an action
    static Effect send(Action action) {
        Effect e;
        e.mRunner = [action](std::function<void(Action)> send) {
            send(action);
        };
        return e;
    }

    // Effect with custom runner (for async operations)
    static Effect run(Runner runner) {
        Effect e;
        e.mRunner = std::move(runner);
        return e;
    }

    // Combine multiple effects
    static Effect merge(std::vector<Effect> effects) {
        Effect e;
        e.mRunner = [effects = std::move(effects)](std::function<void(Action)> send) {
            for (const auto& effect : effects) {
                if (effect.mRunner) {
                    effect.mRunner(send);
                }
            }
        };
        return e;
    }

    // Execute the effect
    void execute(std::function<void(Action)> send) const {
        if (mRunner) {
            mRunner(send);
        }
    }

    bool hasEffect() const { return mRunner != nullptr; }

private:
    Effect() = default;
    Runner mRunner;
};

// ============================================================================
// Reducer - Function that transforms state based on actions
// ============================================================================

template<typename State, typename Action>
using Reducer = std::function<Effect<Action>(State&, Action)>;

// ============================================================================
// scope - Automatic routing of child actions to child reducers
// ============================================================================
//
// Routes actions belonging to a child feature automatically, without needing
// to list each child action type explicitly. Uses is_variant_alternative_v
// to detect at compile time whether an action type belongs to the child.
//
// Usage:
//   Effect<AppAction> appReducer(AppState& state, AppAction action) {
//       // Routes ALL editor actions automatically
//       if (auto e = scope<Editor::EditorAction>(state, &AppState::editor,
//                                                 Editor::editorReducer, action)) {
//           return *e;
//       }
//       // Handle local actions...
//   }
//
// Returns std::optional - nullopt if action doesn't belong to child feature.

template<typename ChildAction, typename ParentState, typename ParentAction,
         typename ChildState, typename ChildReducer>
std::optional<Effect<ParentAction>> scope(
    ParentState& state,
    ChildState ParentState::* statePtr,
    ChildReducer childReducer,
    const ParentAction& action)
{
    return std::visit([&](auto&& act) -> std::optional<Effect<ParentAction>> {
        using T = std::decay_t<decltype(act)>;

        if constexpr (is_variant_alternative_v<T, ChildAction>) {
            // This action type belongs to the child - route to child reducer
            ChildAction childAction = act;
            auto effect = childReducer(state.*statePtr, childAction);

            if (!effect.hasEffect()) {
                return Effect<ParentAction>::none();
            }

            // Wrap child effect to parent effect
            return Effect<ParentAction>::run(
                [effect](std::function<void(ParentAction)> send) {
                    effect.execute([&send](ChildAction ca) {
                        // Convert child action back to parent (works because
                        // child action types are in parent variant)
                        std::visit([&send](auto&& a) { send(a); }, ca);
                    });
                }
            );
        }

        return std::nullopt;  // Not a child action
    }, action);
}

// ============================================================================
// reduceChildren - Efficient multi-child routing in a SINGLE visitor
// ============================================================================
//
// Instead of multiple scope() calls (each generating a separate visitor),
// this macro-based approach generates ONE visitor that checks all children.
// Critical for 68k where multiple scope() instantiations cause crashes.
//
// Usage in your reducer:
//
//   Effect<AppAction> appReducer(AppState& state, AppAction action) {
//       // Single visitor handles ALL child routing
//       return std::visit([&state](auto&& act) -> Effect<AppAction> {
//           using T = std::decay_t<decltype(act)>;
//
//           // Use ROUTE_CHILD macro for each child feature
//           ROUTE_CHILD(T, Editor::EditorAction, state.editor, Editor::editorReducer, AppAction)
//           ROUTE_CHILD(T, Update::UpdateAction, state.update, Update::updateReducer, AppAction)
//           ROUTE_CHILD(T, Font::FontAction, state.font, Font::fontReducer, AppAction)
//
//           // Local actions follow...
//           if constexpr (std::is_same_v<T, SelectDocument>) { ... }
//
//       }, action);
//   }

// Helper to wrap child effect to parent effect
template<typename ChildAction, typename ParentAction>
Effect<ParentAction> wrapChildEffect(const Effect<ChildAction>& effect) {
    if (!effect.hasEffect()) {
        return Effect<ParentAction>::none();
    }
    return Effect<ParentAction>::run(
        [effect](std::function<void(ParentAction)> send) {
            effect.execute([&send](ChildAction ca) {
                std::visit([&send](auto&& a) { send(a); }, ca);
            });
        }
    );
}

// Macro to route to a child feature within a single visitor
// T = the action type being visited
// ChildActionType = the child's action variant type
// childState = expression for child state (e.g., state.editor)
// childReducer = the child's reducer function
// ParentAction = the parent action type (for effect wrapping)
#define ROUTE_CHILD(T, ChildActionType, childState, childReducer, ParentAction) \
    if constexpr (TCA::is_variant_alternative_v<T, ChildActionType>) { \
        ChildActionType childAction = act; \
        auto effect = childReducer(childState, childAction); \
        return TCA::wrapChildEffect<ChildActionType, ParentAction>(effect); \
    }

// ============================================================================
// Store - Holds state, processes actions, notifies subscribers
// ============================================================================

template<typename State, typename Action>
class Store {
public:
    using StateObserver = std::function<void(const State&)>;
    using ReducerType = Reducer<State, Action>;

    static void bootLog(const char* msg) {
#ifndef RELEASE_BUILD
        FILE* f = std::fopen("Unix:boot.log", "a");
        if (!f) f = std::fopen(":boot.log", "a");
        if (!f) f = std::fopen("boot.log", "a");
        if (f) {
            std::fprintf(f, "%s\n", msg);
            std::fclose(f);
        }
#else
        (void)msg;
#endif
    }

    Store(State initialState, ReducerType reducer)
        : mState(std::move(initialState))
        , mReducer(std::move(reducer))
    {
        bootLog("store: ctor enter");
        bootLog("store: ctor - state moved");
        bootLog("store: ctor - reducer moved");
        DEBUG_ENTER();
        DEBUG_LOG("Store::Store - ctor begin");
        DEBUG_LOG_PTR("Store::Store - this", this);
        DEBUG_LOG_HEX("Store::Store - subscriber count", static_cast<unsigned long>(mSubscribers.size()));
        bootLog("store: ctor exit");
        DEBUG_EXIT();
    }

    // Get current state (read-only)
    const State& state() const { return mState; }

    // Send an action to the store
    void send(Action action) {
        bootLog("store: send enter");
        DEBUG_ENTER();
        DEBUG_LOG("Store::send - dispatch");
        DEBUG_LOG_HEX("Store::send - subscribers", static_cast<unsigned long>(mSubscribers.size()));
        // Run reducer to get new state and effects
        Effect<Action> effect = mReducer(mState, action);

        // Notify all subscribers of state change
        notifySubscribers();

        // Execute any effects
        if (effect.hasEffect()) {
            effect.execute([this](Action a) {
                this->send(a);
            });
        }
        DEBUG_EXIT();
    }

    // Subscribe to state changes
    // Returns an ID that can be used to unsubscribe
    size_t subscribe(StateObserver observer) {
        size_t id = mNextSubscriberId++;
        mSubscribers.push_back({id, std::move(observer)});
        return id;
    }

    // Unsubscribe from state changes
    void unsubscribe(size_t id) {
        mSubscribers.erase(
            std::remove_if(mSubscribers.begin(), mSubscribers.end(),
                [id](const Subscriber& s) { return s.id == id; }),
            mSubscribers.end()
        );
    }

    // Directly access state for binding (use with care)
    State& mutableState() { return mState; }

    // Create a scoped store for a child feature
    // This is the store.scope(state:action:) pattern from Swift TCA
    template<typename ChildState, typename ChildAction>
    ScopedStore<State, Action, ChildState, ChildAction> scope(
        std::function<ChildState&(State&)> stateGetter,
        std::function<Action(ChildAction)> actionWrapper)
    {
        return ScopedStore<State, Action, ChildState, ChildAction>(
            *this, std::move(stateGetter), std::move(actionWrapper)
        );
    }

private:
    void notifySubscribers() {
        for (const auto& subscriber : mSubscribers) {
            subscriber.observer(mState);
        }
    }

    struct Subscriber {
        size_t id;
        StateObserver observer;
    };

    State mState;
    ReducerType mReducer;
    std::vector<Subscriber> mSubscribers;
    size_t mNextSubscriberId = 0;
};

// ============================================================================
// ViewStore - A lightweight view into a Store for UI binding
// ============================================================================

template<typename State, typename Action>
class ViewStore {
public:
    explicit ViewStore(Store<State, Action>& store)
        : mStore(store)
    {}

    const State& state() const { return mStore.state(); }

    void send(Action action) { mStore.send(action); }

    // Convenience accessors
    template<typename T>
    T get(T State::*member) const {
        return mStore.state().*member;
    }

private:
    Store<State, Action>& mStore;
};

// ============================================================================
// Binding - Observes a slice of state and notifies when it changes
// ============================================================================

template<typename State, typename Action, typename Value>
class Binding {
public:
    using Selector = std::function<Value(const State&)>;
    using ChangeCallback = std::function<void(const Value&)>;

    Binding(Store<State, Action>& store, Selector selector, ChangeCallback onChange)
        : mStore(store)
        , mSelector(std::move(selector))
        , mOnChange(std::move(onChange))
        , mCurrentValue(mSelector(store.state()))
    {
        // Subscribe to store and filter to only our slice
        mSubscriptionId = mStore.subscribe([this](const State& state) {
            Value newValue = mSelector(state);
            if (!(newValue == mCurrentValue)) {  // Using == to allow custom types
                mCurrentValue = newValue;
                mOnChange(mCurrentValue);
            }
        });
    }

    ~Binding() {
        mStore.unsubscribe(mSubscriptionId);
    }

    // Get current value
    const Value& value() const { return mCurrentValue; }

    // Non-copyable, moveable
    Binding(const Binding&) = delete;
    Binding& operator=(const Binding&) = delete;
    Binding(Binding&& other) noexcept
        : mStore(other.mStore)
        , mSelector(std::move(other.mSelector))
        , mOnChange(std::move(other.mOnChange))
        , mCurrentValue(std::move(other.mCurrentValue))
        , mSubscriptionId(other.mSubscriptionId)
    {
        other.mSubscriptionId = SIZE_MAX;  // Prevent unsubscribe in moved-from object
    }

private:
    Store<State, Action>& mStore;
    Selector mSelector;
    ChangeCallback mOnChange;
    Value mCurrentValue;
    size_t mSubscriptionId;
};

// Helper to create a binding (type deduction)
template<typename State, typename Action, typename Selector>
auto makeBinding(Store<State, Action>& store, Selector selector,
                 std::function<void(const decltype(selector(std::declval<State>())))&> onChange) {
    using Value = decltype(selector(std::declval<State>()));
    return Binding<State, Action, Value>(store, selector, onChange);
}

// ============================================================================
// Scoped Store - For composing child features
// ============================================================================
//
// This enables the "store.scope(state:action:)" pattern from Swift TCA.
// A ScopedStore provides a view into a parent store, allowing child features
// to operate on a subset of state and actions without knowing about the parent.
//
// Key capabilities:
//   - Read child state from parent state
//   - Send child actions wrapped as parent actions
//   - Subscribe to child state changes only
//   - Works with BoundViews for automatic UI updates
//
// Example usage:
//
//   // Parent feature
//   struct AppState {
//       DownloadState download;  // Child state embedded
//       std::string title;
//   };
//
//   enum class AppAction {
//       Download(DownloadAction),  // Child actions wrapped
//       SetTitle
//   };
//
//   // Create scoped store for child
//   auto downloadStore = ScopedStore(
//       parentStore,
//       [](AppState& s) -> DownloadState& { return s.download; },
//       [](DownloadAction a) { return AppAction::Download(a); }
//   );
//
//   // Pass to child view - it only sees DownloadState/DownloadAction
//   DownloadButton(downloadStore);

template<typename ParentState, typename ParentAction, typename ChildState, typename ChildAction>
class ScopedStore {
public:
    using StateGetter = std::function<ChildState&(ParentState&)>;
    using ConstStateGetter = std::function<const ChildState&(const ParentState&)>;
    using ActionWrapper = std::function<ParentAction(ChildAction)>;
    using StateObserver = std::function<void(const ChildState&)>;

    ScopedStore(Store<ParentState, ParentAction>& parent,
                StateGetter stateGetter,
                ActionWrapper actionWrapper)
        : mParent(parent)
        , mStateGetter(std::move(stateGetter))
        , mActionWrapper(std::move(actionWrapper))
    {}

    // Read-only access to scoped state
    const ChildState& state() const {
        return mStateGetter(const_cast<ParentState&>(mParent.state()));
    }

    // Send child action (automatically wrapped to parent action)
    void send(ChildAction action) {
        mParent.send(mActionWrapper(action));
    }

    // Subscribe to scoped state changes
    // Only notifies when the child state portion changes
    size_t subscribe(StateObserver observer) {
        ChildState lastState = state();

        size_t parentId = mParent.subscribe([this, observer, lastState](const ParentState& parentState) mutable {
            const ChildState& newState = mStateGetter(const_cast<ParentState&>(parentState));
            // Only notify if child state actually changed
            // Note: requires ChildState to have operator==
            if (!(newState == lastState)) {
                lastState = newState;
                observer(newState);
            }
        });

        mSubscriptionMap[mNextLocalId] = parentId;
        return mNextLocalId++;
    }

    // Unsubscribe from scoped state changes
    void unsubscribe(size_t localId) {
        auto it = mSubscriptionMap.find(localId);
        if (it != mSubscriptionMap.end()) {
            mParent.unsubscribe(it->second);
            mSubscriptionMap.erase(it);
        }
    }

    // Access parent store (for advanced composition)
    Store<ParentState, ParentAction>& parent() { return mParent; }
    const Store<ParentState, ParentAction>& parent() const { return mParent; }

private:
    Store<ParentState, ParentAction>& mParent;
    StateGetter mStateGetter;
    ActionWrapper mActionWrapper;
    std::map<size_t, size_t> mSubscriptionMap;  // local ID -> parent subscription ID
    size_t mNextLocalId = 0;
};

// ============================================================================
// Scope - Reducer composition for child features
// ============================================================================
//
// This is the reducer-side counterpart to ScopedStore. It allows a parent
// reducer to delegate handling of child actions to a child reducer.
//
// The Scope function takes:
//   - A child reducer
//   - A function to extract child state from parent state
//   - A function to extract child action from parent action (returns optional)
//   - A function to wrap child actions back to parent actions (for effects)
//
// Example:
//
//   auto appReducer = Scope<AppState, AppAction, DownloadState, DownloadAction>(
//       downloadReducer,
//       [](AppState& s) -> DownloadState& { return s.download; },
//       [](AppAction a) -> std::optional<DownloadAction> {
//           if (auto* da = std::get_if<DownloadAction>(&a)) return *da;
//           return std::nullopt;
//       },
//       [](DownloadAction a) { return AppAction{a}; }
//   );

template<typename ParentState, typename ParentAction, typename ChildState, typename ChildAction>
class Scope {
public:
    using ChildReducer = Reducer<ChildState, ChildAction>;
    using StateGetter = std::function<ChildState&(ParentState&)>;
    using ActionExtractor = std::function<bool(const ParentAction&, ChildAction&)>;
    using ActionWrapper = std::function<ParentAction(ChildAction)>;

    Scope(ChildReducer childReducer,
          StateGetter stateGetter,
          ActionExtractor actionExtractor,
          ActionWrapper actionWrapper)
        : mChildReducer(std::move(childReducer))
        , mStateGetter(std::move(stateGetter))
        , mActionExtractor(std::move(actionExtractor))
        , mActionWrapper(std::move(actionWrapper))
    {}

    // Call operator makes this usable as a Reducer<ParentState, ParentAction>
    Effect<ParentAction> operator()(ParentState& state, ParentAction action) const {
        ChildAction childAction;
        if (!mActionExtractor(action, childAction)) {
            // This action is not for the child reducer
            return Effect<ParentAction>::none();
        }

        // Get child state and run child reducer
        ChildState& childState = mStateGetter(state);
        Effect<ChildAction> childEffect = mChildReducer(childState, childAction);

        // Transform child effect to parent effect
        if (!childEffect.hasEffect()) {
            return Effect<ParentAction>::none();
        }

        return Effect<ParentAction>::run(
            [childEffect, wrapper = mActionWrapper](std::function<void(ParentAction)> send) {
                childEffect.execute([&send, &wrapper](ChildAction a) {
                    send(wrapper(a));
                });
            }
        );
    }

    // Convert to Reducer function type
    Reducer<ParentState, ParentAction> reducer() const {
        return [this](ParentState& state, ParentAction action) {
            return (*this)(state, action);
        };
    }

private:
    ChildReducer mChildReducer;
    StateGetter mStateGetter;
    ActionExtractor mActionExtractor;
    ActionWrapper mActionWrapper;
};

// Helper function to create a Scope with type deduction
template<typename ParentState, typename ParentAction, typename ChildState, typename ChildAction>
Scope<ParentState, ParentAction, ChildState, ChildAction> makeScope(
    Reducer<ChildState, ChildAction> childReducer,
    std::function<ChildState&(ParentState&)> stateGetter,
    std::function<bool(const ParentAction&, ChildAction&)> actionExtractor,
    std::function<ParentAction(ChildAction)> actionWrapper)
{
    return Scope<ParentState, ParentAction, ChildState, ChildAction>(
        std::move(childReducer),
        std::move(stateGetter),
        std::move(actionExtractor),
        std::move(actionWrapper)
    );
}

// ============================================================================
// ForEach - Reducer composition for collections of child features
// ============================================================================
//
// Manages a collection of child features, each with its own state and the
// ability to receive actions. Uses an ID type to identify which child
// should receive each action.
//
// Example:
//
//   struct AppState {
//       std::vector<DownloadState> downloads;
//   };
//
//   // Action includes ID to target specific download
//   struct DownloadActionWithID {
//       std::string id;
//       DownloadAction action;
//   };
//
//   auto appReducer = ForEach<AppState, AppAction, DownloadState, DownloadAction, std::string>(
//       downloadReducer,
//       [](AppState& s) -> std::vector<DownloadState>& { return s.downloads; },
//       [](const DownloadState& s) { return s.id; },  // ID extractor
//       [](AppAction a) -> std::optional<std::pair<std::string, DownloadAction>> { ... },
//       [](std::string id, DownloadAction a) { return AppAction::Download{id, a}; }
//   );

template<typename ParentState, typename ParentAction,
         typename ChildState, typename ChildAction, typename ID>
class ForEach {
public:
    using ChildReducer = Reducer<ChildState, ChildAction>;
    using CollectionGetter = std::function<std::vector<ChildState>&(ParentState&)>;
    using IDExtractor = std::function<ID(const ChildState&)>;
    using ActionExtractor = std::function<bool(const ParentAction&, ID&, ChildAction&)>;
    using ActionWrapper = std::function<ParentAction(ID, ChildAction)>;

    ForEach(ChildReducer childReducer,
            CollectionGetter collectionGetter,
            IDExtractor idExtractor,
            ActionExtractor actionExtractor,
            ActionWrapper actionWrapper)
        : mChildReducer(std::move(childReducer))
        , mCollectionGetter(std::move(collectionGetter))
        , mIDExtractor(std::move(idExtractor))
        , mActionExtractor(std::move(actionExtractor))
        , mActionWrapper(std::move(actionWrapper))
    {}

    Effect<ParentAction> operator()(ParentState& state, ParentAction action) const {
        ID targetID;
        ChildAction childAction;

        if (!mActionExtractor(action, targetID, childAction)) {
            return Effect<ParentAction>::none();
        }

        // Find the child state with matching ID
        std::vector<ChildState>& collection = mCollectionGetter(state);
        for (auto& childState : collection) {
            if (mIDExtractor(childState) == targetID) {
                Effect<ChildAction> childEffect = mChildReducer(childState, childAction);

                if (!childEffect.hasEffect()) {
                    return Effect<ParentAction>::none();
                }

                // Wrap effect with the ID
                ID capturedID = targetID;
                return Effect<ParentAction>::run(
                    [childEffect, capturedID, wrapper = mActionWrapper](std::function<void(ParentAction)> send) {
                        childEffect.execute([&send, &capturedID, &wrapper](ChildAction a) {
                            send(wrapper(capturedID, a));
                        });
                    }
                );
            }
        }

        return Effect<ParentAction>::none();
    }

    Reducer<ParentState, ParentAction> reducer() const {
        return [this](ParentState& state, ParentAction action) {
            return (*this)(state, action);
        };
    }

private:
    ChildReducer mChildReducer;
    CollectionGetter mCollectionGetter;
    IDExtractor mIDExtractor;
    ActionExtractor mActionExtractor;
    ActionWrapper mActionWrapper;
};

// ============================================================================
// Helper: Combine reducers
// ============================================================================

template<typename State, typename Action>
Reducer<State, Action> combineReducers(std::vector<Reducer<State, Action>> reducers) {
    return [reducers = std::move(reducers)](State& state, Action action) -> Effect<Action> {
        std::vector<Effect<Action>> effects;
        for (const auto& reducer : reducers) {
            auto effect = reducer(state, action);
            if (effect.hasEffect()) {
                effects.push_back(std::move(effect));
            }
        }
        if (effects.empty()) {
            return Effect<Action>::none();
        }
        return Effect<Action>::merge(std::move(effects));
    };
}

} // namespace TCA

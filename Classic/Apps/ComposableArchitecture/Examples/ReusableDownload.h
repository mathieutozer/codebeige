/*
 * ReusableDownload.h - Example of reusable component composition in C++ TCA
 *
 * This example demonstrates the "Reusable Offline Downloads" pattern from
 * Point-Free's Swift Composable Architecture case studies, adapted for C++.
 *
 * Key concepts demonstrated:
 *   1. A reusable DownloadComponent that knows nothing about the parent feature
 *   2. Composing DownloadComponent into multiple parent features
 *   3. Store scoping to pass focused state/actions to child views
 *   4. Reducer composition using Scope
 *   5. Managing collections with ForEach
 *
 * The pattern allows you to build small, testable, reusable features that
 * can be composed into larger applications.
 */

#pragma once

#include "../ComposableArchitecture.h"
#include <string>
#include <variant>

namespace TCA {
namespace Examples {

// ============================================================================
// REUSABLE COMPONENT: DownloadComponent
// ============================================================================
// This component is completely self-contained. It doesn't know anything about
// cities, maps, or any other domain concepts. It just manages download state.

namespace Download {

// The possible states of a download
enum class Mode {
    NotDownloaded,
    Downloading,
    Downloaded
};

// State for a single download
struct State {
    std::string id;
    std::string url;
    Mode mode = Mode::NotDownloaded;
    float progress = 0.0f;  // 0.0 to 1.0

    bool operator==(const State& other) const {
        return id == other.id &&
               url == other.url &&
               mode == other.mode &&
               progress == other.progress;
    }
};

// Actions the download component can handle
struct Action {
    enum class Type {
        ButtonTapped,       // User tapped download/cancel/delete button
        DownloadProgress,   // Progress update from network
        DownloadCompleted,  // Download finished successfully
        DownloadFailed      // Download failed
    };

    Type type;
    float progress = 0.0f;  // For DownloadProgress

    static Action buttonTapped() { return {Type::ButtonTapped}; }
    static Action downloadProgress(float p) { return {Type::DownloadProgress, p}; }
    static Action downloadCompleted() { return {Type::DownloadCompleted}; }
    static Action downloadFailed() { return {Type::DownloadFailed}; }

    bool operator==(const Action& other) const {
        return type == other.type && progress == other.progress;
    }
};

// The reducer for the download component
inline Effect<Action> reducer(State& state, Action action) {
    switch (action.type) {
        case Action::Type::ButtonTapped:
            switch (state.mode) {
                case Mode::NotDownloaded:
                    // Start downloading
                    state.mode = Mode::Downloading;
                    state.progress = 0.0f;
                    // Return an effect to actually start the download
                    // In real code, this would make an HTTP request
                    return Effect<Action>::run([](auto send) {
                        // Simulate download progress
                        // In real Classic Mac code, you'd use MacTCP here
                        send(Action::downloadProgress(0.5f));
                    });

                case Mode::Downloading:
                    // Cancel the download
                    state.mode = Mode::NotDownloaded;
                    state.progress = 0.0f;
                    // Return effect to cancel the network request
                    return Effect<Action>::none();

                case Mode::Downloaded:
                    // Delete the downloaded file
                    state.mode = Mode::NotDownloaded;
                    state.progress = 0.0f;
                    return Effect<Action>::none();
            }
            break;

        case Action::Type::DownloadProgress:
            state.progress = action.progress;
            break;

        case Action::Type::DownloadCompleted:
            state.mode = Mode::Downloaded;
            state.progress = 1.0f;
            break;

        case Action::Type::DownloadFailed:
            state.mode = Mode::NotDownloaded;
            state.progress = 0.0f;
            break;
    }
    return Effect<Action>::none();
}

} // namespace Download


// ============================================================================
// PARENT FEATURE: CityMap
// ============================================================================
// A feature that uses the reusable DownloadComponent to allow downloading
// city map data. This demonstrates single-child composition.

namespace CityMap {

struct State {
    std::string id;
    std::string cityName;
    Download::State download;  // Embedded child state

    bool operator==(const State& other) const {
        return id == other.id &&
               cityName == other.cityName &&
               download == other.download;
    }
};

// Parent action wraps child actions
struct Action {
    enum class Type {
        Download,  // Child action
        // ... other CityMap-specific actions would go here
    };

    Type type;
    Download::Action downloadAction;

    static Action download(Download::Action a) {
        return {Type::Download, a};
    }

    bool operator==(const Action& other) const {
        return type == other.type && downloadAction == other.downloadAction;
    }
};

// Create the CityMap reducer by composing with the Download reducer
inline Reducer<State, Action> makeReducer() {
    // Create a Scope that delegates download actions to the download reducer
    Scope<State, Action, Download::State, Download::Action> downloadScope(
        Download::reducer,
        // State getter: how to get child state from parent state
        [](State& state) -> Download::State& {
            return state.download;
        },
        // Action extractor: extract child action from parent action
        [](const Action& action, Download::Action& childAction) -> bool {
            if (action.type == Action::Type::Download) {
                childAction = action.downloadAction;
                return true;
            }
            return false;
        },
        // Action wrapper: wrap child action back to parent action (for effects)
        [](Download::Action childAction) -> Action {
            return Action::download(childAction);
        }
    );

    // Return a reducer that handles both CityMap-specific actions
    // and delegates to the download scope
    return [downloadScope](State& state, Action action) -> Effect<Action> {
        // First let the download scope handle it
        Effect<Action> effect = downloadScope(state, action);

        // Handle CityMap-specific actions here
        // (none in this example, but you could add them)

        return effect;
    };
}

// Create a scoped store for the download component
// This is what you'd pass to a DownloadButton view
inline ScopedStore<State, Action, Download::State, Download::Action>
scopeToDownload(Store<State, Action>& store) {
    return ScopedStore<State, Action, Download::State, Download::Action>(
        store,
        [](State& state) -> Download::State& { return state.download; },
        [](Download::Action a) { return Action::download(a); }
    );
}

} // namespace CityMap


// ============================================================================
// PARENT FEATURE: MapApp
// ============================================================================
// An app that manages multiple city maps, demonstrating ForEach composition.

namespace MapApp {

struct State {
    std::vector<CityMap::State> cityMaps;

    bool operator==(const State& other) const {
        return cityMaps == other.cityMaps;
    }
};

// Actions include an ID to target a specific city
struct Action {
    enum class Type {
        CityMap,  // Action for a specific city
        // ... other app-level actions
    };

    Type type;
    std::string cityId;
    CityMap::Action cityMapAction;

    static Action cityMap(const std::string& id, CityMap::Action a) {
        return {Type::CityMap, id, a};
    }

    bool operator==(const Action& other) const {
        return type == other.type &&
               cityId == other.cityId &&
               cityMapAction == other.cityMapAction;
    }
};

// Create the MapApp reducer using ForEach for the city collection
inline Reducer<State, Action> makeReducer() {
    ForEach<State, Action, CityMap::State, CityMap::Action, std::string> cityMapsForEach(
        CityMap::makeReducer(),
        // Collection getter
        [](State& state) -> std::vector<CityMap::State>& {
            return state.cityMaps;
        },
        // ID extractor
        [](const CityMap::State& cityMap) -> std::string {
            return cityMap.id;
        },
        // Action extractor
        [](const Action& action, std::string& id, CityMap::Action& childAction) -> bool {
            if (action.type == Action::Type::CityMap) {
                id = action.cityId;
                childAction = action.cityMapAction;
                return true;
            }
            return false;
        },
        // Action wrapper
        [](const std::string& id, CityMap::Action childAction) -> Action {
            return Action::cityMap(id, childAction);
        }
    );

    return [cityMapsForEach](State& state, Action action) -> Effect<Action> {
        return cityMapsForEach(state, action);
    };
}

} // namespace MapApp


// ============================================================================
// USAGE EXAMPLE
// ============================================================================
/*

// Create the app store
MapApp::State initialState = {
    .cityMaps = {
        {.id = "nyc", .cityName = "New York", .download = {.id = "nyc", .url = "http://maps/nyc"}},
        {.id = "la", .cityName = "Los Angeles", .download = {.id = "la", .url = "http://maps/la"}},
        {.id = "sf", .cityName = "San Francisco", .download = {.id = "sf", .url = "http://maps/sf"}}
    }
};

Store<MapApp::State, MapApp::Action> store(initialState, MapApp::makeReducer());

// Subscribe to state changes
store.subscribe([](const MapApp::State& state) {
    // Update UI for all cities
    for (const auto& city : state.cityMaps) {
        // Update download button state based on city.download.mode
    }
});

// Send action to download NYC map
store.send(MapApp::Action::cityMap(
    "nyc",
    CityMap::Action::download(Download::Action::buttonTapped())
));

// For a child view that only needs to see a single city's download state,
// you can create a scoped store. First get the city's index:
// Then create a scoped view into just that city's state.

// Note: For more ergonomic usage with ClassicUI, you'd typically create
// helper views like DownloadButton that take a ScopedStore<Download::State, Download::Action>
// and render themselves based on the download state.

*/

} // namespace Examples
} // namespace TCA

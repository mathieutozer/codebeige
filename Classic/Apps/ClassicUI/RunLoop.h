/*
 * RunLoop - Event loop with idle time processing
 *
 * Provides a mechanism for scheduling callbacks during idle time,
 * similar to PowerPlant's LPeriodical.
 */

#pragma once

#include <functional>
#include <vector>

namespace ClassicUI {

// Callback types for async operations
using IdleCallback = std::function<void()>;
using AsyncCallback = std::function<bool()>;  // Returns true when complete

// Task that runs during idle time
struct IdleTask {
    IdleCallback callback;
    bool repeating = false;  // If true, runs every idle; if false, runs once
};

// Async operation that polls until complete
struct AsyncOperation {
    AsyncCallback pollCallback;  // Called each idle, returns true when done
    IdleCallback completionCallback;  // Called when pollCallback returns true
};

// Repeating task with a handle for removal
struct RepeatingTask {
    IdleCallback callback;
    size_t handle = 0;
};

class RunLoop {
public:
    // Get the shared run loop instance
    static RunLoop& shared();

    // Schedule a one-shot idle task
    void scheduleIdle(IdleCallback callback);

    // Schedule a repeating idle task (returns handle for removal)
    size_t addRepeatingTask(IdleCallback callback);
    void removeRepeatingTask(size_t handle);

    // Schedule an async operation that polls until complete
    void scheduleAsync(AsyncCallback pollCallback, IdleCallback completionCallback);

    // Process all pending idle tasks (called by event loop on null events)
    void processIdleTasks();

    // Check if there are pending async operations
    bool hasPendingAsync() const { return !mAsyncOps.empty(); }

    // Get/set sleep time for WaitNextEvent (in ticks, 60 = 1 second)
    int sleepTime() const { return mSleepTime; }
    void setSleepTime(int ticks) { mSleepTime = ticks; }

private:
    RunLoop() = default;

    std::vector<IdleTask> mIdleTasks;
    std::vector<RepeatingTask> mRepeatingTasks;
    std::vector<AsyncOperation> mAsyncOps;
    int mSleepTime = 6;  // Default: 0.1 seconds (like PowerPlant)
    size_t mNextHandle = 1;
};

} // namespace ClassicUI

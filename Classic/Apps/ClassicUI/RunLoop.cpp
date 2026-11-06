/*
 * RunLoop - Implementation
 */

#include "RunLoop.h"

namespace ClassicUI {

// Use pointer to avoid static initialization order issues
static RunLoop* sRunLoopInstance = nullptr;

RunLoop& RunLoop::shared() {
    if (!sRunLoopInstance) {
        sRunLoopInstance = new RunLoop();
    }
    return *sRunLoopInstance;
}

void RunLoop::scheduleIdle(IdleCallback callback) {
    IdleTask task;
    task.callback = std::move(callback);
    task.repeating = false;
    mIdleTasks.push_back(std::move(task));
}

size_t RunLoop::addRepeatingTask(IdleCallback callback) {
    RepeatingTask task;
    task.callback = std::move(callback);
    task.handle = mNextHandle++;
    mRepeatingTasks.push_back(std::move(task));
    return task.handle;
}

void RunLoop::removeRepeatingTask(size_t handle) {
    for (auto it = mRepeatingTasks.begin(); it != mRepeatingTasks.end(); ++it) {
        if (it->handle == handle) {
            mRepeatingTasks.erase(it);
            return;
        }
    }
}

void RunLoop::scheduleAsync(AsyncCallback pollCallback, IdleCallback completionCallback) {
    AsyncOperation op;
    op.pollCallback = std::move(pollCallback);
    op.completionCallback = std::move(completionCallback);
    mAsyncOps.push_back(std::move(op));
}

void RunLoop::processIdleTasks() {
    // Process one-shot idle tasks
    auto idleTasks = std::move(mIdleTasks);  // Move to avoid iterator invalidation
    mIdleTasks.clear();
    for (auto& task : idleTasks) {
        if (task.callback) {
            task.callback();
        }
    }

    // Process repeating tasks (copy handles first in case callbacks modify the list)
    auto repeating = mRepeatingTasks;
    for (auto& task : repeating) {
        if (task.callback) {
            task.callback();
        }
    }

    // Poll async operations
    for (auto it = mAsyncOps.begin(); it != mAsyncOps.end(); ) {
        bool complete = false;
        if (it->pollCallback) {
            complete = it->pollCallback();
        }

        if (complete) {
            // Operation completed - call completion handler and remove
            if (it->completionCallback) {
                it->completionCallback();
            }
            it = mAsyncOps.erase(it);
        } else {
            ++it;
        }
    }
}

} // namespace ClassicUI

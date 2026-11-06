/*
 * AsyncImage.h - Asynchronous image loading for ClassicUI
 *
 * This header provides AsyncImage, a view that loads images from URLs
 * with caching support. It mirrors SwiftUI's AsyncImage API.
 *
 * IMPORTANT: Include Networking.h BEFORE including this header.
 * For TCA integration, include ComposableArchitecture.h as well.
 *
 * Example usage:
 *
 *   #include "Networking.h"
 *   #include "ClassicUI.h"
 *   #include "AsyncImage.h"
 *
 *   // Simple usage
 *   auto image = MakeAsyncImage("http://example.com/image.pict");
 *
 *   // With placeholder size
 *   auto image = MakeAsyncImage("http://example.com/image.pict", 100, 80);
 *
 *   // With state callback
 *   auto image = MakeAsyncImage(url, [](AsyncImagePhase phase) {
 *       // Handle phase changes
 *   });
 */

#pragma once

// Guard for conditional compilation in BoundViews.h
#define CLASSICUI_ASYNCIMAGE_H

#include "ClassicUI.h"
#include "Networking.h"

namespace ClassicUI {

// ============================================================================
// AsyncImagePhase - Loading state (mirrors SwiftUI)
// ============================================================================

enum class AsyncImagePhase {
    Empty,      // Initial state, no image requested
    Loading,    // Currently downloading
    Success,    // Image loaded successfully
    Failure     // Download or decode failed
};

// ============================================================================
// AsyncImage - Image view that loads from URL with caching
// ============================================================================
//
// AsyncImage fetches an image from a URL, caches it to disk, and displays
// it. The view shows appropriate placeholder content during loading.
//
// Features:
// - Automatic disk caching (uses ImageCache)
// - Loading state tracking
// - Placeholder display while loading
// - Error state display on failure
// - Non-blocking fetch using RunLoop
//
// Usage:
//   auto image = MakeAsyncImage("http://example.com/image.pict");
//
//   // With phase callback
//   auto image = MakeAsyncImage(url, [](AsyncImagePhase phase) {
//       if (phase == AsyncImagePhase::Success) {
//           // Image loaded
//       }
//   });

class AsyncImage : public View {
public:
    using PhaseCallback = std::function<void(AsyncImagePhase)>;

    // Construct with URL
    explicit AsyncImage(const std::string& url);

    // Construct with URL and placeholder size
    AsyncImage(const std::string& url, int placeholderWidth, int placeholderHeight);

    ~AsyncImage() override;

    void draw(const Rect& parentBounds) override;

    // Draw at absolute coordinates (for use in lists, etc.)
    void drawAt(const Rect& bounds);

    // Set/get the URL (setting a new URL triggers a new fetch)
    void setURL(const std::string& url);
    const std::string& url() const { return mURL; }

    // Get current loading phase
    AsyncImagePhase phase() const { return mPhase; }

    // Set callback for phase changes
    AsyncImage& onPhaseChange(PhaseCallback callback);

    // Set placeholder size (used before image dimensions are known)
    AsyncImage& placeholderSize(int width, int height);

    // Access the underlying image (may be null if not loaded)
    ImageView* image() { return mImage.get(); }
    const ImageView* image() const { return mImage.get(); }

    // Force reload (ignores cache)
    void reload();

    // Start fetching the image (uses cache if available)
    // Safe to call multiple times - will no-op if fetch already in progress
    void startFetch();

    // Non-copyable
    AsyncImage(const AsyncImage&) = delete;
    AsyncImage& operator=(const AsyncImage&) = delete;

private:
    void handleFetchComplete(const Net::Data& data, const Net::HTTPURLResponse& response,
                             const Net::Error& error);
    void setPhase(AsyncImagePhase phase);
    void drawPlaceholder(const Rect& bounds);
    void drawLoading(const Rect& bounds);
    void drawError(const Rect& bounds);

    std::string mURL;
    AsyncImagePhase mPhase = AsyncImagePhase::Empty;
    PhaseCallback mPhaseCallback;

    std::shared_ptr<ImageView> mImage;
    int mPlaceholderWidth = 100;
    int mPlaceholderHeight = 100;

    // For async loading
    bool mFetchInProgress = false;
    std::string mErrorMessage;
};

// ============================================================================
// Builder functions
// ============================================================================

inline std::shared_ptr<AsyncImage> MakeAsyncImage(const std::string& url) {
    return std::make_shared<AsyncImage>(url);
}

inline std::shared_ptr<AsyncImage> MakeAsyncImage(const std::string& url,
                                                   int placeholderWidth,
                                                   int placeholderHeight) {
    return std::make_shared<AsyncImage>(url, placeholderWidth, placeholderHeight);
}

template<typename PhaseCallback>
inline std::shared_ptr<AsyncImage> MakeAsyncImage(const std::string& url,
                                                   PhaseCallback callback) {
    auto image = std::make_shared<AsyncImage>(url);
    image->onPhaseChange(std::move(callback));
    return image;
}

} // namespace ClassicUI

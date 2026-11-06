/*
 * Image - Displays a PICT image without scaling
 *
 * Image displays a Mac PICT format image at its native size. The image is
 * not scaled - it displays at 1:1 pixel ratio.
 *
 * Usage:
 *   // From raw PICT data (e.g., loaded from file or network)
 *   auto image = MakeImage(pictData, pictSize);
 *
 *   // From a PicHandle (takes ownership)
 *   auto image = MakeImage(picHandle);
 *
 * The Image view sizes itself based on the PICT's bounds. If the image
 * is larger than the available space, it will be clipped.
 */

#pragma once

#include "View.h"

#include <Quickdraw.h>

#include <string>
#include <vector>

namespace ClassicUI {

class ImageView : public View {
public:
    // Construct from raw PICT data (copies the data)
    ImageView(const char* pictData, size_t pictSize);

    // Construct from PicHandle (takes ownership)
    explicit ImageView(PicHandle picture);

    // Construct empty (placeholder)
    ImageView();

    ~ImageView() override;

    void draw(const Rect& parentBounds) override;

    // Draw at specific bounds (for use by AsyncImage)
    void drawAt(const Rect& bounds);

    // Update the image
    void setPicture(const char* pictData, size_t pictSize);
    void setPicture(PicHandle picture);

    // Check if image is loaded
    bool hasImage() const { return mPicture != nullptr; }

    // Get image dimensions
    int imageWidth() const;
    int imageHeight() const;

    // Non-copyable (owns a Handle)
    ImageView(const ImageView&) = delete;
    ImageView& operator=(const ImageView&) = delete;

    const char* viewTypeName() const override { return "Image"; }

private:
    void disposePicture();
    void updateSize();

    PicHandle mPicture = nullptr;
};

// Factory functions
inline std::shared_ptr<ImageView> Image() {
    return std::make_shared<ImageView>();
}

inline std::shared_ptr<ImageView> Image(const char* pictData, size_t pictSize) {
    return std::make_shared<ImageView>(pictData, pictSize);
}

inline std::shared_ptr<ImageView> Image(PicHandle picture) {
    return std::make_shared<ImageView>(picture);
}

// ============================================================================
// ImageCache - Disk-based cache for downloaded images
// ============================================================================
//
// ImageCache provides persistent caching of images downloaded from URLs.
// Images are stored in a cache folder and retrieved by URL hash.
//
// Usage:
//   ImageCache& cache = ImageCache::shared();
//
//   // Check if cached
//   if (cache.hasCachedImage(url)) {
//       Net::Data data = cache.getCachedImage(url);
//       // Use the data...
//   }
//
//   // Store in cache
//   cache.cacheImage(url, imageData);
//
// Cache files are stored in a "ImageCache" folder in the application's
// directory, with filenames based on a hash of the URL.

class ImageCache {
public:
    // Get the shared cache instance
    static ImageCache& shared();

    // Check if an image is cached for this URL
    bool hasCachedImage(const std::string& url) const;

    // Get cached image data (returns empty Data if not cached)
    bool getCachedImage(const std::string& url, std::vector<char>& outData) const;

    // Store image data in cache
    bool cacheImage(const std::string& url, const char* data, size_t size);

    // Clear all cached images
    void clearCache();

    // Get the cache directory path
    const std::string& cacheDirectory() const { return mCacheDir; }

private:
    ImageCache();

    // Generate a filename from URL (simple hash)
    std::string filenameForURL(const std::string& url) const;

    // Full path to cache file for URL
    std::string cachePathForURL(const std::string& url) const;

    // Ensure cache directory exists
    bool ensureCacheDirectory();

    std::string mCacheDir;
    bool mCacheDirValid = false;
};

} // namespace ClassicUI

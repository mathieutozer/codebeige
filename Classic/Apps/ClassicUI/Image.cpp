/*
 * Image - Implementation
 */

#include "Image.h"
#include "SerialDebug.h"

#include <Quickdraw.h>
#include <Memory.h>
#include <Files.h>

#include <cstring>
#include <cstdio>

namespace ClassicUI {

// ============================================================================
// Image
// ============================================================================

ImageView::ImageView() {
    // Empty image - set a default size
    YGNodeStyleSetWidth(mYogaNode, 100);
    YGNodeStyleSetHeight(mYogaNode, 100);
}

ImageView::ImageView(const char* pictData, size_t pictSize) {
    setPicture(pictData, pictSize);
}

ImageView::ImageView(PicHandle picture) {
    setPicture(picture);
}

ImageView::~ImageView() {
    disposePicture();
}

void ImageView::disposePicture() {
    if (mPicture) {
        KillPicture(mPicture);
        mPicture = nullptr;
    }
}

void ImageView::updateSize() {
    if (mPicture) {
        // Get the picture's bounding rectangle
        Rect picFrame = (*mPicture)->picFrame;
        int width = picFrame.right - picFrame.left;
        int height = picFrame.bottom - picFrame.top;

        YGNodeStyleSetWidth(mYogaNode, static_cast<float>(width));
        YGNodeStyleSetHeight(mYogaNode, static_cast<float>(height));
    } else {
        // No image - use placeholder size
        YGNodeStyleSetWidth(mYogaNode, 100);
        YGNodeStyleSetHeight(mYogaNode, 100);
    }
}

void ImageView::setPicture(const char* pictData, size_t pictSize) {
    disposePicture();

    if (!pictData || pictSize == 0) {
        updateSize();
        return;
    }

    // PICT file format: 512-byte header (often zeroed) + picture data
    // The actual Picture structure starts after the 512-byte header
    const size_t kPictHeaderSize = 512;

    if (pictSize <= kPictHeaderSize) {
        DEBUG_LOG("ImageView::setPicture: data too small (%zu bytes, need > 512)", pictSize);
        updateSize();
        return;
    }

    // Skip the 512-byte header
    const char* pictStart = pictData + kPictHeaderSize;
    size_t pictLen = pictSize - kPictHeaderSize;

    // Allocate a handle for the PICT data (without header)
    Handle h = NewHandle(pictLen);
    if (!h) {
        DEBUG_LOG("ImageView::setPicture: NewHandle failed for %zu bytes", pictLen);
        updateSize();
        return;
    }

    HLock(h);
    std::memcpy(*h, pictStart, pictLen);
    HUnlock(h);

    mPicture = (PicHandle)h;
    updateSize();

    DEBUG_LOG("ImageView::setPicture: loaded %zu bytes (skipped 512 header), size=%dx%d",
              pictLen, imageWidth(), imageHeight());
}

void ImageView::setPicture(PicHandle picture) {
    disposePicture();
    mPicture = picture;
    updateSize();
}

int ImageView::imageWidth() const {
    if (!mPicture) return 0;
    Rect picFrame = (*mPicture)->picFrame;
    return picFrame.right - picFrame.left;
}

int ImageView::imageHeight() const {
    if (!mPicture) return 0;
    Rect picFrame = (*mPicture)->picFrame;
    return picFrame.bottom - picFrame.top;
}

void ImageView::draw(const Rect& parentBounds) {
    // Use pre-computed absolute frame from resolveFrames phase
    Rect bounds = absoluteFrame();

    if (!mPicture) {
        // Draw placeholder (gray rectangle with X)
        PenNormal();
        ForeColor(blackColor);
        FrameRect(&bounds);

        // Draw X
        MoveTo(bounds.left, bounds.top);
        LineTo(bounds.right - 1, bounds.bottom - 1);
        MoveTo(bounds.right - 1, bounds.top);
        LineTo(bounds.left, bounds.bottom - 1);

        clearNeedsRedraw();
        return;
    }

    // Get the picture's native size
    Rect picFrame = (*mPicture)->picFrame;
    int picWidth = picFrame.right - picFrame.left;
    int picHeight = picFrame.bottom - picFrame.top;

    // Draw at 1:1 scale, positioned at top-left of bounds
    // The destination rect determines where the image is drawn
    Rect destRect;
    destRect.left = bounds.left;
    destRect.top = bounds.top;
    destRect.right = bounds.left + picWidth;
    destRect.bottom = bounds.top + picHeight;

    // Clip to our bounds to prevent overflow
    RgnHandle saveClip = NewRgn();
    GetClip(saveClip);

    Rect clipRect = bounds;
    ClipRect(&clipRect);

    // Draw the picture
    DrawPicture(mPicture, &destRect);

    // Restore clipping
    SetClip(saveClip);
    DisposeRgn(saveClip);

    clearNeedsRedraw();
}

void ImageView::drawAt(const Rect& bounds) {
    if (!mPicture) {
        // Draw placeholder (gray rectangle with X)
        PenNormal();
        ForeColor(blackColor);
        FrameRect(&bounds);
        MoveTo(bounds.left, bounds.top);
        LineTo(bounds.right - 1, bounds.bottom - 1);
        MoveTo(bounds.right - 1, bounds.top);
        LineTo(bounds.left, bounds.bottom - 1);
        return;
    }

    // Get the picture's native size
    Rect picFrame = (*mPicture)->picFrame;
    int picWidth = picFrame.right - picFrame.left;
    int picHeight = picFrame.bottom - picFrame.top;

    // Draw at 1:1 scale, positioned at top-left of bounds
    Rect destRect;
    destRect.left = bounds.left;
    destRect.top = bounds.top;
    destRect.right = bounds.left + picWidth;
    destRect.bottom = bounds.top + picHeight;

    // Clip to intersection of our bounds and existing clip to prevent overflow
    RgnHandle saveClip = NewRgn();
    GetClip(saveClip);

    // Create region for our bounds and intersect with existing clip
    RgnHandle boundsRgn = NewRgn();
    RectRgn(boundsRgn, &bounds);
    RgnHandle clipRgn = NewRgn();
    SectRgn(saveClip, boundsRgn, clipRgn);
    SetClip(clipRgn);

    // Draw the picture
    DrawPicture(mPicture, &destRect);

    // Restore clipping
    SetClip(saveClip);
    DisposeRgn(clipRgn);
    DisposeRgn(boundsRgn);
    DisposeRgn(saveClip);
}

// ============================================================================
// ImageCache
// ============================================================================

// Use pointer to avoid static initialization order issues
static ImageCache* sImageCacheInstance = nullptr;

ImageCache& ImageCache::shared() {
    if (!sImageCacheInstance) {
        sImageCacheInstance = new ImageCache();
    }
    return *sImageCacheInstance;
}

ImageCache::ImageCache() {
    // Use a simple cache directory name in the current directory
    // On Classic Mac, this will be relative to the app's folder
    mCacheDir = ":ImageCache:";
    mCacheDirValid = ensureCacheDirectory();
}

bool ImageCache::ensureCacheDirectory() {
    // Try to create the cache directory
    // On Classic Mac, we use the File Manager
    // First, check if it exists by trying to open it

    Str255 dirName;
    const char* dir = "ImageCache";
    size_t len = std::strlen(dir);
    if (len > 255) len = 255;
    dirName[0] = static_cast<unsigned char>(len);
    std::memcpy(&dirName[1], dir, len);

    // Try to get info about the directory
    CInfoPBRec pb;
    std::memset(&pb, 0, sizeof(pb));
    pb.dirInfo.ioNamePtr = dirName;
    pb.dirInfo.ioVRefNum = 0;  // Default volume
    pb.dirInfo.ioDrDirID = 0;  // Current directory
    pb.dirInfo.ioFDirIndex = 0;  // Use name

    OSErr err = PBGetCatInfoSync(&pb);
    if (err == noErr && (pb.dirInfo.ioFlAttrib & 0x10)) {
        // Directory exists
        DEBUG_LOG("ImageCache: cache directory exists");
        return true;
    }

    // Directory doesn't exist, create it
    HParamBlockRec hpb;
    std::memset(&hpb, 0, sizeof(hpb));
    hpb.fileParam.ioNamePtr = dirName;
    hpb.fileParam.ioVRefNum = 0;
    hpb.fileParam.ioDirID = 0;

    err = PBDirCreateSync(&hpb);
    if (err == noErr) {
        DEBUG_LOG("ImageCache: created cache directory");
        return true;
    }

    DEBUG_LOG("ImageCache: failed to create cache directory, err=%d", err);
    return false;
}

std::string ImageCache::filenameForURL(const std::string& url) const {
    // Simple hash function to generate a filename from URL
    // Using djb2 hash algorithm
    unsigned long hash = 5381;
    for (char c : url) {
        hash = ((hash << 5) + hash) + static_cast<unsigned char>(c);
    }

    // Convert to hex string with .pict extension
    char filename[32];
    std::sprintf(filename, "%08lX.pict", hash);
    return std::string(filename);
}

std::string ImageCache::cachePathForURL(const std::string& url) const {
    return mCacheDir + filenameForURL(url);
}

bool ImageCache::hasCachedImage(const std::string& url) const {
    if (!mCacheDirValid) return false;

    std::string path = cachePathForURL(url);

    // Convert to Pascal string
    Str255 pPath;
    size_t len = path.length();
    if (len > 255) len = 255;
    pPath[0] = static_cast<unsigned char>(len);
    std::memcpy(&pPath[1], path.c_str(), len);

    // Try to get file info
    CInfoPBRec pb;
    std::memset(&pb, 0, sizeof(pb));
    pb.hFileInfo.ioNamePtr = pPath;
    pb.hFileInfo.ioVRefNum = 0;
    pb.hFileInfo.ioDirID = 0;
    pb.hFileInfo.ioFDirIndex = 0;

    OSErr err = PBGetCatInfoSync(&pb);
    return (err == noErr && !(pb.hFileInfo.ioFlAttrib & 0x10));  // Exists and is file
}

bool ImageCache::getCachedImage(const std::string& url, std::vector<char>& outData) const {
    if (!mCacheDirValid) return false;

    std::string path = cachePathForURL(url);
    outData.clear();

    // Open the file using standard C I/O (works on Classic Mac via Retro68)
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) {
        return false;
    }

    // Get file size
    std::fseek(f, 0, SEEK_END);
    long size = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);

    if (size <= 0) {
        std::fclose(f);
        return false;
    }

    // Read the data
    outData.resize(size);
    size_t bytesRead = std::fread(outData.data(), 1, size, f);
    std::fclose(f);

    if (bytesRead != static_cast<size_t>(size)) {
        outData.clear();
        return false;
    }

    DEBUG_LOG("ImageCache: loaded %ld bytes from cache for %s", size, url.c_str());
    return true;
}

bool ImageCache::cacheImage(const std::string& url, const char* data, size_t size) {
    if (!mCacheDirValid || !data || size == 0) return false;

    std::string path = cachePathForURL(url);

    // Write the file using standard C I/O
    FILE* f = std::fopen(path.c_str(), "wb");
    if (!f) {
        DEBUG_LOG("ImageCache: failed to create cache file %s", path.c_str());
        return false;
    }

    size_t bytesWritten = std::fwrite(data, 1, size, f);
    std::fclose(f);

    if (bytesWritten != size) {
        DEBUG_LOG("ImageCache: write failed, wrote %zu of %zu bytes", bytesWritten, size);
        return false;
    }

    DEBUG_LOG("ImageCache: cached %zu bytes for %s", size, url.c_str());
    return true;
}

void ImageCache::clearCache() {
    // For now, just log that we would clear
    // A full implementation would enumerate and delete files in the cache dir
    DEBUG_LOG("ImageCache: clearCache called (not implemented)");
}

} // namespace ClassicUI

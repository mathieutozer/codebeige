/*
 * AsyncImage_test.cpp - Incremental test of AsyncImage implementation
 */

#include "AsyncImage.h"
#include "SerialDebug.h"

#include <cstring>
#include <cstdio>
#include <vector>

namespace ClassicUI {

// ============================================================================
// AsyncImage Implementation - Constructors/Destructor only
// ============================================================================

AsyncImage::AsyncImage(const std::string& url)
    : mURL(url)
{
    YGNodeStyleSetWidth(mYogaNode, static_cast<float>(mPlaceholderWidth));
    YGNodeStyleSetHeight(mYogaNode, static_cast<float>(mPlaceholderHeight));
}

AsyncImage::AsyncImage(const std::string& url, int placeholderWidth, int placeholderHeight)
    : mURL(url)
    , mPlaceholderWidth(placeholderWidth)
    , mPlaceholderHeight(placeholderHeight)
{
    YGNodeStyleSetWidth(mYogaNode, static_cast<float>(mPlaceholderWidth));
    YGNodeStyleSetHeight(mYogaNode, static_cast<float>(mPlaceholderHeight));
}

AsyncImage::~AsyncImage() {
}

void AsyncImage::setURL(const std::string& url) {
    if (mURL != url) {
        mURL = url;
        mImage.reset();
        if (!url.empty()) {
            startFetch();
        } else {
            setPhase(AsyncImagePhase::Empty);
        }
    }
}

void AsyncImage::setPhase(AsyncImagePhase phase) {
    if (mPhase != phase) {
        mPhase = phase;
        if (mPhaseCallback) {
            mPhaseCallback(phase);
        }
    }
}

AsyncImage& AsyncImage::onPhaseChange(PhaseCallback callback) {
    mPhaseCallback = std::move(callback);
    return *this;
}

AsyncImage& AsyncImage::placeholderSize(int width, int height) {
    mPlaceholderWidth = width;
    mPlaceholderHeight = height;
    return *this;
}

void AsyncImage::reload() {
    if (!mURL.empty()) {
        mImage.reset();
        startFetch();
    }
}

void AsyncImage::startFetch() {
    DEBUG_LOG("AsyncImage::startFetch() - URL: %s", mURL.c_str());

    if (mFetchInProgress) {
        DEBUG_LOG("AsyncImage::startFetch() - fetch already in progress");
        return;
    }

    // Check cache first (this is fast, so do it synchronously)
    std::vector<char> cachedData;
    if (ImageCache::shared().getCachedImage(mURL, cachedData)) {
        DEBUG_LOG("AsyncImage::startFetch() - found in cache, size=%lu", (unsigned long)cachedData.size());
        // Load from cache
        mImage = std::make_shared<ImageView>(cachedData.data(), cachedData.size());
        if (mImage->hasImage()) {
            DEBUG_LOG("AsyncImage::startFetch() - cache image valid, %dx%d", mImage->imageWidth(), mImage->imageHeight());
            // Update our size to match the image
            YGNodeStyleSetWidth(mYogaNode, static_cast<float>(mImage->imageWidth()));
            YGNodeStyleSetHeight(mYogaNode, static_cast<float>(mImage->imageHeight()));
            setPhase(AsyncImagePhase::Success);
            return;
        }
        DEBUG_LOG("AsyncImage::startFetch() - cache image invalid");
        // Cache was invalid, fall through to fetch
        mImage.reset();
    }

    // Mark as loading and schedule the actual fetch for the next idle time
    // This prevents blocking during initial window setup
    DEBUG_LOG("AsyncImage::startFetch() - scheduling network fetch");
    setPhase(AsyncImagePhase::Loading);
    mFetchInProgress = true;

    // Capture URL by value for the lambda since 'this' might move
    std::string urlCopy = mURL;
    AsyncImage* self = this;

    RunLoop::shared().scheduleIdle([self, urlCopy]() {
        DEBUG_LOG("AsyncImage - idle callback executing fetch for %s", urlCopy.c_str());

        Net::URL url(urlCopy);
        if (!url.isValid()) {
            DEBUG_LOG("AsyncImage - invalid URL");
            self->mErrorMessage = "Invalid URL";
            self->mFetchInProgress = false;
            self->setPhase(AsyncImagePhase::Failure);
            return;
        }

        DEBUG_LOG("AsyncImage - sending request to %s:%d%s", url.host().c_str(), url.port(), url.path().c_str());
        Net::URLRequest request(url);
        Net::Data data;
        Net::HTTPURLResponse response;
        Net::Error error = Net::URLSession::shared().sendSynchronousRequest(request, data, response);

        DEBUG_LOG("AsyncImage - request complete, hasError=%d, dataLen=%lu", error ? 1 : 0, (unsigned long)data.length());
        self->mFetchInProgress = false;
        self->handleFetchComplete(data, response, error);
    });
}

void AsyncImage::handleFetchComplete(const Net::Data& data,
                                      const Net::HTTPURLResponse& response,
                                      const Net::Error& error) {
    DEBUG_LOG("AsyncImage::handleFetchComplete() - hasError=%d, status=%d, len=%lu",
              error ? 1 : 0, response.statusCode(), (unsigned long)data.length());

    if (error) {
        DEBUG_LOG("AsyncImage::handleFetchComplete() - network error: %s", error.message().c_str());
        mErrorMessage = error.message();
        setPhase(AsyncImagePhase::Failure);
        return;
    }

    if (response.statusCode() < 200 || response.statusCode() >= 300) {
        DEBUG_LOG("AsyncImage::handleFetchComplete() - HTTP error %d", response.statusCode());
        char buf[64];
        std::sprintf(buf, "HTTP %d", response.statusCode());
        mErrorMessage = buf;
        setPhase(AsyncImagePhase::Failure);
        return;
    }

    if (data.length() == 0) {
        DEBUG_LOG("AsyncImage::handleFetchComplete() - empty response");
        mErrorMessage = "Empty response";
        setPhase(AsyncImagePhase::Failure);
        return;
    }

    DEBUG_LOG("AsyncImage::handleFetchComplete() - creating Image from %lu bytes", (unsigned long)data.length());
    // Try to create image from data
    mImage = std::make_shared<ImageView>(data.bytes(), data.length());
    if (!mImage->hasImage()) {
        DEBUG_LOG("AsyncImage::handleFetchComplete() - Image::hasImage() returned false");
        mErrorMessage = "Invalid image data";
        mImage.reset();
        setPhase(AsyncImagePhase::Failure);
        return;
    }

    DEBUG_LOG("AsyncImage::handleFetchComplete() - image valid: %dx%d", mImage->imageWidth(), mImage->imageHeight());

    // Cache the image data
    ImageCache::shared().cacheImage(mURL, data.bytes(), data.length());

    // Update our size to match the image
    YGNodeStyleSetWidth(mYogaNode, static_cast<float>(mImage->imageWidth()));
    YGNodeStyleSetHeight(mYogaNode, static_cast<float>(mImage->imageHeight()));

    DEBUG_LOG("AsyncImage::handleFetchComplete() - setting phase to Success");
    setPhase(AsyncImagePhase::Success);
}

void AsyncImage::draw(const Rect& parentBounds) {
    // Auto-start fetch on first draw if we have a URL but haven't started
    if (!mURL.empty() && mPhase == AsyncImagePhase::Empty && !mFetchInProgress) {
        startFetch();
    }

    // Calculate bounds
    Rect myFrame = frame();
    Rect bounds;
    bounds.left = parentBounds.left + myFrame.left;
    bounds.top = parentBounds.top + myFrame.top;
    bounds.right = parentBounds.left + myFrame.right;
    bounds.bottom = parentBounds.top + myFrame.bottom;

    setAbsoluteFrame(bounds);

    drawAt(bounds);
}

void AsyncImage::drawAt(const Rect& bounds) {
    // Auto-start fetch if we have a URL but haven't started
    if (!mURL.empty() && mPhase == AsyncImagePhase::Empty && !mFetchInProgress) {
        startFetch();
    }

    PenNormal();
    ForeColor(blackColor);

    // Draw based on current phase
    switch (mPhase) {
        case AsyncImagePhase::Empty:
            drawPlaceholder(bounds);
            break;
        case AsyncImagePhase::Loading:
            drawLoading(bounds);
            break;
        case AsyncImagePhase::Success:
            // Draw the image if we have one
            if (mImage && mImage->hasImage()) {
                mImage->drawAt(bounds);
            } else {
                drawPlaceholder(bounds);
            }
            break;
        case AsyncImagePhase::Failure:
            drawError(bounds);
            break;
    }
}

void AsyncImage::drawPlaceholder(const Rect& bounds) {
    // Draw light gray background with frame
    Pattern grayPat = qd.gray;
    FillRect(&bounds, &grayPat);
    FrameRect(&bounds);
}

void AsyncImage::drawLoading(const Rect& bounds) {
    // Draw light background with "..." text
    EraseRect(&bounds);
    FrameRect(&bounds);

    // Draw "..." in center
    short centerX = (bounds.left + bounds.right) / 2;
    short centerY = (bounds.top + bounds.bottom) / 2;
    MoveTo(centerX - 6, centerY + 4);
    DrawString("\p...");
}

void AsyncImage::drawError(const Rect& bounds) {
    // Draw X through the box
    EraseRect(&bounds);
    FrameRect(&bounds);
    MoveTo(bounds.left, bounds.top);
    LineTo(bounds.right - 1, bounds.bottom - 1);
    MoveTo(bounds.right - 1, bounds.top);
    LineTo(bounds.left, bounds.bottom - 1);
}

} // namespace ClassicUI

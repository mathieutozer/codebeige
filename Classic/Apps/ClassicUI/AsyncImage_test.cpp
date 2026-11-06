/*
 * AsyncImage_test.cpp - Incremental test of AsyncImage implementation
 */

#include "AsyncImage.h"
#include "SerialDebug.h"

#include <cstring>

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
    mURL = url;
}

void AsyncImage::setPhase(AsyncImagePhase phase) {
    mPhase = phase;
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
}

void AsyncImage::startFetch() {
}

void AsyncImage::handleFetchComplete(const Net::Data& data,
                                      const Net::HTTPURLResponse& response,
                                      const Net::Error& error) {
}

void AsyncImage::draw(const Rect& parentBounds) {
    // Minimal draw - just frame the bounds
    Rect myFrame = frame();
    Rect bounds;
    bounds.left = parentBounds.left + myFrame.left;
    bounds.top = parentBounds.top + myFrame.top;
    bounds.right = parentBounds.left + myFrame.right;
    bounds.bottom = parentBounds.top + myFrame.bottom;

    setAbsoluteFrame(bounds);

    // Draw placeholder
    PenNormal();
    ForeColor(blackColor);
    FrameRect(&bounds);
}

void AsyncImage::drawPlaceholder(const Rect& bounds) {
}

void AsyncImage::drawLoading(const Rect& bounds) {
}

void AsyncImage::drawError(const Rect& bounds) {
}

} // namespace ClassicUI

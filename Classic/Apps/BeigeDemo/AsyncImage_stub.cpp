/*
 * AsyncImage_stub.cpp - Stub implementation for ClassicUICatalog
 *
 * This provides minimal implementations of AsyncImage methods
 * so the catalog can build without the full Networking stack.
 * Inline images won't work, but TextEditor will function otherwise.
 */

#include "AsyncImage.h"

namespace ClassicUI {

AsyncImage::AsyncImage(const std::string& url)
    : mURL(url)
{
    YGNodeStyleSetWidth(mYogaNode, mPlaceholderWidth);
    YGNodeStyleSetHeight(mYogaNode, mPlaceholderHeight);
}

AsyncImage::AsyncImage(const std::string& url, int placeholderWidth, int placeholderHeight)
    : mURL(url)
    , mPlaceholderWidth(placeholderWidth)
    , mPlaceholderHeight(placeholderHeight)
{
    YGNodeStyleSetWidth(mYogaNode, mPlaceholderWidth);
    YGNodeStyleSetHeight(mYogaNode, mPlaceholderHeight);
}

AsyncImage::~AsyncImage() = default;

void AsyncImage::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();
    drawPlaceholder(bounds);
    clearNeedsRedraw();
}

void AsyncImage::drawAt(const Rect& bounds) {
    drawPlaceholder(bounds);
}

void AsyncImage::setURL(const std::string& url) {
    mURL = url;
}

AsyncImage& AsyncImage::onPhaseChange(PhaseCallback callback) {
    mPhaseCallback = std::move(callback);
    return *this;
}

AsyncImage& AsyncImage::placeholderSize(int width, int height) {
    mPlaceholderWidth = width;
    mPlaceholderHeight = height;
    YGNodeStyleSetWidth(mYogaNode, width);
    YGNodeStyleSetHeight(mYogaNode, height);
    return *this;
}

void AsyncImage::reload() {
    // No-op in stub
}

void AsyncImage::startFetch() {
    // No-op in stub - networking not available
}

void AsyncImage::handleFetchComplete(const Net::Data& data, const Net::HTTPURLResponse& response,
                                      const Net::Error& error) {
    // No-op in stub
}

void AsyncImage::setPhase(AsyncImagePhase phase) {
    if (mPhase != phase) {
        mPhase = phase;
        if (mPhaseCallback) {
            mPhaseCallback(phase);
        }
    }
}

void AsyncImage::drawPlaceholder(const Rect& bounds) {
    // Draw a simple placeholder
    PenNormal();
    ForeColor(blackColor);
    FrameRect(&bounds);
}

void AsyncImage::drawLoading(const Rect& bounds) {
    drawPlaceholder(bounds);
}

void AsyncImage::drawError(const Rect& bounds) {
    drawPlaceholder(bounds);
}

} // namespace ClassicUI

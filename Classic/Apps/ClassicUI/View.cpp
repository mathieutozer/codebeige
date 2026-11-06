/*
 * View - Implementation
 */

#include "View.h"

#include <cstdio>

namespace ClassicUI {

// Static empty children list for leaf views
ViewList View::sEmptyChildren;

// Current window for setNeedsRedraw() to use when calling InvalRect
// This is set by ClassicWindow during event processing
static WindowPtr sCurrentWindow = nullptr;

void setCurrentWindow(WindowPtr window) {
    sCurrentWindow = window;
}

WindowPtr getCurrentWindow() {
    return sCurrentWindow;
}

// ============================================================================
// View - Base implementation
// ============================================================================

View::View() {
    mYogaNode = YGNodeNew();
}

View::~View() {
    if (mYogaNode) {
        YGNodeFree(mYogaNode);
        mYogaNode = nullptr;
    }
}

void View::layout(float width, float height) {
    YGNodeCalculateLayout(mYogaNode, width, height, YGDirectionLTR);
}

Rect View::frame() const {
    Rect r;
    r.left = static_cast<short>(YGNodeLayoutGetLeft(mYogaNode));
    r.top = static_cast<short>(YGNodeLayoutGetTop(mYogaNode));
    r.right = r.left + static_cast<short>(YGNodeLayoutGetWidth(mYogaNode));
    r.bottom = r.top + static_cast<short>(YGNodeLayoutGetHeight(mYogaNode));
    return r;
}

void View::draw(const Rect& parentBounds) {
    // Base implementation does nothing
    // Subclasses override to draw their content
}

void View::resolveFrames(Point origin) {
    // Check if Yoga calculated a new layout for this node
    bool hasNewLayout = YGNodeGetHasNewLayout(mYogaNode);
    if (hasNewLayout) {
        YGNodeSetHasNewLayout(mYogaNode, false);
    }

    // Compute new absolute frame from Yoga's relative frame + origin
    Rect relFrame = frame();
    short newLeft = origin.h + relFrame.left;
    short newTop = origin.v + relFrame.top;
    short newRight = origin.h + relFrame.right;
    short newBottom = origin.v + relFrame.bottom;

    // Detect layout change: either Yoga reports new layout OR absolute position changed
    // (position can change due to sibling changes without Yoga marking this node)
    bool positionChanged = (newLeft != mAbsoluteFrame.left ||
                           newTop != mAbsoluteFrame.top ||
                           newRight != mAbsoluteFrame.right ||
                           newBottom != mAbsoluteFrame.bottom);

    if (hasNewLayout || positionChanged) {
        // Save previous frame for erasing (only if it was valid)
        if (mAbsoluteFrame.right > mAbsoluteFrame.left) {
            mPreviousFrame = mAbsoluteFrame;
            mLayoutChanged = true;
        }
    }

    // Update absolute frame
    mAbsoluteFrame.left = newLeft;
    mAbsoluteFrame.top = newTop;
    mAbsoluteFrame.right = newRight;
    mAbsoluteFrame.bottom = newBottom;

    // Clear layout dirty flag since we just resolved frames
    mNeedsLayout = false;

    // Base View has no children to recurse into
    // ContainerView overrides to handle children
}

void View::setNeedsRedraw() {
    mNeedsRedraw = true;

    WindowPtr window = getCurrentWindow();
    if (!window) return;

    GrafPtr oldPort;
    GetPort(&oldPort);
    SetPort(window);

    // If layout is needed, we don't know the new frame yet, so invalidate
    // a larger area. If just redraw (same size), invalidate our frame.
    if (mNeedsLayout) {
        // Size might change - invalidate parent's frame or whole window
        if (mParent && mParent->absoluteFrame().right > mParent->absoluteFrame().left) {
            Rect parentFrame = mParent->absoluteFrame();
            InvalRect(&parentFrame);
        } else {
            InvalRect(&window->portRect);
        }
    } else {
        // Just redraw, same size - invalidate our frame
        if (mAbsoluteFrame.right > mAbsoluteFrame.left &&
            mAbsoluteFrame.bottom > mAbsoluteFrame.top) {
            InvalRect(&mAbsoluteFrame);
        } else {
            // No valid frame yet, invalidate whole window
            InvalRect(&window->portRect);
        }
    }

    SetPort(oldPort);
}

void View::setNeedsLayout() {
    mNeedsLayout = true;
    mNeedsRedraw = true;  // Layout change implies redraw needed
    // Propagate up to parent - layout changes affect ancestors
    if (mParent) {
        mParent->setNeedsLayout();
    }
}

void View::updateStructuralIdentity() {
    if (mHasExplicitId) {
        return;  // Don't override explicit IDs
    }

    // Build structural identity: "TypeName:index"
    // This mirrors SwiftUI's approach where identity is based on
    // position in the view tree + type
    char buf[128];
    snprintf(buf, sizeof(buf), "%s:%d", viewTypeName(), mChildIndex);
    mViewId = buf;
}

bool View::handleClick(Point localPt) {
    // Check if click is in our bounds and we have a handler
    Rect bounds = absoluteFrame();
    if (mOnClick && PtInRect(localPt, &bounds)) {
        mOnClick();
        return true;
    }
    return false;
}

void View::handleDrag(Point localPt) {
    // Base implementation does nothing
}

void View::handleMouseUp(Point localPt) {
    // Base implementation does nothing
}

const ViewList& View::children() const {
    return sEmptyChildren;
}

void View::addChild(ViewPtr child) {
    // Base View doesn't support children
}

ViewPtr View::frame(float width, float height) {
    YGNodeStyleSetWidth(mYogaNode, width);
    YGNodeStyleSetHeight(mYogaNode, height);
    return nullptr;
}

ViewPtr View::width(float w) {
    // Like SwiftUI's .frame(width:) - sets a fixed width
    YGNodeStyleSetWidth(mYogaNode, w);
    YGNodeStyleSetMinWidth(mYogaNode, w);
    YGNodeStyleSetMaxWidth(mYogaNode, w);
    return nullptr;
}

ViewPtr View::height(float h) {
    // Like SwiftUI's .frame(height:) - sets a fixed height
    YGNodeStyleSetHeight(mYogaNode, h);
    YGNodeStyleSetMinHeight(mYogaNode, h);
    YGNodeStyleSetMaxHeight(mYogaNode, h);
    return nullptr;
}

ViewPtr View::padding(float all) {
    YGNodeStyleSetPadding(mYogaNode, YGEdgeAll, all);
    return nullptr;
}

ViewPtr View::padding(float vertical, float horizontal) {
    YGNodeStyleSetPadding(mYogaNode, YGEdgeVertical, vertical);
    YGNodeStyleSetPadding(mYogaNode, YGEdgeHorizontal, horizontal);
    return nullptr;
}

ViewPtr View::flexGrow(float value) {
    YGNodeStyleSetFlexGrow(mYogaNode, value);
    return nullptr;
}

ViewPtr View::justifyContent(YGJustify justify) {
    YGNodeStyleSetJustifyContent(mYogaNode, justify);
    return nullptr;
}

ViewPtr View::alignItems(YGAlign align) {
    YGNodeStyleSetAlignItems(mYogaNode, align);
    return nullptr;
}

ViewPtr View::resizable(ResizeEdge edges, float minSize, float maxSize) {
    mResizeConfig.edges = edges;
    // Apply to both dimensions based on edge type
    if (hasEdge(edges, ResizeEdge::Leading) || hasEdge(edges, ResizeEdge::Trailing)) {
        mResizeConfig.minWidth = minSize;
        mResizeConfig.maxWidth = maxSize;
    }
    if (hasEdge(edges, ResizeEdge::Top) || hasEdge(edges, ResizeEdge::Bottom)) {
        mResizeConfig.minHeight = minSize;
        mResizeConfig.maxHeight = maxSize;
    }
    return nullptr;
}

ViewPtr View::resizable(ResizeEdge edges, float minWidth, float maxWidth, float minHeight, float maxHeight) {
    mResizeConfig.edges = edges;
    mResizeConfig.minWidth = minWidth;
    mResizeConfig.maxWidth = maxWidth;
    mResizeConfig.minHeight = minHeight;
    mResizeConfig.maxHeight = maxHeight;
    return nullptr;
}

// ============================================================================
// ContainerView
// ============================================================================

ContainerView::ContainerView(ViewList children)
    : mChildren(std::move(children))
{
    setupChildYogaNodes();
}

ContainerView::~ContainerView() {
    // Children are shared_ptrs, will be released automatically
}

void ContainerView::addChild(ViewPtr child) {
    child->setParent(this);
    child->setChildIndex(static_cast<int>(mChildren.size()));
    child->updateStructuralIdentity();
    mChildren.push_back(child);
    YGNodeInsertChild(mYogaNode, child->yogaNode(), YGNodeGetChildCount(mYogaNode));
}

void ContainerView::setupChildYogaNodes() {
    for (size_t i = 0; i < mChildren.size(); ++i) {
        mChildren[i]->setParent(this);
        mChildren[i]->setChildIndex(static_cast<int>(i));
        mChildren[i]->updateStructuralIdentity();
        YGNodeInsertChild(mYogaNode, mChildren[i]->yogaNode(), i);
    }
}

Rect ContainerView::childAbsoluteFrame(View* child, const Rect& myBounds) {
    Rect childFrame = child->frame();
    Rect absolute;
    absolute.left = myBounds.left + childFrame.left;
    absolute.top = myBounds.top + childFrame.top;
    absolute.right = myBounds.left + childFrame.right;
    absolute.bottom = myBounds.top + childFrame.bottom;
    return absolute;
}

void ContainerView::resolveFrames(Point origin) {
    // First resolve our own frame
    View::resolveFrames(origin);

    // Then resolve all children with our absolute frame as their origin
    Point childOrigin;
    childOrigin.v = mAbsoluteFrame.top;
    childOrigin.h = mAbsoluteFrame.left;
    for (auto& child : mChildren) {
        if (YGNodeStyleGetDisplay(child->yogaNode()) == YGDisplayNone) continue;
        child->resolveFrames(childOrigin);
    }
}

void ContainerView::draw(const Rect& parentBounds) {
    // Calculate our absolute bounds (for backwards compatibility with views
    // that haven't been updated to use resolveFrames yet)
    Rect myFrame = frame();
    Rect myBounds;
    myBounds.left = parentBounds.left + myFrame.left;
    myBounds.top = parentBounds.top + myFrame.top;
    myBounds.right = parentBounds.left + myFrame.right;
    myBounds.bottom = parentBounds.top + myFrame.bottom;

    setAbsoluteFrame(myBounds);

    // Draw background if set
    if (mHasBackground) {
        RGBColor color;
        color.red = ((mBackgroundColor >> 16) & 0xFF) * 257;
        color.green = ((mBackgroundColor >> 8) & 0xFF) * 257;
        color.blue = (mBackgroundColor & 0xFF) * 257;
        RGBForeColor(&color);
        Rect bounds = absoluteFrame();
        PaintRect(&bounds);
        ForeColor(blackColor);  // Reset
    }

    // Draw all children (skip hidden ones)
    for (auto& child : mChildren) {
        if (YGNodeStyleGetDisplay(child->yogaNode()) == YGDisplayNone) continue;
        Rect childBounds = childAbsoluteFrame(child.get(), myBounds);
        child->setAbsoluteFrame(childBounds);
        child->draw(myBounds);
    }
}

bool ContainerView::handleClick(Point localPt) {
    // Check children in reverse order (front to back)
    for (auto it = mChildren.rbegin(); it != mChildren.rend(); ++it) {
        if (YGNodeStyleGetDisplay((*it)->yogaNode()) == YGDisplayNone) continue;
        Rect childFrame = (*it)->absoluteFrame();
        if (PtInRect(localPt, &childFrame)) {
            if ((*it)->handleClick(localPt)) {
                return true;
            }
        }
    }
    // Check if container itself has an onClick handler
    Rect bounds = absoluteFrame();
    if (mOnClick && PtInRect(localPt, &bounds)) {
        mOnClick();
        return true;
    }
    return false;
}

void ContainerView::handleDrag(Point localPt) {
    for (auto it = mChildren.rbegin(); it != mChildren.rend(); ++it) {
        if (YGNodeStyleGetDisplay((*it)->yogaNode()) == YGDisplayNone) continue;
        (*it)->handleDrag(localPt);
    }
}

void ContainerView::handleMouseUp(Point localPt) {
    for (auto it = mChildren.rbegin(); it != mChildren.rend(); ++it) {
        if (YGNodeStyleGetDisplay((*it)->yogaNode()) == YGDisplayNone) continue;
        (*it)->handleMouseUp(localPt);
    }
}

void ContainerView::createControls(WindowPtr window, const Rect& bounds) {
    for (auto& child : mChildren) {
        if (YGNodeStyleGetDisplay(child->yogaNode()) == YGDisplayNone) continue;
        Rect childBounds = childAbsoluteFrame(child.get(), bounds);
        child->createControls(window, childBounds);
    }
}

void ContainerView::destroyControls() {
    for (auto& child : mChildren) {
        child->destroyControls();
    }
}

void ContainerView::updateControlBounds(const Rect& bounds) {
    for (auto& child : mChildren) {
        if (YGNodeStyleGetDisplay(child->yogaNode()) == YGDisplayNone) continue;
        Rect childBounds = childAbsoluteFrame(child.get(), bounds);
        child->updateControlBounds(childBounds);
    }
}

// ============================================================================
// VStackView
// ============================================================================

VStackView::VStackView(ViewList children, float spacing)
    : ContainerView(std::move(children))
{
    YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionColumn);
    YGNodeStyleSetGap(mYogaNode, YGGutterAll, spacing);
}

// ============================================================================
// HStackView
// ============================================================================

HStackView::HStackView(ViewList children, float spacing)
    : ContainerView(std::move(children))
{
    YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionRow);
    YGNodeStyleSetGap(mYogaNode, YGGutterAll, spacing);
}

// ============================================================================
// SpacerView
// ============================================================================

SpacerView::SpacerView() {
    YGNodeStyleSetFlexGrow(mYogaNode, 1.0f);
}

void SpacerView::draw(const Rect& parentBounds) {
    // Spacer draws nothing
}

} // namespace ClassicUI

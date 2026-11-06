#include <yoga/Yoga.h>

#include <cstdint>
#include <vector>

struct StubYGNode {
    float width = 0;
    float height = 0;
    float left = 0;
    float top = 0;
    float flexGrow = 0;
    YGFlexDirection flexDirection = YGFlexDirectionColumn;
    float gap = 0;
    std::vector<YGNodeRef> children;
};

extern "C" {

YGNodeRef YGNodeNew(void) {
    return reinterpret_cast<YGNodeRef>(new StubYGNode());
}

YGNodeRef YGNodeNewWithConfig(YGConfigConstRef) {
    return YGNodeNew();
}

void YGNodeFree(YGNodeRef node) {
    delete reinterpret_cast<StubYGNode*>(node);
}

void YGNodeFreeRecursive(YGNodeRef node) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (!n) return;
    for (auto child : n->children) {
        YGNodeFreeRecursive(child);
    }
    YGNodeFree(node);
}

void YGNodeInsertChild(YGNodeRef node, YGNodeRef child, size_t index) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (!n) return;
    if (index > n->children.size()) index = static_cast<uint32_t>(n->children.size());
    n->children.insert(n->children.begin() + index, child);
}

size_t YGNodeGetChildCount(YGNodeConstRef node) {
    auto* n = reinterpret_cast<const StubYGNode*>(node);
    return n ? n->children.size() : 0;
}

void YGNodeStyleSetWidth(YGNodeRef node, float width) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (n) n->width = width;
}

void YGNodeStyleSetHeight(YGNodeRef node, float height) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (n) n->height = height;
}

void YGNodeStyleSetPadding(YGNodeRef, YGEdge, float) {
    // ignore padding in stub
}

void YGNodeStyleSetFlexDirection(YGNodeRef node, YGFlexDirection dir) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (n) n->flexDirection = dir;
}

void YGNodeStyleSetGap(YGNodeRef node, YGGutter, float gap) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (n) n->gap = gap;
}

void YGNodeStyleSetFlexGrow(YGNodeRef node, float flexGrow) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (n) n->flexGrow = flexGrow;
}

float YGNodeLayoutGetLeft(YGNodeConstRef node) {
    auto* n = reinterpret_cast<const StubYGNode*>(node);
    return n ? n->left : 0;
}

float YGNodeLayoutGetTop(YGNodeConstRef node) {
    auto* n = reinterpret_cast<const StubYGNode*>(node);
    return n ? n->top : 0;
}

float YGNodeLayoutGetWidth(YGNodeConstRef node) {
    auto* n = reinterpret_cast<const StubYGNode*>(node);
    return n ? n->width : 0;
}

float YGNodeLayoutGetHeight(YGNodeConstRef node) {
    auto* n = reinterpret_cast<const StubYGNode*>(node);
    return n ? n->height : 0;
}

void YGNodeCalculateLayout(
    YGNodeRef node,
    float availableWidth,
    float availableHeight,
    YGDirection) {
    auto* n = reinterpret_cast<StubYGNode*>(node);
    if (!n) return;
    // Set root size to available if unspecified
    if (n->width == 0) n->width = availableWidth;
    if (n->height == 0) n->height = availableHeight;

    float cursor = 0;
    for (auto childRef : n->children) {
        auto* c = reinterpret_cast<StubYGNode*>(childRef);
        if (!c) continue;
        c->left = n->flexDirection == YGFlexDirectionRow ? cursor : 0;
        c->top = n->flexDirection == YGFlexDirectionColumn ? cursor : 0;
        cursor += (n->flexDirection == YGFlexDirectionRow ? c->width : c->height) + n->gap;
    }
}

// Stubs for APIs we don't use
void YGNodeRemoveChild(YGNodeRef, YGNodeRef) {}
void YGNodeMarkDirty(YGNodeRef) {}
bool YGNodeIsDirty(YGNodeConstRef) { return false; }
YGConfigRef YGConfigNew(void) { return nullptr; }
void YGConfigFree(YGConfigRef) {}

} // extern "C"

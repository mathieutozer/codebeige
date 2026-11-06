/*
 * SplitView.h - Resizable multi-pane split layout
 *
 * A container that arranges N child panes horizontally with draggable
 * dividers between them. Each pane can have min/max width constraints.
 * The user can grab any divider and drag to resize the adjacent panes.
 *
 * Example usage:
 *
 *   auto sidebar = MakeListView()->setItems({"Item 1", "Item 2"});
 *   auto content = Text("Content area");
 *   auto inspector = Text("Inspector");
 *
 *   auto split = MakeSplitView({
 *       SplitPane(sidebar, 150, 80, 250),    // 150px initial, min 80, max 250
 *       SplitPane(content),                   // Flexible, fills remaining space
 *       SplitPane(inspector, 120, 80, 200),   // 120px initial, min 80, max 200
 *   });
 */

#pragma once

#include "ClassicUI.h"

namespace ClassicUI {

// ============================================================================
// SplitPane - Configuration for one pane in a SplitView
// ============================================================================

struct SplitPaneConfig {
  ViewPtr view;
  float initialWidth = 0;  // 0 = flexible (fills remaining space)
  float minWidth = 50;
  float maxWidth = 10000;

  SplitPaneConfig(ViewPtr v, float initial = 0, float min = 50, float max = 10000)
    : view(std::move(v)), initialWidth(initial), minWidth(min), maxWidth(max) {}
};

// Convenience factory
inline SplitPaneConfig SplitPane(
  ViewPtr view, float initialWidth = 0, float minWidth = 50, float maxWidth = 10000)
{
  return SplitPaneConfig(std::move(view), initialWidth, minWidth, maxWidth);
}

// ============================================================================
// SplitView - Multi-pane resizable container
// ============================================================================

class SplitView : public ContainerView {
public:
  SplitView();

  // Add a pane with configuration
  void addPane(SplitPaneConfig config);

  // Override draw to add dividers
  void draw(const Rect& parentBounds) override;

  // Override click handling for divider dragging
  bool handleClick(Point localPt) override;

  // Divider configuration
  SplitView& dividerWidth(int width);
  int dividerWidth() const { return mDividerWidth; }

  const char* viewTypeName() const override { return "SplitView"; }

private:
  struct PaneInfo {
    ViewPtr view;
    float width;       // Current width (updated during drag)
    float minWidth;
    float maxWidth;
    bool isFlexible;   // true if this pane fills remaining space
  };

  std::vector<PaneInfo> mPanes;
  int mDividerWidth = 1;

  // Drag state
  int mDragDividerIndex = -1;  // Which divider is being dragged (-1 = none)
  int mDragStartX = 0;
  float mDragStartLeftWidth = 0;
  float mDragStartRightWidth = 0;

  static constexpr int kDividerHitWidth = 6;

  void updatePaneLayout();
  int dividerIndexAtPoint(Point pt) const;
  float dividerXPosition(int dividerIndex) const;
  void handleDividerDrag(int dividerIndex, Point startPt);
};

// ============================================================================
// Factory functions
// ============================================================================

inline std::shared_ptr<SplitView> MakeSplitView(
  std::vector<SplitPaneConfig> panes)
{
  auto view = std::make_shared<SplitView>();
  for (auto& pane : panes) {
    view->addPane(std::move(pane));
  }
  return view;
}

} // namespace ClassicUI

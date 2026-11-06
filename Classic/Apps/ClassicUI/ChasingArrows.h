/*
 * ChasingArrows - Animated loading spinner
 *
 * Port of PowerPlant's LGAChasingArrowsImp. Draws a 16x16 pixel
 * animation of arrows chasing around a loop, used as a loading
 * indicator during async operations.
 *
 * Usage:
 *   auto* spinner = viewAs<ChasingArrowsView>(view, "ChasingArrows");
 *   spinner->startAnimating();  // Begin spinning
 *   // ... async work ...
 *   spinner->stopAnimating();   // Stop spinning
 */

#pragma once

#include "View.h"

#include <memory>

namespace ClassicUI {

class ChasingArrowsView : public View {
public:
  ChasingArrowsView();
  ~ChasingArrowsView() override;

  void draw(const Rect& parentBounds) override;

  const char* viewTypeName() const override { return "ChasingArrows"; }

  // Animation control
  void startAnimating();
  void stopAnimating();
  bool isAnimating() const { return mAnimating; }

private:
  int mCurrentFrame = 0;
  bool mAnimating = false;
  size_t mTaskHandle = 0;
  unsigned long mLastTick = 0;

  static constexpr short kSize = 16;
  static constexpr int kNumFrames = 8;
  static constexpr int kTickDelay = 5;  // ~83ms between frames
};

// Factory function
inline std::shared_ptr<ChasingArrowsView> ChasingArrows() {
  return std::make_shared<ChasingArrowsView>();
}

} // namespace ClassicUI

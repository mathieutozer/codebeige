/*
 * ProgressBar - GA-styled progress bar
 *
 * Beveled track with gradient fill showing progress from 0.0 to 1.0.
 * Supports determinate (gradient fill with end-caps) and indeterminate
 * (animated barber-pole pattern) modes.
 */

#pragma once

#include "View.h"

#include <memory>

namespace ClassicUI {

class ProgressBarView : public View {
public:
  ProgressBarView(float value = 0.0f);
  ~ProgressBarView() override;

  void draw(const Rect& parentBounds) override;

  const char* viewTypeName() const override { return "ProgressBar"; }

  float value() const { return mValue; }
  void setValue(float v);

  bool isIndeterminate() const { return mIndeterminate; }
  void setIndeterminate(bool indeterminate);

  void startAnimating();
  void stopAnimating();
  bool isAnimating() const { return mAnimating; }

private:
  void drawDeterminate(const Rect& track);
  void drawIndeterminate(const Rect& track);
  void drawBackground(const Rect& track, short fillWidth);

  float mValue;  // 0.0 to 1.0
  bool mIndeterminate = false;
  int mAnimFrame = 0;
  bool mAnimating = false;
  size_t mTaskHandle = 0;
  unsigned long mLastTick = 0;

  static constexpr short kBarHeight = 14;
  static constexpr int kNumAnimFrames = 4;
  static constexpr int kTickDelay = 3;
};

// Factory function
inline std::shared_ptr<ProgressBarView> ProgressBar(float value = 0.0f) {
  return std::make_shared<ProgressBarView>(value);
}

} // namespace ClassicUI

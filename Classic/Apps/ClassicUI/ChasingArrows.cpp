/*
 * ChasingArrows - Animated loading spinner implementation
 *
 * Port of PowerPlant's LGAChasingArrowsImp. Draws a 16x16 pixel
 * animation with 8 frames, driven by RunLoop repeating tasks.
 */

#include "ChasingArrows.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"
#include "RunLoop.h"

#include <Quickdraw.h>
#include <Events.h>

namespace ClassicUI {

// Pixel data: -1 = transparent, 13 = black (colorRamp_Black)
// Each frame is 16 rows x 16 columns.
// Extracted from PowerPlant's LGAChasingArrowsImp sArrowMatrix.

static const signed char kTransparent = -1;
static const signed char kBlack = 13;

// Use short aliases for readability
#define _ kTransparent
#define B kBlack

// Frame 0: arrows pointing up and down
static const signed char sFrame0[16][16] = {
  {_,_,_,_,_,_,_,B,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,B,B,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,B,B,_,B,B,_,_,_,_,_,_,_},
  {_,_,_,B,_,_,_,B,_,_,_,_,_,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,_,_,_,_,_,B,_,_,_,B,_,_,_},
  {_,_,_,_,_,_,_,B,B,_,B,B,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,B,B,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,B,_,_,_,_,_,_,_},
};

// Frame 1: rotated ~45 degrees clockwise
static const signed char sFrame1[16][16] = {
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,B,_,_,_,_,_},
  {_,_,_,_,B,B,_,_,B,B,B,B,_,_,_,_},
  {_,_,_,B,_,_,_,_,B,_,_,_,_,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,_,_,_,_,B,_,_,_,_,B,_,_,_},
  {_,_,_,_,B,B,B,B,_,_,B,B,_,_,_,_},
  {_,_,_,_,_,B,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
};

// Frame 2
static const signed char sFrame2[16][16] = {
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,B,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,B,B,B,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,B,B,B,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,B,B,B,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,B,B,B,_,_,_,_,B,B,_,_,_,_},
  {_,_,_,B,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
};

// Frame 3
static const signed char sFrame3[16][16] = {
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,B,B,_,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,B,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,B,B,B,_},
  {_,_,_,_,_,_,_,_,_,_,_,B,B,B,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,B,B,B,_,_,_,_,_,_,_,_,_,_,_},
  {_,B,B,B,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,B,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,B,B,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
};

// Frame 4: arrows pointing left and right
static const signed char sFrame4[16][16] = {
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,B,B,_,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,B,B,B,_,_,_,_,_,_,_,B,B,B,B,B},
  {B,B,B,B,B,_,_,_,_,_,_,_,B,B,B,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,B,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
};

// Frame 5
static const signed char sFrame5[16][16] = {
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,B,_,_,_,_,B,B,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,B,B,B,_,_,_,_,_,_,_,B,B,B,B,B},
  {B,B,B,B,B,_,_,_,_,_,_,_,B,B,B,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,B,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
};

// Frame 6
static const signed char sFrame6[16][16] = {
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,B,B,B,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,B,B,_,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,B,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,B,B,B,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,B,B,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,B,B,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,B,B,B,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,B,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,B,B,B,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
};

// Frame 7
static const signed char sFrame7[16][16] = {
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,B,_,_,_,_,_,_},
  {_,_,B,B,B,B,_,_,_,_,B,B,_,_,_,_},
  {_,_,_,B,B,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,_,B,B,_,_,_,_,_,_,_,B,_,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,B,_,_,_,_,_,_,_,_,_,_,B,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,B,B,_,_,_},
  {_,_,_,B,_,_,_,_,_,_,_,B,B,_,_,_},
  {_,_,_,_,B,B,_,_,_,_,B,B,B,B,_,_},
  {_,_,_,_,_,_,B,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
  {_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_},
};

#undef _
#undef B

// Array of all frames for indexed access
static const signed char (*sFrames[8])[16] = {
  sFrame0, sFrame1, sFrame2, sFrame3,
  sFrame4, sFrame5, sFrame6, sFrame7,
};

ChasingArrowsView::ChasingArrowsView() {
  YGNodeStyleSetWidth(mYogaNode, kSize);
  YGNodeStyleSetHeight(mYogaNode, kSize);
}

ChasingArrowsView::~ChasingArrowsView() {
  stopAnimating();
}

void ChasingArrowsView::draw(const Rect& parentBounds) {
  Rect bounds = absoluteFrame();

  PenNormal();

  // Erase previous position if layout changed
  if (layoutChanged()) {
    Rect prevFrame = previousFrame();
    if (prevFrame.right > prevFrame.left && prevFrame.bottom > prevFrame.top) {
      EraseRect(&prevFrame);
    }
    clearLayoutChanged();
  }
  EraseRect(&bounds);

  // Draw current frame pixel by pixel
  const signed char (*frame)[16] = sFrames[mCurrentFrame];
  RGBColor black = GA::GetColor(GA::kBlack);

  for (short row = 0; row < kSize; row++) {
    for (short col = 0; col < kSize; col++) {
      if (frame[row][col] >= 0) {
        GA::PaintColorPixel(
          bounds.left + col,
          bounds.top + row,
          black
        );
      }
    }
  }

  ForeColor(blackColor);
  clearNeedsRedraw();
}

void ChasingArrowsView::startAnimating() {
  if (mAnimating) return;

  mAnimating = true;
  mCurrentFrame = 0;
  mLastTick = TickCount();

  mTaskHandle = RunLoop::shared().addRepeatingTask([this]() {
    unsigned long now = TickCount();
    if (now <= mLastTick + kTickDelay) return;

    mLastTick = now;
    mCurrentFrame = (mCurrentFrame + 1) % kNumFrames;
    setNeedsRedraw();
  });
}

void ChasingArrowsView::stopAnimating() {
  if (!mAnimating) return;

  RunLoop::shared().removeRepeatingTask(mTaskHandle);
  mTaskHandle = 0;
  mAnimating = false;
  mCurrentFrame = 0;
  setNeedsRedraw();
}

} // namespace ClassicUI

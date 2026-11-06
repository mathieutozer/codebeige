/*
 * ProgressBar - Implementation
 *
 * GA appearance matching PowerPlant's LGAProgressBarImp:
 * - Border: Gray5 top-left bevel (offset 0,0,1,1), White bottom-right (offset 1,1,0,0)
 * - Black inner frame (1px inset)
 * - Determinate: gradient fill with left/right 3D end-caps
 * - Indeterminate: tiled barber-pole pattern with animation
 * - Background: Gray7/Gray2 edge lines, Gray4 fill
 */

#include "ProgressBar.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"
#include "RunLoop.h"

#include <Quickdraw.h>
#include <Events.h>

namespace ClassicUI {

// Indeterminate barber-pole pattern (10 rows x 16 columns)
// Matching PowerPlant's sIndeterRender. Values are GA color ramp indices.
static const signed char sIndeterPattern[10][16] = {
  { 10, 10, 14, 14, 14, 14, 14, 14, 14, 14, 10, 10, 10, 10, 10, 10 },
  {  8,  8,  8, 10, 10, 10, 10, 10, 10, 10, 10,  8,  8,  8,  8,  8 },
  {  5,  5,  5,  5,  8,  8,  8,  8,  8,  8,  8,  8,  5,  5,  5,  5 },
  {  2,  2,  2,  2,  2,  5,  5,  5,  5,  5,  5,  5,  5,  2,  2,  2 },
  {  0,  0,  0,  0,  0,  0,  3,  3,  3,  3,  3,  3,  3,  3,  0,  0 },
  {  2,  2,  2,  2,  2,  2,  2,  5,  5,  5,  5,  5,  5,  5,  5,  2 },
  {  4,  4,  4,  4,  4,  4,  4,  4,  8,  8,  8,  8,  8,  8,  8,  8 },
  { 10,  6,  6,  6,  6,  6,  6,  6,  6, 10, 10, 10, 10, 10, 10, 10 },
  { 14, 14,  8,  8,  8,  8,  8,  8,  8,  8, 14, 14, 14, 14, 14, 14 },
  { 12, 12, 12, 10, 10, 10, 10, 10, 10, 10, 10, 12, 12, 12, 12, 12 },
};

ProgressBarView::ProgressBarView(float value)
    : mValue(value)
{
  if (mValue < 0.0f) mValue = 0.0f;
  if (mValue > 1.0f) mValue = 1.0f;

  YGNodeStyleSetHeight(mYogaNode, kBarHeight);
}

ProgressBarView::~ProgressBarView() {
  stopAnimating();
}

void ProgressBarView::draw(const Rect& parentBounds) {
  Rect bounds = absoluteFrame();

  // Clamp to kBarHeight, centered vertically if Yoga allocated more
  short allocatedHeight = bounds.bottom - bounds.top;
  if (allocatedHeight > kBarHeight) {
    short offset = (allocatedHeight - kBarHeight) / 2;
    bounds.top += offset;
    bounds.bottom = bounds.top + kBarHeight;
  }

  PenNormal();

  // Outer bevel: Gray5 top-left, White bottom-right
  // Use offsets to prevent corner overlap
  GA::SetForeColor(GA::kGray5);
  GA::TopLeftSide(bounds, 0, 0, 1, 1);
  GA::SetForeColor(GA::kWhite);
  GA::BottomRightSide(bounds, 1, 1, 0, 0);

  // Black inner frame (1px inset)
  Rect innerFrame = bounds;
  InsetRect(&innerFrame, 1, 1);
  ForeColor(blackColor);
  FrameRect(&innerFrame);

  // Track area (2px inset from outer bounds)
  Rect trackRect = bounds;
  InsetRect(&trackRect, 2, 2);

  if (mIndeterminate) {
    drawIndeterminate(trackRect);
  } else {
    drawDeterminate(trackRect);
  }

  ForeColor(blackColor);
  clearNeedsRedraw();
}

void ProgressBarView::drawDeterminate(const Rect& track) {
  short trackWidth = track.right - track.left;
  short fillWidth = static_cast<short>(trackWidth * mValue);

  // Draw filled portion with vertical gradient
  if (fillWidth > 0) {
    static const short gradientColors[10] = {
      GA::kGray10, GA::kGray8, GA::kGray5, GA::kGray3, GA::kGray1,
      GA::kGray3, GA::kGray5, GA::kGray8, GA::kGray10, GA::kGray12
    };

    short trackHeight = track.bottom - track.top;
    for (short y = 0; y < trackHeight && y < 10; y++) {
      GA::SetForeColor(gradientColors[y]);
      MoveTo(track.left, track.top + y);
      LineTo(track.left + fillWidth - 1, track.top + y);
    }

    // Left end-cap (2 columns) — drawn when fill >= 2px
    if (fillWidth >= 2) {
      // Column 0: Gray8 vertical line
      GA::SetForeColor(GA::kGray8);
      MoveTo(track.left, track.top);
      LineTo(track.left, track.bottom - 1);

      // Column 1: pixel-by-pixel gradient
      static const short leftCapCol1[10] = {
        GA::kGray8, GA::kGray5, GA::kGray3, GA::kGray1, GA::kGray1,
        GA::kGray1, GA::kGray3, GA::kGray5, GA::kGray8, GA::kGray10
      };
      short trackHeight2 = track.bottom - track.top;
      for (short y = 0; y < trackHeight2 && y < 10; y++) {
        RGBColor c = GA::GetColor(leftCapCol1[y]);
        GA::PaintColorPixel(track.left + 1, track.top + y, c);
      }
    }

    // Right end-cap (4 columns) — drawn when fill >= 6px
    if (fillWidth >= 6) {
      short rightEdge = track.left + fillWidth - 1;

      // Rightmost column (col 0 from right): Black vertical line
      ForeColor(blackColor);
      MoveTo(rightEdge, track.top);
      LineTo(rightEdge, track.bottom - 1);

      // Column -1: Gray12 line, Gray10 at top
      GA::SetForeColor(GA::kGray12);
      MoveTo(rightEdge - 1, track.top);
      LineTo(rightEdge - 1, track.bottom - 1);
      RGBColor gray10Color = GA::GetColor(GA::kGray10);
      GA::PaintColorPixel(rightEdge - 1, track.top, gray10Color);

      // Column -2: Gray10 line, Gray8 at row 1, Gray12 at row 9
      GA::SetForeColor(GA::kGray10);
      MoveTo(rightEdge - 2, track.top);
      LineTo(rightEdge - 2, track.bottom - 1);
      RGBColor gray8Color = GA::GetColor(GA::kGray8);
      GA::PaintColorPixel(rightEdge - 2, track.top + 1, gray8Color);
      if (track.bottom - track.top >= 10) {
        RGBColor gray12Color = GA::GetColor(GA::kGray12);
        GA::PaintColorPixel(rightEdge - 2, track.top + 9, gray12Color);
      }

      // Column -3: pixel gradient
      static const short rightCapCol3[10] = {
        GA::kGray10, GA::kGray8, GA::kGray5, GA::kGray3, GA::kGray3,
        GA::kGray3, GA::kGray5, GA::kGray8, GA::kGray10, GA::kGray12
      };
      short trackHeight3 = track.bottom - track.top;
      for (short y = 0; y < trackHeight3 && y < 10; y++) {
        RGBColor c = GA::GetColor(rightCapCol3[y]);
        GA::PaintColorPixel(rightEdge - 3, track.top + y, c);
      }
    }
  }

  // Draw unfilled background
  drawBackground(track, fillWidth);
}

void ProgressBarView::drawIndeterminate(const Rect& track) {
  short offset = mAnimFrame * 4;
  short trackHeight = track.bottom - track.top;

  for (short y = 0; y < trackHeight && y < 10; y++) {
    for (short x = track.left; x < track.right; x++) {
      short patCol = ((x - track.left) + offset) % 16;
      GA::SetForeColor(sIndeterPattern[y][patCol]);
      MoveTo(x, track.top + y);
      LineTo(x, track.top + y);
    }
  }
}

void ProgressBarView::drawBackground(const Rect& track, short fillWidth) {
  short trackWidth = track.right - track.left;
  if (fillWidth >= trackWidth) return;

  short bgLeft = track.left + fillWidth;

  // Gray7 vertical line at left edge of unfilled area
  GA::SetForeColor(GA::kGray7);
  MoveTo(bgLeft, track.top);
  LineTo(bgLeft, track.bottom - 1);

  // Gray7 horizontal line at top of unfilled area
  MoveTo(bgLeft, track.top);
  LineTo(track.right - 1, track.top);

  // Gray2 horizontal line at bottom of unfilled area
  GA::SetForeColor(GA::kGray2);
  MoveTo(bgLeft, track.bottom - 1);
  LineTo(track.right - 1, track.bottom - 1);

  // Gray4 pixel at top-right corner
  RGBColor gray4Color = GA::GetColor(GA::kGray4);
  GA::PaintColorPixel(track.right - 1, track.top, gray4Color);

  // Gray4 fill for the main unfilled area (inset from edge lines)
  if (bgLeft + 1 < track.right && track.top + 1 < track.bottom - 1) {
    Rect bgRect;
    bgRect.left = bgLeft + 1;
    bgRect.top = track.top + 1;
    bgRect.right = track.right;
    bgRect.bottom = track.bottom - 1;
    GA::SetForeColor(GA::kGray4);
    PaintRect(&bgRect);
  }
}

void ProgressBarView::setValue(float v) {
  if (v < 0.0f) v = 0.0f;
  if (v > 1.0f) v = 1.0f;
  if (mValue != v) {
    mValue = v;
    setNeedsRedraw();
  }
}

void ProgressBarView::setIndeterminate(bool indeterminate) {
  if (mIndeterminate != indeterminate) {
    mIndeterminate = indeterminate;
    if (indeterminate) {
      startAnimating();
    } else {
      stopAnimating();
    }
    setNeedsRedraw();
  }
}

void ProgressBarView::startAnimating() {
  if (mAnimating) return;

  mAnimating = true;
  mAnimFrame = 0;
  mLastTick = TickCount();

  mTaskHandle = RunLoop::shared().addRepeatingTask([this]() {
    unsigned long now = TickCount();
    if (now <= mLastTick + kTickDelay) return;

    mLastTick = now;
    mAnimFrame = (mAnimFrame + 1) % kNumAnimFrames;
    setNeedsRedraw();
  });
}

void ProgressBarView::stopAnimating() {
  if (!mAnimating) return;

  RunLoop::shared().removeRepeatingTask(mTaskHandle);
  mTaskHandle = 0;
  mAnimating = false;
  mAnimFrame = 0;
  setNeedsRedraw();
}

} // namespace ClassicUI

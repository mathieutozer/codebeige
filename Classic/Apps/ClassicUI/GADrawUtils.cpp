/*
 * GADrawUtils - Implementation
 *
 * Bevel drawing matches PowerPlant's UGraphicUtils::TopLeftSide
 * and BottomRightSide exactly.
 */

#include "GADrawUtils.h"

namespace ClassicUI { namespace GA {

void TopLeftSide(const Rect& rect, short topOff, short leftOff,
                 short bottomOff, short rightOff) {
  // Left edge: from bottom-left up to top-left
  MoveTo(rect.left + leftOff, rect.bottom - 1 - bottomOff);
  LineTo(rect.left + leftOff, rect.top + topOff);

  // Top edge: from top-left to top-right
  LineTo(rect.right - 1 - rightOff, rect.top + topOff);
}

void BottomRightSide(const Rect& rect, short topOff, short leftOff,
                     short bottomOff, short rightOff) {
  // Bottom edge: from bottom-left to bottom-right
  MoveTo(rect.left + leftOff, rect.bottom - 1 - bottomOff);
  LineTo(rect.right - 1 - rightOff, rect.bottom - 1 - bottomOff);

  // Right edge: from bottom-right up to top-right
  LineTo(rect.right - 1 - rightOff, rect.top + topOff);
}

void PaintColorPixel(short h, short v, const RGBColor& color) {
  RGBForeColor(&color);
  MoveTo(h, v);
  LineTo(h, v);
}

}} // namespace ClassicUI::GA

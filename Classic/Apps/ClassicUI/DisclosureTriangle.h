/*
 * DisclosureTriangle - Pixel-map based GA disclosure triangle drawing
 *
 * Port of PowerPlant's LGADisclosureTriangleImp pixel-map approach.
 * Draws each pixel individually using GA::PaintColorPixel, which works
 * in all 3 environments: real 68k Mac, Swift mock renderer, and test shim.
 */

#pragma once

#include <Quickdraw.h>

namespace ClassicUI {

enum TriangleState {
  kTriEnabledRight,
  kTriEnabledDown,
  kTriPressedRight,
  kTriPressedDown,
  kTriDisabledRight,
  kTriDisabledDown,
  kTriEnabledLeft,
  kTriPressedLeft,
  kTriIntermediateRight,
  kTriIntermediateLeft,
  // B&W variants
  kTriBWRight,
  kTriBWDown,
  kTriBWLeft,
};

// Draw a 12x12 disclosure triangle at the given position.
// The triangle is drawn using PaintColorPixel for each visible pixel.
void drawGADisclosureTriangle(int x, int y, TriangleState state);

} // namespace ClassicUI

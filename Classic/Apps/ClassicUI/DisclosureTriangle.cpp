/*
 * DisclosureTriangle.cpp - Pixel-map based GA disclosure triangle drawing
 *
 * Pixel maps ported from PowerPlant's LGADisclosureTriangleImp, adjusted
 * to match reference screenshots pixel-for-pixel.
 */

#include "DisclosureTriangle.h"
#include "GADrawUtils.h"

namespace ClassicUI {

// Color indices into the triangle color table
enum TriColor : int8_t {
  N = -1,  // Transparent (skip)
  B = 0,   // Black
  P1 = 1,  // Light purple
  P2 = 2,  // Medium purple
  P3 = 3,  // Dark purple
  S = 4,   // Shadow (Gray5)
  P4 = 5,  // Darkest purple (pressed states)
  G5 = 6,  // Gray5 (disabled fill)
  G8 = 7,  // Gray8 (disabled shadow)
  W = 8,   // White (pressed highlight)
};

// 16-bit RGBColor values for triangle rendering
static const RGBColor kTriColors[] = {
  {     0,     0,     0 },  // B  → (  0,  0,  0) Black
  { 52428, 52428, 65535 },  // P1 → (204,204,255) Light purple
  { 39321, 39321, 65535 },  // P2 → (153,153,255) Medium purple
  { 26214, 26214, 52171 },  // P3 → (102,102,203) Dark purple (matches ref)
  { 43690, 43690, 43690 },  // S  → (170,170,170) Gray5
  { 13107, 13107, 39321 },  // P4 → ( 51, 51,153) Darkest purple
  { 43690, 43690, 43690 },  // G5 → (170,170,170) Gray5 (disabled)
  { 30583, 30583, 30583 },  // G8 → (119,119,119) Gray8
  { 65535, 65535, 65535 },  // W  → (255,255,255) White
};

// ============================================================================
// Pixel Maps (12x12, N = transparent)
// ============================================================================

// Enabled Right (matches Undisclosed.png reference)
static const int8_t kEnabledRight[144] = {
  N, N, N, N, B,  N,  N,  N,  N,  N,  N,  N,
  N, N, N, N, B,  B,  N,  N,  N,  N,  N,  N,
  N, N, N, N, B, P1,  B,  N,  N,  N,  N,  N,
  N, N, N, N, B, P1, P1,  B,  N,  N,  N,  N,
  N, N, N, N, B, P1, P2, P1,  B,  N,  N,  N,
  N, N, N, N, B, P1, P2, P2, P2,  B,  N,  N,
  N, N, N, N, B, P1, P2, P3,  B,  S,  S,  N,
  N, N, N, N, B, P1, P3,  B,  S,  S,  N,  N,
  N, N, N, N, B, P2,  B,  S,  S,  N,  N,  N,
  N, N, N, N, B,  B,  S,  S,  N,  N,  N,  N,
  N, N, N, N, B,  S,  S,  N,  N,  N,  N,  N,
  N, N, N, N, N,  S,  N,  N,  N,  N,  N,  N,
};

// Enabled Down (matches Disclosed.png reference)
static const int8_t kEnabledDown[144] = {
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  B,  B,  B,  B,  B,  B,  B,  B,  B,  B,  B,  N,
  N,  B, P1, P1, P1, P1, P1, P1, P2,  B,  S,  S,
  N,  N,  B, P1, P2, P2, P2, P3,  B,  S,  S,  N,
  N,  N,  N,  B, P1, P2, P3,  B,  S,  S,  N,  N,
  N,  N,  N,  N,  B, P2,  B,  S,  S,  N,  N,  N,
  N,  N,  N,  N,  N,  B,  S,  S,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  S,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
};

// Pressed Right (darker purple gradient)
static const int8_t kPressedRight[144] = {
  N, N, N, N, B,  N,  N,  N,  N,  N,  N,  N,
  N, N, N, N, B,  B,  N,  N,  N,  N,  N,  N,
  N, N, N, N, B, P2,  B,  N,  N,  N,  N,  N,
  N, N, N, N, B, P2, P2,  B,  N,  N,  N,  N,
  N, N, N, N, B, P2, P3, P2,  B,  N,  N,  N,
  N, N, N, N, B, P2, P3, P3, P3,  B,  N,  N,
  N, N, N, N, B, P2, P3, P4,  B,  S,  S,  N,
  N, N, N, N, B, P2, P4,  B,  S,  S,  N,  N,
  N, N, N, N, B, P3,  B,  S,  S,  N,  N,  N,
  N, N, N, N, B,  B,  S,  S,  N,  N,  N,  N,
  N, N, N, N, B,  S,  S,  N,  N,  N,  N,  N,
  N, N, N, N, N,  S,  N,  N,  N,  N,  N,  N,
};

// Pressed Down (darker purple gradient)
static const int8_t kPressedDown[144] = {
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  B,  B,  B,  B,  B,  B,  B,  B,  B,  B,  B,  N,
  N,  B, P2, P2, P2, P2, P2, P2, P3,  B,  S,  S,
  N,  N,  B, P2, P3, P3, P3, P4,  B,  S,  S,  N,
  N,  N,  N,  B, P2, P3, P4,  B,  S,  S,  N,  N,
  N,  N,  N,  N,  B, P3,  B,  S,  S,  N,  N,  N,
  N,  N,  N,  N,  N,  B,  S,  S,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  S,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
};

// Disabled Right (gray fill)
static const int8_t kDisabledRight[144] = {
  N, N, N, N, G8,  N,  N,  N,  N,  N,  N,  N,
  N, N, N, N, G8, G8,  N,  N,  N,  N,  N,  N,
  N, N, N, N, G8, G5, G8,  N,  N,  N,  N,  N,
  N, N, N, N, G8, G5, G5, G8,  N,  N,  N,  N,
  N, N, N, N, G8, G5, G5, G5, G8,  N,  N,  N,
  N, N, N, N, G8, G5, G5, G5, G5, G8,  N,  N,
  N, N, N, N, G8, G5, G5, G5, G8,  N,  N,  N,
  N, N, N, N, G8, G5, G5, G8,  N,  N,  N,  N,
  N, N, N, N, G8, G5, G8,  N,  N,  N,  N,  N,
  N, N, N, N, G8, G8,  N,  N,  N,  N,  N,  N,
  N, N, N, N, G8,  N,  N,  N,  N,  N,  N,  N,
  N, N, N, N, N,  N,  N,  N,  N,  N,  N,  N,
};

// Disabled Down (gray fill)
static const int8_t kDisabledDown[144] = {
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  G8, G8, G8, G8, G8, G8, G8, G8, G8, G8, G8,  N,
  N,  G8, G5, G5, G5, G5, G5, G5, G5, G8,  N,  N,
  N,  N,  G8, G5, G5, G5, G5, G5, G8,  N,  N,  N,
  N,  N,  N,  G8, G5, G5, G5, G8,  N,  N,  N,  N,
  N,  N,  N,  N,  G8, G5, G8,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  G8,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
};

// Enabled Left (mirror of Enabled Right)
static const int8_t kEnabledLeft[144] = {
  N,  N,  N,  N,  N,  N,  N,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  B,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  B, P1,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  B, P1, P1,  B,  N,  N,  N,  N,
  N,  N,  N,  B, P1, P2, P1,  B,  N,  N,  N,  N,
  N,  N,  B, P2, P2, P2, P1,  B,  N,  N,  N,  N,
  N,  S,  S,  B, P3, P2, P1,  B,  N,  N,  N,  N,
  N,  N,  S,  S,  B, P3, P1,  B,  N,  N,  N,  N,
  N,  N,  N,  S,  S,  B, P2,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  S,  S,  B,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  S,  S,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  S,  N,  N,  N,  N,  N,
};

// Pressed Left (mirror of Pressed Right)
static const int8_t kPressedLeft[144] = {
  N,  N,  N,  N,  N,  N,  N,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  B,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  B, P2,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  B, P2, P2,  B,  N,  N,  N,  N,
  N,  N,  N,  B, P2, P3, P2,  B,  N,  N,  N,  N,
  N,  N,  B, P3, P3, P3, P2,  B,  N,  N,  N,  N,
  N,  S,  S,  B, P4, P3, P2,  B,  N,  N,  N,  N,
  N,  N,  S,  S,  B, P4, P2,  B,  N,  N,  N,  N,
  N,  N,  N,  S,  S,  B, P3,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  S,  S,  B,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  S,  S,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  S,  N,  N,  N,  N,  N,
};

// Intermediate Right (half-rotated between right and down)
static const int8_t kIntermediateRight[144] = {
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  B,  B,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  B, P1,  B,  N,  N,  N,  N,  N,  N,
  N,  N,  B, P1, P1, P1,  B,  N,  N,  N,  N,  N,
  N,  N,  B, P1, P2, P2,  B,  N,  N,  N,  N,  N,
  N,  B, P1, P2, P2, P2, P2,  B,  N,  N,  N,  N,
  N,  N,  B, P1, P2, P3,  B,  S,  S,  N,  N,  N,
  N,  N,  N,  B, P2,  B,  S,  S,  N,  N,  N,  N,
  N,  N,  N,  N,  B,  B,  S,  S,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  S,  S,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  S,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
};

// Intermediate Left (mirror of Intermediate Right)
static const int8_t kIntermediateLeft[144] = {
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  B,  B,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  B, P1,  B,  N,  N,  N,
  N,  N,  N,  N,  N,  B, P1, P1, P1,  B,  N,  N,
  N,  N,  N,  N,  N,  B, P2, P2, P1,  B,  N,  N,
  N,  N,  N,  N,  B, P2, P2, P2, P2, P1,  B,  N,
  N,  N,  N,  S,  S,  B, P3, P2, P1,  B,  N,  N,
  N,  N,  N,  N,  S,  S,  B, P2,  B,  N,  N,  N,
  N,  N,  N,  N,  S,  S,  B,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  S,  S,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  S,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
};

// B&W Right
static const int8_t kBWRight[144] = {
  N, N, N, N, B,  N,  N,  N,  N,  N,  N,  N,
  N, N, N, N, B,  B,  N,  N,  N,  N,  N,  N,
  N, N, N, N, B,  W,  B,  N,  N,  N,  N,  N,
  N, N, N, N, B,  W,  W,  B,  N,  N,  N,  N,
  N, N, N, N, B,  W,  W,  W,  B,  N,  N,  N,
  N, N, N, N, B,  W,  W,  W,  W,  B,  N,  N,
  N, N, N, N, B,  W,  W,  W,  B,  N,  N,  N,
  N, N, N, N, B,  W,  W,  B,  N,  N,  N,  N,
  N, N, N, N, B,  W,  B,  N,  N,  N,  N,  N,
  N, N, N, N, B,  B,  N,  N,  N,  N,  N,  N,
  N, N, N, N, B,  N,  N,  N,  N,  N,  N,  N,
  N, N, N, N, N,  N,  N,  N,  N,  N,  N,  N,
};

// B&W Down
static const int8_t kBWDown[144] = {
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  B,  B,  B,  B,  B,  B,  B,  B,  B,  B,  B,  N,
  N,  B,  W,  W,  W,  W,  W,  W,  W,  B,  N,  N,
  N,  N,  B,  W,  W,  W,  W,  W,  B,  N,  N,  N,
  N,  N,  N,  B,  W,  W,  W,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  B,  W,  B,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  B,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
};

// B&W Left (mirror of B&W Right)
static const int8_t kBWLeft[144] = {
  N,  N,  N,  N,  N,  N,  N,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  B,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  B,  W,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  B,  W,  W,  B,  N,  N,  N,  N,
  N,  N,  N,  B,  W,  W,  W,  B,  N,  N,  N,  N,
  N,  N,  B,  W,  W,  W,  W,  B,  N,  N,  N,  N,
  N,  N,  N,  B,  W,  W,  W,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  B,  W,  W,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  B,  W,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  B,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  B,  N,  N,  N,  N,
  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,  N,
};

// ============================================================================
// State → pixel map lookup
// ============================================================================

static const int8_t* getPixelMap(TriangleState state) {
  switch (state) {
    case kTriEnabledRight:       return kEnabledRight;
    case kTriEnabledDown:        return kEnabledDown;
    case kTriPressedRight:       return kPressedRight;
    case kTriPressedDown:        return kPressedDown;
    case kTriDisabledRight:      return kDisabledRight;
    case kTriDisabledDown:       return kDisabledDown;
    case kTriEnabledLeft:        return kEnabledLeft;
    case kTriPressedLeft:        return kPressedLeft;
    case kTriIntermediateRight:  return kIntermediateRight;
    case kTriIntermediateLeft:   return kIntermediateLeft;
    case kTriBWRight:            return kBWRight;
    case kTriBWDown:             return kBWDown;
    case kTriBWLeft:             return kBWLeft;
    default:                     return kEnabledRight;
  }
}

// ============================================================================
// Drawing
// ============================================================================

void drawGADisclosureTriangle(int x, int y, TriangleState state) {
  const int8_t* pixmap = getPixelMap(state);
  for (int row = 0; row < 12; row++) {
    for (int col = 0; col < 12; col++) {
      int8_t ci = pixmap[row * 12 + col];
      if (ci >= 0) {
        GA::PaintColorPixel(
          static_cast<short>(x + col),
          static_cast<short>(y + row),
          kTriColors[ci]
        );
      }
    }
  }
}

} // namespace ClassicUI

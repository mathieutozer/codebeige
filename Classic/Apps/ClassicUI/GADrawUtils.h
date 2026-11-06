/*
 * GADrawUtils - Bevel drawing primitives for GA appearance
 *
 * Port of PowerPlant's UGraphicUtils bevel functions. These draw
 * the light/shadow edges that create the 3D appearance of GA controls.
 */

#pragma once

#include <Quickdraw.h>

namespace ClassicUI { namespace GA {

// Draw the top and left edges of a rectangle (light bevel).
// The offset parameters allow inset/outset adjustments on each side.
// Typical usage: TopLeftSide(rect, 0, 0, 0, 0) draws full edges.
void TopLeftSide(const Rect& rect, short topOff, short leftOff,
                 short bottomOff, short rightOff);

// Draw the bottom and right edges of a rectangle (shadow bevel).
void BottomRightSide(const Rect& rect, short topOff, short leftOff,
                     short bottomOff, short rightOff);

// Draw a single pixel at the given coordinates in the specified color.
void PaintColorPixel(short h, short v, const RGBColor& color);

}} // namespace ClassicUI::GA

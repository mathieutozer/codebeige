/*
 * GAColorRamp - 14-level grayscale color ramp for GA appearance
 *
 * Port of PowerPlant's UGAColorRamp. Provides a standard set of
 * grayscale colors used by all GA-styled controls for consistent
 * 3D beveled appearance on System 7+.
 */

#pragma once

#include <Quickdraw.h>

namespace ClassicUI { namespace GA {

// Color indices into the grayscale ramp
enum ColorIndex : short {
  kWhite  = 0,
  kGray1  = 1,   // 94% gray
  kGray2  = 2,   // 87% gray
  kGray3  = 3,   // 80% gray
  kGray4  = 4,   // 73% gray
  kGray5  = 5,   // 67% gray
  kGray6  = 6,   // 60% gray
  kGray7  = 7,   // 53% gray
  kGray8  = 8,   // 47% gray
  kGray9  = 9,   // 40% gray
  kGray10 = 10,  // 33% gray
  kGray11 = 11,  // 27% gray
  kGray12 = 12,  // 13% gray
  kBlack  = 13,
  kGrayA1 = 14,  // 20% gray (used by indeterminate progress bar)
  kGrayA2 = 15,  // ~7% gray (nearly black, used by disclosure triangles)
  kPurple1 = 16, // light purple
  kPurple2 = 17, // medium purple
  kPurple3 = 18, // dark purple
  kPurple4 = 19, // darkest purple
  kScrollOutline = 20,   // scrollbar outline/border (51,51,102)
  kScrollArrowFill = 21, // scrollbar arrow icon fill (163,163,215)
  kScrollGrooveDark = 22 // scrollbar thumb groove dark (102,102,153)
};

// Get the RGBColor for a ramp index
RGBColor GetColor(short index);

// Set QuickDraw foreground to a ramp color
void SetForeColor(short index);

// Set QuickDraw background to a ramp color
void SetBackColor(short index);

}} // namespace ClassicUI::GA

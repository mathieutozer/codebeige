/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#include <yoga/Yoga.h>

#include <yoga/algorithm/PixelGrid.h>
#include <cstdio>

#ifndef RELEASE_BUILD
__attribute__((constructor))
static void yogaCtorYGPixelGrid() {
  FILE* f = std::fopen("Unix:boot.log", "a");
  if (!f) f = std::fopen(":boot.log", "a");
  if (!f) f = std::fopen("boot.log", "a");
  if (f) {
    std::fprintf(f, "ctor: yoga YGPixelGrid.cpp\n");
    std::fclose(f);
  }
}
#endif

using namespace facebook;
using namespace facebook::yoga;

float YGRoundValueToPixelGrid(
    const double value,
    const double pointScaleFactor,
    const bool forceCeil,
    const bool forceFloor) {
  return yoga::roundValueToPixelGrid(
      value, pointScaleFactor, forceCeil, forceFloor);
}

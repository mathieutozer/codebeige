/*
 * GalleryReducer - the Gallery app's TCA reducer
 *
 * Hand-written app code, not generated: Generated/GalleryTCA.h is the
 * schema Code Beige regenerates from Gallery.beige (the state and the
 * actions), and this file gives each action its behavior, keeping the
 * status line's text current. main.cpp includes it and creates the
 * store from this reducer.
 */

#pragma once

#include "Generated/GalleryTCA.h"

inline TCA::Effect<GalleryAction> GalleryReducer(GalleryState& state, GalleryAction action) {
  REDUCE(GalleryAction, action)
      ON(TabChanged) {
          state.statusText = "Showing the " + act.title + " tab.";
          NONE;
      },
      ON(DateChanged) {
          state.statusText = "Picked " + std::to_string(act.day) + "/" + std::to_string(act.month) +
                             "/" + std::to_string(act.year) + ".";
          NONE;
      },
      ON(ListSelected) {
          state.statusText = "Selected " + act.row + ".";
          NONE;
      },
      ON(PopupChosen) {
          state.statusText = "Chose " + act.title + ".";
          NONE;
      },
  REDUCE_END(action);
}

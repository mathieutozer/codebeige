/*
 * RadioButton - Implementation
 *
 * Uses native Mac Toolbox radio button (procID=2, radioButProc).
 * Follows the same lifecycle pattern as Checkbox.
 */

#include "RadioButton.h"

#include <Controls.h>

#include <cstring>

namespace ClassicUI {

RadioButtonView::RadioButtonView(const std::string& label, bool initialValue,
                                 RadioCallback onChange)
    : mLabel(label)
    , mSelected(initialValue)
    , mOnChange(std::move(onChange))
{
  // Radio button has a 12px circle + 4px gap + text
  int width = label.length() * 7 + 20;
  if (width < 60) width = 60;

  YGNodeStyleSetWidth(mYogaNode, width);
  YGNodeStyleSetHeight(mYogaNode, kRadioHeight);
}

RadioButtonView::~RadioButtonView() {
  destroyControls();
}

void RadioButtonView::createControls(WindowPtr window, const Rect& bounds) {
  if (mControl) {
    destroyControls();
  }

  mWindow = window;

  // Convert label to Pascal string
  Str255 pstr;
  size_t len = mLabel.length();
  if (len > 255) len = 255;
  pstr[0] = len;
  std::memcpy(&pstr[1], mLabel.c_str(), len);

  // radioButProc = 2
  mControl = NewControl(
      window,
      &bounds,
      pstr,
      true,                   // visible
      mSelected ? 1 : 0,     // initial value
      0,                      // min
      1,                      // max
      2,                      // radioButProc = 2
      0                       // refCon
  );
}

void RadioButtonView::destroyControls() {
  if (mControl) {
    DisposeControl(mControl);
    mControl = nullptr;
  }
  mWindow = nullptr;
}

void RadioButtonView::updateControlBounds(const Rect& bounds) {
  if (mControl) {
    Rect currentBounds;
    currentBounds.left = (*mControl)->contrlRect.left;
    currentBounds.top = (*mControl)->contrlRect.top;
    currentBounds.right = (*mControl)->contrlRect.right;
    currentBounds.bottom = (*mControl)->contrlRect.bottom;

    if (bounds.left != currentBounds.left ||
        bounds.top != currentBounds.top) {
      MoveControl(mControl, bounds.left, bounds.top);
    }
    short newWidth = bounds.right - bounds.left;
    short newHeight = bounds.bottom - bounds.top;
    short curWidth = currentBounds.right - currentBounds.left;
    short curHeight = currentBounds.bottom - currentBounds.top;
    if (newWidth != curWidth || newHeight != curHeight) {
      SizeControl(mControl, newWidth, newHeight);
    }
  }
}

void RadioButtonView::draw(const Rect& parentBounds) {
  Rect bounds = absoluteFrame();

  if (mControl) {
    updateControlBounds(bounds);
  }

  clearNeedsRedraw();
}

bool RadioButtonView::handleClick(Point localPt) {
  if (!mControl) return false;

  Rect bounds = absoluteFrame();
  if (!PtInRect(localPt, &bounds)) return false;

  short part = TrackControl(mControl, localPt, nullptr);

  // inCheckBox = 11 for radio button part too
  if (part == 11) {
    mSelected = !mSelected;
    SetControlValue(mControl, mSelected ? 1 : 0);

    if (mOnChange) {
      mOnChange(mSelected);
    }
    return true;
  }

  return true;
}

void RadioButtonView::setSelected(bool selected) {
  if (mSelected != selected) {
    mSelected = selected;
    if (mControl) {
      SetControlValue(mControl, mSelected ? 1 : 0);
    }
    setNeedsRedraw();
  }
}

} // namespace ClassicUI

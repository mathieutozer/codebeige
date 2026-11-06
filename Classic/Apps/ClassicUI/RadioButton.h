/*
 * RadioButton - Native Mac Toolbox radio button control
 *
 * Uses procID=2 (radioButProc) for standard radio button appearance.
 * Follows the same pattern as Checkbox (native Control Manager).
 */

#pragma once

#include "View.h"

#include <Controls.h>

#include <string>
#include <functional>

namespace ClassicUI {

using RadioCallback = std::function<void(bool)>;

class RadioButtonView : public View {
public:
  RadioButtonView(const std::string& label, bool initialValue,
                  RadioCallback onChange);
  ~RadioButtonView() override;

  void draw(const Rect& parentBounds) override;
  bool handleClick(Point localPt) override;

  void createControls(WindowPtr window, const Rect& bounds) override;
  void destroyControls() override;
  void updateControlBounds(const Rect& bounds) override;

  const char* viewTypeName() const override { return "RadioButton"; }

  bool isSelected() const { return mSelected; }
  void setSelected(bool selected);

  void setOnChange(RadioCallback onChange) { mOnChange = std::move(onChange); }

private:
  std::string mLabel;
  bool mSelected;
  RadioCallback mOnChange;
  ControlHandle mControl = nullptr;
  WindowPtr mWindow = nullptr;

  static constexpr int kRadioHeight = 18;
};

// Factory functions
inline ViewPtr RadioButton(const std::string& label, bool selected,
                           RadioCallback onChange) {
  return std::make_shared<RadioButtonView>(label, selected,
                                           std::move(onChange));
}

inline ViewPtr RadioButton(const std::string& label, RadioCallback onChange) {
  return std::make_shared<RadioButtonView>(label, false, std::move(onChange));
}

} // namespace ClassicUI

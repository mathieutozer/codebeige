/*
 * Checkbox - Custom-drawn GA checkbox
 *
 * Draws a classic Mac OS checkbox with GA beveled appearance.
 * The box is 12x12 pixels: black border, Gray2 face, white top-left inner
 * edges, Gray7 bottom-right inner edges. Checked state shows a checkmark
 * with gray drop shadows (overhangs box by 2px right).
 */

#pragma once

#include "View.h"

#include <string>
#include <functional>

namespace ClassicUI {

// Callback type for checkbox value changes
using CheckboxCallback = std::function<void(bool)>;

class CheckboxView : public View {
public:
    CheckboxView(const std::string& label, bool initialValue, CheckboxCallback onChange);

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

    const char* viewTypeName() const override { return "Checkbox"; }

    // Get/set the checked state
    bool isChecked() const { return mChecked; }
    void setChecked(bool checked);

    // Set or replace the onChange callback (for resource binding)
    void setOnChange(CheckboxCallback onChange) { mOnChange = std::move(onChange); }

private:
    std::string mLabel;
    bool mChecked;
    CheckboxCallback mOnChange;

    static constexpr int kBoxSize = 12;
    static constexpr int kBoxTextGap = 5;
    static constexpr int kCheckboxHeight = 18;
};

// Factory function - simple version with callback
inline ViewPtr Checkbox(const std::string& label, bool initialValue, CheckboxCallback onChange) {
    return std::make_shared<CheckboxView>(label, initialValue, std::move(onChange));
}

// Factory function - simpler version without initial value
inline ViewPtr Checkbox(const std::string& label, CheckboxCallback onChange) {
    return std::make_shared<CheckboxView>(label, false, std::move(onChange));
}

} // namespace ClassicUI

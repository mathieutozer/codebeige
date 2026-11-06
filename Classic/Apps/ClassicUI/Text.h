/*
 * Text - Static text label view
 *
 * Displays non-editable text with configurable font size and style.
 */

#pragma once

#include "View.h"

#include <string>

namespace ClassicUI {

class TextView : public View {
public:
    TextView(const std::string& text);

    void draw(const Rect& parentBounds) override;

    // Update text content (triggers layout recalculation)
    void setText(const std::string& text);

    // Update text without triggering layout - for bound views with fixed size
    void setTextContent(const std::string& text);

    const std::string& getText() const { return mText; }

    // Modifiers
    TextView& fontSize(int size);
    TextView& bold();

    const char* viewTypeName() const override { return "Text"; }

private:
    std::string mText;
    int mFontSize = 12;
    bool mBold = false;
};

// Factory function
inline std::shared_ptr<TextView> Text(const std::string& text) {
    return std::make_shared<TextView>(text);
}

} // namespace ClassicUI

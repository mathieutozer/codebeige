/*
 * Button - GA-style push button control
 *
 * Custom-drawn push button matching PowerPlant's LGAPushButtonImp.
 * Uses QuickDraw rounded rects and GA bevel drawing for authentic
 * Grayscale Appearance look.
 */

#pragma once

#include "View.h"

#include <string>

namespace ClassicUI {

class ButtonView : public View {
public:
    ButtonView(const std::string& title, ActionCallback action);
    ~ButtonView() override;

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

    const char* viewTypeName() const override { return "Button"; }

    // Set or replace the action callback (for resource binding)
    void setAction(ActionCallback action) { mAction = std::move(action); }

    // Default button draws with a bold outline ring
    void setDefault(bool isDefault) { mIsDefault = isDefault; }
    bool isDefault() const { return mIsDefault; }

private:
    std::string mTitle;
    ActionCallback mAction;
    bool mIsDefault = false;
    bool mHilited = false;

    // Drawing helpers matching PowerPlant's LGAPushButtonImp
    void drawButtonNormal(const Rect& frame);
    void drawButtonHilited(const Rect& frame);
    void drawDefaultOutline(const Rect& frame);
    void drawButtonTitle(const Rect& frame);

    // Default button height for standard Mac GA buttons
    static constexpr int kButtonHeight = 20;
};

// Factory function
inline ViewPtr Button(const std::string& title, ActionCallback action) {
    return std::make_shared<ButtonView>(title, std::move(action));
}

} // namespace ClassicUI

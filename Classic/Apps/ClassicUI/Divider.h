/*
 * Divider - Thin 1px line (vertical or horizontal)
 *
 * Used to visually separate content areas.
 */

#pragma once

#include "View.h"

#include <memory>

namespace ClassicUI {

class DividerView : public View {
public:
    enum class Orientation { Vertical, Horizontal };

    DividerView(Orientation orient = Orientation::Vertical);
    void draw(const Rect& parentBounds) override;

    const char* viewTypeName() const override { return "Divider"; }

private:
    Orientation mOrientation;
};

// Factory functions
inline std::shared_ptr<DividerView> Divider() {
    return std::make_shared<DividerView>(DividerView::Orientation::Vertical);
}

inline std::shared_ptr<DividerView> HDivider() {
    return std::make_shared<DividerView>(DividerView::Orientation::Horizontal);
}

inline std::shared_ptr<DividerView> VDivider() {
    return std::make_shared<DividerView>(DividerView::Orientation::Vertical);
}

} // namespace ClassicUI

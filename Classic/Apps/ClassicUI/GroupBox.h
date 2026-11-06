/*
 * GroupBox - GA-styled group box with titled beveled border
 *
 * A container view that draws a beveled border with a title label.
 * The border starts at the vertical midpoint of the title text,
 * and the title clips out a gap in the border.
 */

#pragma once

#include "View.h"

#include <string>
#include <memory>

namespace ClassicUI {

class GroupBoxView : public ContainerView {
public:
  GroupBoxView(const std::string& title, ViewList children);

  void draw(const Rect& parentBounds) override;

  const char* viewTypeName() const override { return "GroupBox"; }

  const std::string& title() const { return mTitle; }

private:
  std::string mTitle;
};

// Factory function
inline std::shared_ptr<GroupBoxView> GroupBox(
    const std::string& title, ViewList children) {
  return std::make_shared<GroupBoxView>(title, std::move(children));
}

} // namespace ClassicUI

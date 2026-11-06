/*
 * TextField - Single-line text input backed by TextEdit
 *
 * A simple single-line text field for user input. Uses the Mac Toolbox
 * TextEdit for text editing, constrained to a single line.
 *
 * Usage:
 *   auto field = MakeTextField("Initial text");
 *   field->onChange([&store](const std::string& text) {
 *       store.send(UpdateText{text});
 *   });
 */

#pragma once

#include "View.h"

#include <Quickdraw.h>
#include <Windows.h>
#include <TextEdit.h>

#include <functional>
#include <string>
#include <set>

namespace ClassicUI {

class TextFieldView : public View {
public:
    using ChangeHandler = std::function<void(const std::string&)>;
    using SubmitHandler = std::function<void(const std::string&)>;

    explicit TextFieldView(const std::string& text = "");
    ~TextFieldView() override;

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

    void createControls(WindowPtr window, const Rect& bounds) override;
    void destroyControls() override;
    void updateControlBounds(const Rect& bounds) override;

    const char* viewTypeName() const override { return "TextField"; }

    // Text access
    void setText(const std::string& text);
    std::string text() const;

    // Configuration
    TextFieldView& onChange(ChangeHandler handler);
    TextFieldView& onSubmit(SubmitHandler handler);  // Called when Return pressed
    TextFieldView& placeholder(const std::string& text);
    TextFieldView& font(short fontID, short size);
    TextFieldView& showsBorder(bool flag = true) { mShowBorder = flag; return *this; }

    // Focus management
    bool isActive() const { return mIsActive; }
    void focus();
    void blur();

    // Static handlers for the active field
    static bool handleKeyEvent(const EventRecord& event);
    static void idleTick();
    static void windowActivated(WindowPtr window);
    static void windowDeactivated(WindowPtr window);
    static void deactivateAll();

private:
    void activate();
    void deactivate();
    void notifyChangeIfNeeded();

    TEHandle mTextHandle = nullptr;
    WindowPtr mWindow = nullptr;
    Rect mBounds = {0, 0, 0, 0};
    std::string mText;
    std::string mPlaceholder;
    ChangeHandler mChangeHandler;
    SubmitHandler mSubmitHandler;
    short mFontID = 0;      // System font
    short mFontSize = 12;
    bool mIsActive = false;
    bool mShowBorder = true;

    static TextFieldView* sActiveField;
    static std::set<TextFieldView*> sValidFields;
};

// Factory function
inline std::shared_ptr<TextFieldView> TextField(const std::string& text = "") {
    return std::make_shared<TextFieldView>(text);
}

} // namespace ClassicUI

#pragma once
#include "ClassicUI.h"
#include "Canvas.h"
#include "ColumnListView.h"
#include "GAColorRamp.h"
#include "PlatinumScrollBar.h"
#include "PopupMenu.h"
#include "ResourceView.h"
#include "Film.generated.h"
#include <algorithm>
#include <cstdio>
#include <functional>

// Shared by the real app and Code Beige's native preview. The layout lives in
// Star Wars.beige (designed in Classic.pen, "Design — Star Wars"); this
// class supplies the films, draws the header strip and the opening crawl,
// and answers the list, the order pop-up and the buttons.
class StarWarsBrowser {
public:
    ClassicUI::ViewPtr root = ClassicUI::LoadViewFromResource(128);
    std::vector<StarWars::Film> films;
    std::function<void()> onReload;  // Reload in the header, or in the offline pane

    StarWarsBrowser() {
        if (valid()) build();
    }

    // Views are found by the action IDs Code Beige gives them. viewAs-style
    // lookups avoid RTTI, which adds about 18 KB to a 68k app's globals.
    template<class View> View* view(const char* action, const char* type) {
        return ClassicUI::FindView<View>(root, action, type);
    }
    bool valid() {
        return root && view<ClassicUI::ColumnListViewImpl>("films", "ColumnListView")
            && view<ClassicUI::ContainerView>("header", "HStack")
            && view<ClassicUI::TextView>("status", "Text")
            && view<ClassicUI::ButtonView>("reload", "Button")
            && view<ClassicUI::PopupMenuView>("order", "PopupMenu")
            && view<ClassicUI::TextView>("filmTitle", "Text")
            && view<ClassicUI::ContainerView>("detail", "VStack")
            && view<ClassicUI::ContainerView>("offline", "VStack")
            && (mCrawl || view<ClassicUI::RectangleView>("crawl", "Rectangle"));
    }

    // While the films load through Code Beige: chasing arrows in the header.
    void loading() {
        show("loading", "ChasingArrows", true);
        status("Loading films through Code Beige\xC9");
    }

    void loaded() {
        show("loading", "ChasingArrows", false);
        show("detail", "VStack", true);
        show("offline", "VStack", false);
        status(std::to_string(films.size()) + " films, live from SWAPI");
    }

    // Code Beige's proxy didn't answer: with no films yet, say what to do.
    void failed() {
        show("loading", "ChasingArrows", false);
        status(films.empty() ? "Not connected" : "Couldn't reload \xD0 showing the films from before");
        if (!films.empty()) return;
        show("detail", "VStack", false);
        show("offline", "VStack", true);
    }

    void setFilms(std::vector<StarWars::Film> values) {
        films = std::move(values);
        showFilms();
    }

private:
    std::shared_ptr<ClassicUI::CanvasView> mCrawl;
    ClassicUI::PlatinumScrollBar mBar;
    std::string mSelected;
    std::string mCrawlTitle;     // "A NEW HOPE"
    std::string mCrawlEpisode;   // "EPISODE IV"
    std::string mCrawlText;      // SWAPI's, its lines as it breaks them
    short mCrawlScroll = 0;
    bool mReleaseOrder = false;

    static constexpr unsigned long kLabelGrey = 0x555555;
    static constexpr short kCrawlPadding = 24;

    void build() {
        // The header: Platinum's window-header strip, grey with a bevel.
        auto* header = view<ClassicUI::ContainerView>("header", "HStack");
        header->backgroundColor(0xDDDDDD);
        header->backdrop(drawHeaderBevel);

        for (const char* label : {"episode", "crawlLabel", "directorLabel", "producersLabel", "releasedLabel", "castLabel"}) {
            if (auto* text = view<ClassicUI::TextView>(label, "Text")) text->color(kLabelGrey);
        }
        if (auto* detail = view<ClassicUI::TextView>("offlineDetail", "Text")) detail->wraps();

        // The opening crawl is drawn here, where the document has a placeholder.
        auto* placeholder = view<ClassicUI::RectangleView>("crawl", "Rectangle");
        mCrawl = ClassicUI::Canvas();
        mCrawl->onDraw([this](const Rect& frame) { drawCrawl(frame); });
        mCrawl->onClick([this](const Rect& frame, Point where) { return clickCrawl(frame, where); });
        static_cast<ClassicUI::ContainerView*>(placeholder->parent())->replaceChild(placeholder, mCrawl);

        // Two lines a row: the title over its episode. (As the document says;
        // Code Beige builds before November 2026 dropped a list's row height.)
        auto* list = view<ClassicUI::ColumnListViewImpl>("films", "ColumnListView");
        list->rowHeight(34);
        list->showsBorder(true);
        list->onSelection([this](const std::string& id) { select(id); });
        view<ClassicUI::PopupMenuView>("order", "PopupMenu")->onChange([this](int index, const std::string&) {
            mReleaseOrder = index == 1;
            showFilms();
        });
        auto reload = [this]() { if (onReload) onReload(); };
        view<ClassicUI::ButtonView>("reload", "Button")->setAction(reload);
        if (auto* retry = view<ClassicUI::ButtonView>("retry", "Button")) retry->setAction(reload);
        show("offline", "VStack", false);
        loading();
    }

    void show(const char* action, const char* type, bool shown) {
        if (auto* v = view<ClassicUI::View>(action, type)) v->setHidden(!shown);
    }

    void status(const std::string& message) {
        if (auto* label = view<ClassicUI::TextView>("status", "Text")) label->setTextContent(message);
    }

    void setText(const char* action, const std::string& text) {
        if (auto* label = view<ClassicUI::TextView>(action, "Text")) label->setTextContent(text);
    }

    // The films in the order the pop-up asks for, keeping the selection.
    void showFilms() {
        std::vector<const StarWars::Film*> shown;
        for (const auto& film : films) shown.push_back(&film);
        std::stable_sort(shown.begin(), shown.end(), [this](const StarWars::Film* a, const StarWars::Film* b) {
            if (mReleaseOrder) return a->releaseDate.value_or("") < b->releaseDate.value_or("");
            return a->episodeID.value_or(0) < b->episodeID.value_or(0);
        });
        std::vector<ClassicUI::ColumnListRow> rows;
        for (const auto* film : shown) {
            ClassicUI::ColumnListRow row;
            row.id = film->id;
            row.cells.push_back(ClassicUI::CellContent::MakeTitled(
                film->title.value_or("Untitled"), "Episode " + roman(film->episodeID.value_or(0))));
            row.cells.push_back(ClassicUI::CellContent::MakeText(film->releaseDate.value_or("").substr(0, 4)));
            rows.push_back(std::move(row));
        }
        auto* list = view<ClassicUI::ColumnListViewImpl>("films", "ColumnListView");
        list->setRows(rows);
        if (shown.empty()) return;
        std::string selected = mSelected;
        bool present = std::any_of(films.begin(), films.end(), [&](const StarWars::Film& f) { return f.id == selected; });
        if (!present) selected = shown.front()->id;
        list->setSelectedRowId(selected);
        select(selected);
    }

    void select(const std::string& id) {
        for (const auto& film : films) {
            if (film.id != id) continue;
            mSelected = id;
            std::string episode = "EPISODE " + roman(film.episodeID.value_or(0));
            setText("episode", episode);
            setText("filmTitle", film.title.value_or("Untitled"));
            setText("director", film.director.value_or("Unknown"));
            std::string producers;
            for (const auto& producer : film.producers) {
                if (!producers.empty()) producers += ", ";
                producers += producer;
            }
            setText("producers", producers.empty() ? "Unknown" : producers);
            setText("released", longDate(film.releaseDate.value_or("")));
            setText("cast", counts(film));
            mCrawlEpisode = episode;
            mCrawlTitle = upper(film.title.value_or(""));
            mCrawlText = film.openingCrawl.value_or("");
            mCrawlScroll = 0;
            if (mCrawl) mCrawl->setNeedsRedraw();
            return;
        }
    }

    static std::string counts(const StarWars::Film& film) {
        auto count = [](std::optional<int> n, const char* one, const char* many) {
            if (!n) return std::string();
            return std::to_string(*n) + " " + (*n == 1 ? one : many);
        };
        std::string text;
        for (const std::string& part : {
                 count(film.characterConnection ? film.characterConnection->totalCount : std::nullopt, "character", "characters"),
                 count(film.planetConnection ? film.planetConnection->totalCount : std::nullopt, "planet", "planets"),
                 count(film.starshipConnection ? film.starshipConnection->totalCount : std::nullopt, "starship", "starships")}) {
            if (part.empty()) continue;
            // Commas: classic fonts stop at character 217, before Mac OS
            // Roman's middle dot.
            if (!text.empty()) text += ", ";
            text += part;
        }
        return text.empty() ? "Unknown" : text;
    }

    static std::string roman(int n) {
        static const char* const kNumerals[] = {"", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX"};
        return n > 0 && n < 10 ? kNumerals[n] : std::to_string(n);
    }

    static std::string upper(std::string text) {
        for (char& c : text) {
            if (c >= 'a' && c <= 'z') c = static_cast<char>(c - 'a' + 'A');
        }
        return text;
    }

    // "1977-05-25" as "Wednesday, May 25, 1977".
    static std::string longDate(const std::string& iso) {
        int y = 0, m = 0, d = 0;
        if (std::sscanf(iso.c_str(), "%d-%d-%d", &y, &m, &d) != 3 || m < 1 || m > 12) return iso;
        static const char* const kMonths[] = {"January", "February", "March", "April", "May", "June", "July",
                                              "August", "September", "October", "November", "December"};
        static const char* const kDays[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"};
        static const int kOffsets[] = {0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4};
        int year = m < 3 ? y - 1 : y;
        int weekday = (year + year / 4 - year / 100 + year / 400 + kOffsets[m - 1] + d) % 7;
        return std::string(kDays[weekday]) + ", " + kMonths[m - 1] + " " + std::to_string(d) + ", " + std::to_string(y);
    }

    // MARK: The header strip

    // Platinum's window header (Classic.pen, "Platinum / Window Header"):
    // white top and left, grey and black under, grey at the right.
    static void drawHeaderBevel(const Rect& r) {
        auto line = [](short h1, short v1, short h2, short v2, unsigned short level) {
            RGBColor color = {level, level, level};
            ClassicUI::GA::ForeRGB(color);
            MoveTo(h1, v1);
            LineTo(h2, v2);
        };
        line(r.left, r.top, r.right - 1, r.top, 0xFFFF);
        line(r.left, r.top, r.left, r.bottom - 3, 0xFFFF);
        line(r.right - 1, r.top + 1, r.right - 1, r.bottom - 2, 0xAAAA);
        line(r.left + 1, r.bottom - 2, r.right - 1, r.bottom - 2, 0xAAAA);
        line(r.left, r.bottom - 1, r.right - 1, r.bottom - 1, 0x0000);
        ForeColor(blackColor);
    }

    // MARK: The opening crawl

    struct CrawlLine {
        std::string text;
        bool heading;
        short gapBefore;
    };

    // The crawl's lines as drawn: the episode and title in the system font,
    // then SWAPI's text in Geneva, its own line breaks kept (a blank line
    // between paragraphs) and long lines wrapped to the panel.
    std::vector<CrawlLine> crawlLines(short width) const {
        std::vector<CrawlLine> lines;
        lines.push_back({mCrawlEpisode, true, 0});
        lines.push_back({mCrawlTitle, true, 2});
        TextFont(1);
        TextSize(10);
        TextFace(0);
        short gap = 12;
        size_t at = 0;
        while (at <= mCrawlText.size()) {
            size_t end = mCrawlText.find_first_of("\r\n", at);
            if (end == std::string::npos) end = mCrawlText.size();
            std::string hard = mCrawlText.substr(at, end - at);
            if (hard.empty()) {
                gap = 8;  // a blank line: the next paragraph
            } else {
                // Wrap at spaces to the panel's width.
                size_t start = 0;
                while (start < hard.size()) {
                    size_t fit = hard.size();
                    while (fit > start && TextWidth(const_cast<char*>(hard.data()), static_cast<short>(start), static_cast<short>(fit - start)) > width) {
                        size_t space = hard.rfind(' ', fit - 1);
                        fit = (space != std::string::npos && space > start) ? space : fit - 1;
                    }
                    if (fit == start) fit = start + 1;
                    lines.push_back({hard.substr(start, fit - start), false, gap});
                    gap = 0;
                    start = fit;
                    while (start < hard.size() && hard[start] == ' ') ++start;
                }
            }
            if (end >= mCrawlText.size()) break;
            at = end + ((mCrawlText[end] == '\r' && end + 1 < mCrawlText.size() && mCrawlText[end + 1] == '\n') ? 2 : 1);
        }
        return lines;
    }

    Rect crawlPanel(const Rect& frame) const {
        Rect panel = frame;
        panel.right -= ClassicUI::PlatinumScrollBar::kWidth - 1;  // the bar's outline is the panel's edge
        return panel;
    }

    void drawCrawl(const Rect& frame) {
        Rect panel = crawlPanel(frame);
        RGBColor black = {0, 0, 0};
        ClassicUI::GA::ForeRGB(black);
        PaintRect(&panel);

        RgnHandle saved = NewRgn();
        GetClip(saved);
        Rect inner = panel;
        InsetRect(&inner, 1, 1);
        ClipRect(&inner);
        RGBColor yellow = {0xFFFF, 0xE8E8, 0x1F1F};  // the films' crawl
        ClassicUI::GA::ForeRGB(yellow);
        short center = static_cast<short>((panel.left + panel.right) / 2);
        short y = static_cast<short>(panel.top + 14 - mCrawlScroll);
        for (const CrawlLine& line : crawlLines(static_cast<short>(panel.right - panel.left - 2 * kCrawlPadding))) {
            TextFont(line.heading ? 0 : 1);
            TextSize(line.heading ? 12 : 10);
            TextFace(0);
            FontInfo info;
            GetFontInfo(&info);
            y = static_cast<short>(y + line.gapBefore);
            short width = TextWidth(const_cast<char*>(line.text.data()), 0, static_cast<short>(line.text.size()));
            MoveTo(static_cast<short>(center - width / 2), static_cast<short>(y + info.ascent));
            DrawText(const_cast<char*>(line.text.data()), 0, static_cast<short>(line.text.size()));
            y = static_cast<short>(y + info.ascent + info.descent + info.leading + (line.heading ? 2 : 1));
        }
        SetClip(saved);
        DisposeRgn(saved);
        ForeColor(blackColor);
        TextFont(0);
        TextSize(0);

        short content = static_cast<short>(y + mCrawlScroll - panel.top + 14);
        short visible = static_cast<short>(panel.bottom - panel.top);
        Rect bar = {frame.top, static_cast<short>(frame.right - ClassicUI::PlatinumScrollBar::kWidth), frame.bottom, frame.right};
        mBar.setBounds(bar);
        mBar.setRange(content > visible ? static_cast<short>(content - visible) : 0);
        mBar.setValue(mCrawlScroll);
        mBar.draw();
    }

    bool clickCrawl(const Rect& frame, Point where) {
        if (!PtInRect(where, &mBar.bounds())) return false;
        short visible = static_cast<short>(frame.bottom - frame.top);
        // Each step shows at once: the window gets no update while the button is down.
        mBar.track(where, 13, static_cast<short>(visible - 26), [this, frame](short value) {
            mCrawlScroll = value;
            drawCrawl(frame);
        });
        return true;
    }
};

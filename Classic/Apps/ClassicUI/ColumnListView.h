/*
 * ColumnListView - Multi-column list view with optional hierarchy
 *
 * Inspired by PowerPlant's LOutlineTable/LOutlineItem architecture.
 * Provides per-row content across multiple columns, hierarchical
 * expansion, row-based selection, checkboxes, and in-place editing.
 *
 * Example usage:
 *
 *   std::vector<ListColumn> cols;
 *   cols.push_back(ListColumn("done", "", 24, AlignCenter));
 *   cols.push_back(ListColumn("title", "Title", 200, AlignLeft));
 *
 *   std::vector<ColumnListRow> rows;
 *   ColumnListRow r;
 *   r.id = "r1";
 *   r.cells.push_back(CellContent::MakeCheckbox(true));
 *   r.cells.push_back(CellContent::MakeText("Buy milk", true));
 *   rows.push_back(r);
 *
 *   auto list = ColumnListView();
 *   list->setColumns(cols);
 *   list->setRows(rows);
 *   list->onCheckboxToggle([](const std::string& id, int col, bool val) { ... });
 */

#pragma once

#include "View.h"
#include <Controls.h>
#include <TextEdit.h>
#include <functional>
#include <vector>
#include <string>
#include <memory>
#include <map>

namespace ClassicUI {

class AsyncImage;  // Forward declaration — include AsyncImage.h in .cpp

// ============================================================================
// Column alignment
// ============================================================================

enum ColumnAlignment {
  AlignLeft = 0,
  AlignCenter = 1,
  AlignRight = 2,
};

// ============================================================================
// Cell types
// ============================================================================

enum CellType {
  CellEmpty = 0,
  CellText,
  CellCheckbox,
  CellCustomView,
};

// ============================================================================
// ListColumn - Column definition
// ============================================================================

struct ListColumn {
  std::string id;
  std::string title;
  int width;
  ColumnAlignment alignment;
  CellType cellType;
  bool isEditable;
  int flexGrow;
  std::vector<unsigned char> prototypeData;

  ListColumn()
    : width(100), alignment(AlignLeft), cellType(CellText), isEditable(false),
      flexGrow(0) {}

  ListColumn(const std::string& id_, const std::string& title_,
             int width_, ColumnAlignment align_ = AlignLeft,
             CellType cell = CellText, bool editable = false)
    : id(id_), title(title_), width(width_), alignment(align_),
      cellType(cell), isEditable(editable), flexGrow(0) {}
};

// ============================================================================
// CellContent - What to draw in one cell
// ============================================================================

struct CellContent {
  CellType type;
  std::string text;
  std::string placeholder;
  bool checked;
  bool editable;

  CellContent()
    : type(CellEmpty), checked(false), editable(false) {}

  static CellContent MakeText(const std::string& text, bool editable = false) {
    CellContent c;
    c.type = CellText;
    c.text = text;
    c.editable = editable;
    return c;
  }

  static CellContent MakeTextField(const std::string& placeholder) {
    CellContent c;
    c.type = CellText;
    c.placeholder = placeholder;
    c.editable = true;
    return c;
  }

  static CellContent MakeCheckbox(bool checked) {
    CellContent c;
    c.type = CellCheckbox;
    c.checked = checked;
    return c;
  }
};

// ============================================================================
// ColumnListRow - Row data (optionally hierarchical)
// ============================================================================

struct ColumnListRow {
  std::string id;
  std::vector<CellContent> cells;
  std::string imageUrl;
  int indentDepth;
  bool expandable;
  bool expanded;
  std::vector<ColumnListRow> children;

  ColumnListRow()
    : indentDepth(0), expandable(false), expanded(false) {}
};

// ============================================================================
// ColumnListViewImpl - Multi-column list view
// ============================================================================

class ColumnListViewImpl : public ContainerView {
public:
  // All callbacks use the same signature to avoid new std::function
  // instantiations that bloat below-A5 global data on 68k.
  // Per-event details (colIndex, checked, newText) are stored as
  // public members that the callback can read.
  using RowCallback = std::function<void(const std::string& rowId)>;

  ColumnListViewImpl();
  ~ColumnListViewImpl() override;

  // Find the first editable column for a given row
  int firstEditableColumn(const std::string& rowId) const;

  // Data configuration
  void setColumns(const std::vector<ListColumn>& columns);
  void setRows(const std::vector<ColumnListRow>& rows);

  // Selection
  std::string selectedRowId() const { return mSelectedRowId; }
  void setSelectedRowId(const std::string& id);
  ColumnListViewImpl& onSelection(RowCallback callback);

  // Hierarchy
  void setExpandedIds(const std::vector<std::string>& ids);
  void expandItem(const std::string& id);
  void collapseItem(const std::string& id);
  ColumnListViewImpl& onExpandToggle(RowCallback callback);

  // Checkbox — read lastEventCol and lastEventChecked from callback
  ColumnListViewImpl& onCheckboxToggle(RowCallback callback);

  // In-place editing — read lastEventCol and lastEventText from callback
  ColumnListViewImpl& onCellEdit(RowCallback callback);
  void beginEditing(const std::string& rowId, int colIndex,
                    Point* clickPt = nullptr);
  void endEditing(bool save);

  // Schedule editing to begin after the next draw (when layout is fresh)
  void beginEditingDeferred(const std::string& rowId, int colIndex);

  // Per-event data accessible from callbacks
  int lastEventCol;
  bool lastEventChecked;
  std::string lastEventText;

  // Display configuration
  ColumnListViewImpl& rowHeight(int height);
  ColumnListViewImpl& showsHeaders(bool show);
  ColumnListViewImpl& showsBorder(bool show);
  ColumnListViewImpl& indentWidth(int width);
  ColumnListViewImpl& hierarchical(bool hier);
  ColumnListViewImpl& font(short fontID, short size);

  // View overrides
  void draw(const Rect& parentBounds) override;
  bool handleClick(Point localPt) override;
  void handleDrag(Point localPt) override;
  void handleMouseUp(Point localPt) override;
  void createControls(WindowPtr window, const Rect& bounds) override;
  void destroyControls() override;
  void updateControlBounds(const Rect& bounds) override;
  void setParentScrollOffset(int offset) override;
  void setShowsScrollbar(bool shows) override;
  int scrollableContentHeight() const override;
  const char* viewTypeName() const override { return "ColumnListView"; }

  // Key event + idle for editing
  static bool handleKeyEvent(const EventRecord& event);
  static void idleTick();

private:
  // Flattened visible row (from hierarchy walk)
  struct VisibleRow {
    std::string id;
    int depth;
    bool hasChildren;
    bool isExpanded;
    const ColumnListRow* source;
  };

  std::vector<ListColumn> mColumns;
  std::vector<ColumnListRow> mRows;
  std::vector<VisibleRow> mVisibleRows;
  std::vector<std::string> mExpandedIds;
  std::string mSelectedRowId;

  RowCallback mOnSelection;
  RowCallback mOnCheckboxToggle;
  RowCallback mOnCellEdit;
  RowCallback mOnExpandToggle;

  int mRowHeight = 18;
  bool mShowsHeaders = false;
  bool mShowsBorder = false;
  int mIndentWidth = 16;
  bool mHierarchical = false;
  short mFontID = 0;
  short mFontSize = 12;
  int mScrollOffset = 0;
  bool mShowsScrollbar = true;

  // Native scrollbar control
  ControlHandle mVScrollbar = nullptr;
  WindowPtr mWindow = nullptr;
  Rect mScrollbarBounds = {0, 0, 0, 0};

  // Editing state
  TEHandle mEditTE = nullptr;
  int mEditingRowIndex = -1;
  int mEditingColIndex = -1;
  Rect mEditRect;

  // Deferred editing (consumed after draw when layout is valid)
  std::string mDeferredEditRowId;
  int mDeferredEditColIndex = -1;

  static ColumnListViewImpl* sActiveEditor;
  static ColumnListViewImpl* sFocusedList;

  // Constants
  static constexpr int kScrollbarWidth = 16;
  static constexpr int kCheckboxSize = 12;
  static constexpr int kCheckboxPadding = 3;
  static constexpr int kCellHPadding = 4;
  static constexpr int kDefaultRowHeight = 18;
  static constexpr int kDefaultIndentWidth = 16;
  static constexpr int kHeaderHeight = 18;
  static constexpr int kTriangleSize = 12;
  static constexpr int kTrianglePadding = 2;
  static constexpr int kRowImageSize = 16;
  static constexpr int kRowImagePadding = 2;

  // Row images (cached by row ID)
  std::map<std::string, std::shared_ptr<AsyncImage>> mRowImages;
  void rebuildRowImages(const std::vector<ColumnListRow>& rows);

  // Internal methods
  void rebuildVisibleRows();
  void addVisibleRows(const std::vector<ColumnListRow>& rows, int depth);
  bool isExpanded(const std::string& id) const;

  // Editing helpers
  void autoScrollTE();

  // Drawing
  std::vector<int> computeEffectiveWidths(int availableWidth) const;
  std::vector<int> mCachedEffectiveWidths;  // Computed once per draw pass
  void drawHeaders(const Rect& contentBounds);
  void drawRow(const VisibleRow& row, const Rect& rowRect, bool selected);
  void drawCell(const CellContent& cell, const ListColumn& col,
                const Rect& cellRect, int indent, bool selected);
  void drawCheckbox(const Rect& cellRect, bool checked);
  void drawDisclosureTriangle(int x, int y, bool expanded);

  // Scrollbar helpers
  void updateScrollbar();
  Rect computeScrollbarRect() const;
  void scrollToOffset(int offset);

  // Hit testing
  bool handleScrollbarClick(Point localPt);
  int rowIndexAtPoint(int relY) const;
  int columnAtX(int relX, const Rect& contentBounds) const;
  Rect cellRectForRow(int rowIndex, int colIndex, const Rect& contentBounds) const;
  int triangleEndXForRow(const VisibleRow& row) const;
};

// Factory function
inline std::shared_ptr<ColumnListViewImpl> ColumnListView() {
  return std::make_shared<ColumnListViewImpl>();
}

} // namespace ClassicUI

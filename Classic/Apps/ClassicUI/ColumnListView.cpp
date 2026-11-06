/*
 * ColumnListView.cpp - Multi-column list view implementation
 *
 * Draws a table with configurable columns, optional headers, optional
 * hierarchy with disclosure triangles, checkbox cells, text cells,
 * and in-place text editing via TEHandle.
 */

#include "ColumnListView.h"
#include "AsyncImage.h"
#include "DisclosureTriangle.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"
#include <Controls.h>
#include <Quickdraw.h>
#include <TextEdit.h>
#include <cstring>
#include <cstdio>
#include <map>

namespace ClassicUI {

// Static editing state
ColumnListViewImpl* ColumnListViewImpl::sActiveEditor = nullptr;
ColumnListViewImpl* ColumnListViewImpl::sFocusedList = nullptr;

// Persist scroll offsets across view rebuilds (keyed by bindingId)
static std::map<std::string, int> sScrollOffsets;

// ============================================================================
// Construction / Configuration
// ============================================================================

ColumnListViewImpl::ColumnListViewImpl()
  : ContainerView({})
{
  YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionColumn);
  YGNodeStyleSetFlexGrow(mYogaNode, 1);
}

ColumnListViewImpl::~ColumnListViewImpl() {
  // Save scroll offset for restoration in next instance with same bindingId
  if (!bindingId().empty()) {
    fprintf(stderr, "[CLV-DBG] ~ColumnListView '%s' scrollOffset=%d\n",
      bindingId().c_str(), mScrollOffset);
    if (mScrollOffset > 0) {
      sScrollOffsets[bindingId()] = mScrollOffset;
    }
  }
  destroyControls();
  if (sActiveEditor == this) {
    if (mEditTE) {
      TEDispose(mEditTE);
      mEditTE = nullptr;
    }
    sActiveEditor = nullptr;
  }
  if (sFocusedList == this) {
    sFocusedList = nullptr;
  }
}

void ColumnListViewImpl::setColumns(const std::vector<ListColumn>& columns) {
  mColumns = columns;
}

std::vector<int> ColumnListViewImpl::computeEffectiveWidths(int availableWidth) const {
  std::vector<int> widths;
  widths.reserve(mColumns.size());
  int totalFixed = 0;
  int totalGrow = 0;
  for (const auto& col : mColumns) {
    widths.push_back(col.width);
    totalFixed += col.width;
    totalGrow += col.flexGrow;
  }
  int remaining = availableWidth - totalFixed;
  if (totalGrow > 0 && remaining > 0) {
    for (size_t i = 0; i < mColumns.size(); i++) {
      if (mColumns[i].flexGrow > 0) {
        widths[i] += (remaining * mColumns[i].flexGrow) / totalGrow;
      }
    }
  }
  return widths;
}

void ColumnListViewImpl::setRows(const std::vector<ColumnListRow>& rows) {
  mRows = rows;
  rebuildVisibleRows();
  rebuildRowImages(mRows);

  // Restore persisted scroll offset for this binding
  if (!bindingId().empty() && mScrollOffset == 0) {
    auto it = sScrollOffsets.find(bindingId());
    if (it != sScrollOffsets.end()) {
      fprintf(stderr, "[CLV-DBG] setRows: restoring scrollOffset=%d for '%s'\n",
        it->second, bindingId().c_str());
      mScrollOffset = it->second;
    }
  }
  fprintf(stderr, "[CLV-DBG] setRows: %zu rows, %zu visible, bindingId='%s', scrollOffset=%d\n",
    rows.size(), mVisibleRows.size(), bindingId().c_str(), mScrollOffset);
}

void ColumnListViewImpl::rebuildRowImages(const std::vector<ColumnListRow>& rows) {
  for (const auto& row : rows) {
    if (!row.imageUrl.empty()) {
      auto it = mRowImages.find(row.id);
      if (it == mRowImages.end() || it->second->url() != row.imageUrl) {
        auto img = std::make_shared<AsyncImage>(row.imageUrl, kRowImageSize, kRowImageSize);
        img->startFetch();
        mRowImages[row.id] = img;
      }
    } else {
      mRowImages.erase(row.id);
    }
    if (!row.children.empty()) {
      rebuildRowImages(row.children);
    }
  }
}

void ColumnListViewImpl::setSelectedRowId(const std::string& id) {
  mSelectedRowId = id;
}

ColumnListViewImpl& ColumnListViewImpl::onSelection(RowCallback callback) {
  mOnSelection = std::move(callback);
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::onCheckboxToggle(RowCallback callback) {
  mOnCheckboxToggle = std::move(callback);
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::onCellEdit(RowCallback callback) {
  mOnCellEdit = std::move(callback);
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::onExpandToggle(RowCallback callback) {
  mOnExpandToggle = std::move(callback);
  return *this;
}

void ColumnListViewImpl::setExpandedIds(const std::vector<std::string>& ids) {
  mExpandedIds = ids;
  rebuildVisibleRows();
}

void ColumnListViewImpl::expandItem(const std::string& id) {
  for (const auto& eid : mExpandedIds) {
    if (eid == id) return;
  }
  mExpandedIds.push_back(id);
  rebuildVisibleRows();
}

void ColumnListViewImpl::collapseItem(const std::string& id) {
  for (auto it = mExpandedIds.begin(); it != mExpandedIds.end(); ++it) {
    if (*it == id) {
      mExpandedIds.erase(it);
      rebuildVisibleRows();
      return;
    }
  }
}

ColumnListViewImpl& ColumnListViewImpl::rowHeight(int height) {
  mRowHeight = height;
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::showsHeaders(bool show) {
  mShowsHeaders = show;
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::showsBorder(bool show) {
  mShowsBorder = show;
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::indentWidth(int width) {
  mIndentWidth = width;
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::hierarchical(bool hier) {
  mHierarchical = hier;
  return *this;
}

ColumnListViewImpl& ColumnListViewImpl::font(short fontID, short size) {
  mFontID = fontID;
  mFontSize = size;
  return *this;
}

// ============================================================================
// Visible Row Building
// ============================================================================

bool ColumnListViewImpl::isExpanded(const std::string& id) const {
  for (const auto& eid : mExpandedIds) {
    if (eid == id) return true;
  }
  return false;
}

void ColumnListViewImpl::rebuildVisibleRows() {
  mVisibleRows.clear();
  addVisibleRows(mRows, 0);

  // Don't set explicit Yoga height — let the parent layout constrain the
  // view's size so the internal scrollbar activates when content overflows.

  // Mark layout dirty (propagates up the view tree for Yoga recalculation)
  setNeedsLayout();
  // Actually invalidate the window region so WaitNextEvent generates an updateEvt
  setNeedsRedraw();
}

void ColumnListViewImpl::addVisibleRows(const std::vector<ColumnListRow>& rows, int depth) {
  for (const auto& row : rows) {
    VisibleRow vr;
    vr.id = row.id;
    vr.depth = depth;
    vr.hasChildren = !row.children.empty();
    vr.isExpanded = isExpanded(row.id);
    vr.source = &row;
    mVisibleRows.push_back(vr);

    if (mHierarchical && vr.hasChildren && vr.isExpanded) {
      addVisibleRows(row.children, depth + 1);
    }
  }
}

// ============================================================================
// Drawing
// ============================================================================

void ColumnListViewImpl::draw(const Rect& parentBounds) {
  Rect bounds = absoluteFrame();

  EraseRect(&bounds);

  if (mShowsBorder) {
    PenNormal();
    FrameRect(&bounds);
  }

  // Calculate content area
  int headerH = mShowsHeaders ? kHeaderHeight : 0;
  int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
  int borderInset = mShowsBorder ? 1 : 0;

  Rect contentBounds = bounds;
  contentBounds.left += borderInset;
  contentBounds.top += borderInset;
  contentBounds.right -= borderInset;
  contentBounds.bottom -= borderInset;

  int visibleHeight = contentBounds.bottom - contentBounds.top - headerH;
  bool needsScrollbar = mShowsScrollbar && (contentHeight > visibleHeight);

  if (needsScrollbar) {
    contentBounds.right -= kScrollbarWidth;
  }

  // Pre-compute effective column widths ONCE for the entire draw pass.
  // Avoids per-row heap allocation that can stress the 68k memory manager
  // under emulation (Tiger Classic Environment).
  int drawAvailableWidth = contentBounds.right - contentBounds.left;
  mCachedEffectiveWidths = computeEffectiveWidths(drawAvailableWidth);

  // Draw column headers
  if (mShowsHeaders) {
    Rect headerBounds = contentBounds;
    headerBounds.bottom = headerBounds.top + kHeaderHeight;
    drawHeaders(headerBounds);
    contentBounds.top += kHeaderHeight;
    visibleHeight = contentBounds.bottom - contentBounds.top;
  }

  // Clamp scroll offset
  if (mShowsScrollbar) {
    int maxScroll = contentHeight - visibleHeight;
    if (maxScroll < 0) maxScroll = 0;
    if (mScrollOffset < 0) mScrollOffset = 0;
    if (mScrollOffset > maxScroll) mScrollOffset = maxScroll;
  }

  // Set up clipping for row area
  RgnHandle oldClip = NewRgn();
  GetClip(oldClip);
  RgnHandle contentClip = NewRgn();
  RectRgn(contentClip, &contentBounds);
  SetClip(contentClip);

  // Draw rows
  int y = contentBounds.top - mScrollOffset;
  for (size_t i = 0; i < mVisibleRows.size(); i++) {
    if (y + mRowHeight > contentBounds.top && y < contentBounds.bottom) {
      Rect rowRect = {
        static_cast<short>(y),
        contentBounds.left,
        static_cast<short>(y + mRowHeight),
        contentBounds.right
      };
      bool isSelected = (mVisibleRows[i].id == mSelectedRowId);
      drawRow(mVisibleRows[i], rowRect, isSelected);
    }
    y += mRowHeight;
  }

  // Restore clipping
  SetClip(oldClip);
  DisposeRgn(contentClip);
  DisposeRgn(oldClip);

  // Update native scrollbar
  updateScrollbar();

  // Draw edit field on top if active
  if (mEditTE && sActiveEditor == this) {
    // Erase behind the editor, then draw text
    EraseRect(&mEditRect);
    TEUpdate(&mEditRect, mEditTE);
  }

  clearNeedsRedraw();

  // Consume deferred editing request now that layout is valid
  if (mDeferredEditColIndex >= 0) {
    std::string rowId = mDeferredEditRowId;
    int colIndex = mDeferredEditColIndex;
    mDeferredEditRowId.clear();
    mDeferredEditColIndex = -1;
    beginEditing(rowId, colIndex);
  }
}

void ColumnListViewImpl::drawHeaders(const Rect& headerBounds) {
  // GA-beveled column headers (uses mCachedEffectiveWidths from draw())
  int x = headerBounds.left;
  for (size_t i = 0; i < mColumns.size(); i++) {
    const auto& col = mColumns[i];
    int colW = mCachedEffectiveWidths[i];

    Rect cellRect = {
      headerBounds.top,
      static_cast<short>(x),
      headerBounds.bottom,
      static_cast<short>(x + colW)
    };

    // GA bevel: white fill, dark right/bottom edges
    EraseRect(&cellRect);

    // Light top-left bevel
    GA::SetForeColor(GA::kWhite);
    GA::TopLeftSide(cellRect, 0, 0, 1, 1);

    // Dark bottom-right bevel
    GA::SetForeColor(GA::kGray7);
    GA::BottomRightSide(cellRect, 1, 1, 0, 0);

    // Title text
    if (!col.title.empty()) {
      ForeColor(blackColor);
      TextFont(mFontID);
      TextSize(mFontSize);
      TextFace(bold);

      unsigned char pstr[256];
      int len = col.title.length();
      if (len > 255) len = 255;
      pstr[0] = len;
      for (int j = 0; j < len; j++) {
        pstr[j + 1] = col.title[j];
      }

      int textY = headerBounds.top + (kHeaderHeight + 10) / 2;
      MoveTo(x + kCellHPadding, textY);
      DrawString(pstr);
    }

    x += colW;
  }
  TextFace(normal);
  ForeColor(blackColor);
}

void ColumnListViewImpl::drawRow(const VisibleRow& row, const Rect& rowRect, bool selected) {
  // Selection highlight - solid black with white text (System 7 style)
  if (selected) {
    PaintRect(&rowRect);
  }

  // Draw each cell (uses mCachedEffectiveWidths from draw())
  int x = rowRect.left;
  for (size_t i = 0; i < mColumns.size() && i < row.source->cells.size(); i++) {
    const auto& col = mColumns[i];
    const auto& cell = row.source->cells[i];
    int colW = mCachedEffectiveWidths[i];

    Rect cellRect = {
      rowRect.top,
      static_cast<short>(x),
      rowRect.bottom,
      static_cast<short>(x + colW)
    };

    // First column in hierarchical mode gets indent + disclosure triangle
    int indent = 0;
    if (mHierarchical && i == 0) {
      indent = row.depth * mIndentWidth;

      if (row.hasChildren) {
        int triX = cellRect.left + kTrianglePadding + indent;
        int triY = rowRect.top + (mRowHeight - kTriangleSize) / 2;
        drawDisclosureTriangle(triX, triY, row.isExpanded);
      }

      indent += kTriangleSize + kTrianglePadding;

      // Draw row image (emoji icon) if present
      auto imgIt = mRowImages.find(row.id);
      if (imgIt != mRowImages.end()) {
        int imgX = cellRect.left + indent;
        int imgY = rowRect.top + (mRowHeight - kRowImageSize) / 2;
        Rect imgRect = {
          static_cast<short>(imgY),
          static_cast<short>(imgX),
          static_cast<short>(imgY + kRowImageSize),
          static_cast<short>(imgX + kRowImageSize)
        };
        imgIt->second->drawAt(imgRect);
        indent += kRowImageSize + kRowImagePadding;
      }
    }

    drawCell(cell, col, cellRect, indent, selected);
    x += colW;
  }
}

void ColumnListViewImpl::drawCell(const CellContent& cell, const ListColumn& col,
                                   const Rect& cellRect, int indent, bool selected) {
  switch (cell.type) {
    case CellText: {
      // Draw textbox frame for cells with placeholder (always looks like a textbox)
      if (!cell.placeholder.empty() && !selected) {
        Rect frameRect = cellRect;
        InsetRect(&frameRect, 1, 1);
        PenNormal();
        ForeColor(blackColor);
        FrameRect(&frameRect);
        // White fill inside
        Rect innerRect = frameRect;
        InsetRect(&innerRect, 1, 1);
        EraseRect(&innerRect);
      }

      // Determine what text to draw
      const std::string& displayText = cell.text.empty() ? cell.placeholder : cell.text;
      if (displayText.empty()) break;

      TextFont(mFontID);
      TextSize(mFontSize);

      // Placeholder text is drawn in gray italic
      if (cell.text.empty() && !cell.placeholder.empty()) {
        if (selected) {
          ForeColor(whiteColor);
        } else {
          GA::SetForeColor(GA::kGray7);
        }
        TextFace(italic);
      } else {
        ForeColor(selected ? whiteColor : blackColor);
        TextFace(normal);
      }

      unsigned char pstr[256];
      int len = displayText.length();
      if (len > 255) len = 255;
      pstr[0] = len;
      for (int i = 0; i < len; i++) {
        pstr[i + 1] = displayText[i];
      }

      int textY = cellRect.top + (mRowHeight + 10) / 2;
      int textX = cellRect.left + kCellHPadding + indent;

      if (col.alignment == AlignCenter) {
        int textWidth = StringWidth(pstr);
        int cellW = cellRect.right - cellRect.left - indent;
        textX = cellRect.left + indent + (cellW - textWidth) / 2;
      } else if (col.alignment == AlignRight) {
        int textWidth = StringWidth(pstr);
        textX = cellRect.right - kCellHPadding - textWidth;
      }

      MoveTo(textX, textY);
      DrawString(pstr);

      // Reset text face
      TextFace(normal);
      ForeColor(blackColor);
      break;
    }

    case CellCheckbox: {
      drawCheckbox(cellRect, cell.checked);
      break;
    }

    case CellEmpty:
    default:
      break;
  }
}

void ColumnListViewImpl::drawCheckbox(const Rect& cellRect, bool checked) {
  // Center checkbox in cell
  int boxW = cellRect.right - cellRect.left;
  int boxH = cellRect.bottom - cellRect.top;
  short boxLeft = cellRect.left + (boxW - kCheckboxSize) / 2;
  short boxTop = cellRect.top + (boxH - kCheckboxSize) / 2;

  Rect boxRect;
  boxRect.left = boxLeft;
  boxRect.top = boxTop;
  boxRect.right = boxLeft + kCheckboxSize;
  boxRect.bottom = boxTop + kCheckboxSize;

  // Black outer border
  ForeColor(blackColor);
  FrameRect(&boxRect);

  // Gray2 face fill
  Rect faceRect = boxRect;
  InsetRect(&faceRect, 1, 1);
  GA::SetForeColor(GA::kGray2);
  PaintRect(&faceRect);

  // White light edges
  GA::SetForeColor(GA::kWhite);
  GA::TopLeftSide(faceRect, 0, 0, 1, 1);

  // Gray7 shadow edges
  GA::SetForeColor(GA::kGray7);
  GA::BottomRightSide(faceRect, 1, 1, 0, 0);

  // GA-style checkmark (inlined from Checkbox.cpp)
  if (checked) {
    short l = boxRect.left;
    short t = boxRect.top;

    // Light shadow (Gray5)
    RGBColor gray5 = { 43690, 43690, 43690 };
    RGBForeColor(&gray5);
    MoveTo(l+3, t+7); LineTo(l+3, t+7);
    MoveTo(l+4, t+8); LineTo(l+4, t+8);

    // Dark shadow (Gray8)
    RGBColor gray8 = { 30583, 30583, 30583 };
    RGBForeColor(&gray8);
    MoveTo(l+4, t+9); LineTo(l+4, t+9);
    MoveTo(l+5, t+9); LineTo(l+5, t+9);
    MoveTo(l+6, t+8); LineTo(l+6, t+8);
    MoveTo(l+7, t+7); LineTo(l+7, t+7);
    MoveTo(l+8, t+6); LineTo(l+8, t+6);
    MoveTo(l+9, t+5); LineTo(l+9, t+5);
    MoveTo(l+10, t+4); LineTo(l+10, t+4);

    // Darker shadow (Gray10)
    RGBColor gray10 = { 21845, 21845, 21845 };
    RGBForeColor(&gray10);
    MoveTo(l+6, t+9); LineTo(l+6, t+9);
    MoveTo(l+7, t+8); LineTo(l+7, t+8);
    MoveTo(l+8, t+7); LineTo(l+8, t+7);
    MoveTo(l+9, t+6); LineTo(l+9, t+6);
    MoveTo(l+10, t+5); LineTo(l+10, t+5);
    MoveTo(l+11, t+4); LineTo(l+11, t+4);

    // Black checkmark strokes
    ForeColor(blackColor);
    PenSize(1, 1);
    MoveTo(l+3, t+5); LineTo(l+4, t+5);
    MoveTo(l+3, t+6); LineTo(l+4, t+6);
    MoveTo(l+4, t+7); LineTo(l+5, t+7);
    MoveTo(l+4, t+6); LineTo(l+5, t+6);
    MoveTo(l+5, t+7); LineTo(l+6, t+7);
    MoveTo(l+5, t+8); LineTo(l+5, t+8);
    MoveTo(l+6, t+6); LineTo(l+7, t+6);
    MoveTo(l+7, t+5); LineTo(l+8, t+5);
    MoveTo(l+8, t+4); LineTo(l+9, t+4);
    MoveTo(l+9, t+3); LineTo(l+10, t+3);
    MoveTo(l+10, t+2); LineTo(l+11, t+2);
    MoveTo(l+5, t+8); LineTo(l+5, t+8);
  }

  ForeColor(blackColor);
}

void ColumnListViewImpl::drawDisclosureTriangle(int x, int y, bool expanded) {
  drawGADisclosureTriangle(x, y, expanded ? kTriEnabledDown : kTriEnabledRight);
}

// ============================================================================
// Native Scrollbar Control
// ============================================================================

// Control part constants
static const short kInUpButton = 20;
static const short kInDownButton = 21;
static const short kInPageUp = 22;
static const short kInPageDown = 23;
static const short kInThumb = 129;

void ColumnListViewImpl::createControls(WindowPtr window, const Rect& bounds) {
  mWindow = window;
  // Scrollbar will be created/updated lazily during draw
}

void ColumnListViewImpl::destroyControls() {
  if (mVScrollbar) {
    DisposeControl(mVScrollbar);
    mVScrollbar = nullptr;
  }
  mWindow = nullptr;
}

void ColumnListViewImpl::updateControlBounds(const Rect& bounds) {
  // Scrollbar rect is recomputed each draw, so nothing to do here
}

Rect ColumnListViewImpl::computeScrollbarRect() const {
  Rect bounds = absoluteFrame();
  int borderInset = mShowsBorder ? 1 : 0;
  int headerH = mShowsHeaders ? kHeaderHeight : 0;

  Rect scrollRect;
  scrollRect.left = bounds.right - kScrollbarWidth - borderInset;
  scrollRect.top = bounds.top + borderInset + headerH;
  scrollRect.right = bounds.right - borderInset;
  scrollRect.bottom = bounds.bottom - borderInset;
  return scrollRect;
}

void ColumnListViewImpl::updateScrollbar() {
  int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
  int headerH = mShowsHeaders ? kHeaderHeight : 0;
  Rect bounds = absoluteFrame();
  int borderInset = mShowsBorder ? 1 : 0;
  int visibleHeight = (bounds.bottom - bounds.top) - (2 * borderInset) - headerH;
  bool needsScrollbar = mShowsScrollbar && (contentHeight > visibleHeight);

  if (!needsScrollbar) {
    // Hide scrollbar if not needed
    if (mVScrollbar) {
      HideControl(mVScrollbar);
    }
    return;
  }

  Rect scrollRect = computeScrollbarRect();

  // Create scrollbar if it doesn't exist yet
  if (!mVScrollbar && mWindow) {
    Str255 title = "\p";
    mVScrollbar = NewControl(
      mWindow,
      &scrollRect,
      title,
      true,   // visible
      0,      // initial value
      0,      // min
      0,      // max (set below)
      16,     // scrollBarProc — native scrollbar
      0       // refCon
    );
    mScrollbarBounds = scrollRect;
  }

  if (!mVScrollbar) return;

  // Reposition if bounds changed
  if (scrollRect.left != mScrollbarBounds.left ||
      scrollRect.top != mScrollbarBounds.top ||
      scrollRect.right != mScrollbarBounds.right ||
      scrollRect.bottom != mScrollbarBounds.bottom) {
    MoveControl(mVScrollbar, scrollRect.left, scrollRect.top);
    SizeControl(mVScrollbar,
                scrollRect.right - scrollRect.left,
                scrollRect.bottom - scrollRect.top);
    mScrollbarBounds = scrollRect;
  }

  // Convert pixel offset to row-based value for the control
  int maxScroll = contentHeight - visibleHeight;
  if (maxScroll < 0) maxScroll = 0;

  // Use pixel-based max for smooth scrolling
  SetControlMaximum(mVScrollbar, static_cast<short>(maxScroll > 32767 ? 32767 : maxScroll));
  SetControlValue(mVScrollbar, static_cast<short>(mScrollOffset > 32767 ? 32767 : mScrollOffset));
  ShowControl(mVScrollbar);
}

void ColumnListViewImpl::scrollToOffset(int offset) {
  int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
  int headerH = mShowsHeaders ? kHeaderHeight : 0;
  Rect bounds = absoluteFrame();
  int borderInset = mShowsBorder ? 1 : 0;
  int visibleHeight = (bounds.bottom - bounds.top) - (2 * borderInset) - headerH;
  int maxScroll = contentHeight - visibleHeight;
  if (maxScroll < 0) maxScroll = 0;

  if (offset < 0) offset = 0;
  if (offset > maxScroll) offset = maxScroll;

  if (offset != mScrollOffset) {
    mScrollOffset = offset;
    if (mVScrollbar) {
      SetControlValue(mVScrollbar, static_cast<short>(mScrollOffset));
    }
    InvalRect(&bounds);
  }
}

// ============================================================================
// Hit Testing / Click Handling
// ============================================================================

int ColumnListViewImpl::rowIndexAtPoint(int relY) const {
  return relY / mRowHeight;
}

int ColumnListViewImpl::columnAtX(int relX, const Rect& contentBounds) const {
  int x = 0;
  for (size_t i = 0; i < mColumns.size(); i++) {
    int colW = mColumns[i].width;
    if (static_cast<int>(i) == static_cast<int>(mColumns.size()) - 1) {
      colW = (contentBounds.right - contentBounds.left) - x;
    }
    if (relX < x + colW) {
      return static_cast<int>(i);
    }
    x += colW;
  }
  return -1;
}

Rect ColumnListViewImpl::cellRectForRow(int rowIndex, int colIndex, const Rect& contentBounds) const {
  // Use cached effective widths (which include flex grow) when available,
  // falling back to raw column widths
  bool useCached = !mCachedEffectiveWidths.empty()
    && mCachedEffectiveWidths.size() == mColumns.size();

  int x = contentBounds.left;
  for (int i = 0; i < colIndex && i < static_cast<int>(mColumns.size()); i++) {
    x += useCached ? mCachedEffectiveWidths[i] : mColumns[i].width;
  }
  int colW = 0;
  if (colIndex < static_cast<int>(mColumns.size())) {
    colW = useCached ? mCachedEffectiveWidths[colIndex] : mColumns[colIndex].width;
  }
  if (colIndex == static_cast<int>(mColumns.size()) - 1) {
    colW = contentBounds.right - x;
  }

  int y = contentBounds.top + rowIndex * mRowHeight - mScrollOffset;
  Rect r = {
    static_cast<short>(y),
    static_cast<short>(x),
    static_cast<short>(y + mRowHeight),
    static_cast<short>(x + colW)
  };
  return r;
}

int ColumnListViewImpl::triangleEndXForRow(const VisibleRow& row) const {
  return kTrianglePadding + (row.depth * mIndentWidth) + kTriangleSize + kTrianglePadding;
}

bool ColumnListViewImpl::handleScrollbarClick(Point localPt) {
  if (!mVScrollbar || !mWindow) return false;

  Rect scrollRect = (*mVScrollbar)->contrlRect;
  if (!PtInRect(localPt, &scrollRect)) return false;

  SetPort(mWindow);

  short part = TestControl(mVScrollbar, localPt);
  short maxVal = GetControlMaximum(mVScrollbar);
  if (maxVal <= 0) return true;

  int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
  int headerH = mShowsHeaders ? kHeaderHeight : 0;
  Rect bounds = absoluteFrame();
  int borderInset = mShowsBorder ? 1 : 0;
  int visibleHeight = (bounds.bottom - bounds.top) - (2 * borderInset) - headerH;

  if (part == kInThumb) {
    // Thumb drag — track in real time
    // System 7 native scrollbar has a fixed 16px thumb and 16px arrow buttons
    Rect trackRect = scrollRect;
    trackRect.top += 16;
    trackRect.bottom -= 16;
    short trackHeight = trackRect.bottom - trackRect.top;

    static const short kNativeThumbHeight = 16;
    short usableHeight = trackHeight - kNativeThumbHeight;
    if (usableHeight <= 0) return true;

    short currentValue = GetControlValue(mVScrollbar);
    short thumbTop = trackRect.top + (maxVal > 0 ? (currentValue * usableHeight) / maxVal : 0);
    short dragOff = localPt.v - thumbTop;

    while (StillDown()) {
      Point mousePt;
      GetMouse(&mousePt);

      short newThumbTop = mousePt.v - dragOff;
      if (newThumbTop < trackRect.top) newThumbTop = trackRect.top;
      if (newThumbTop > trackRect.top + usableHeight) newThumbTop = trackRect.top + usableHeight;

      short newValue = ((newThumbTop - trackRect.top) * maxVal + usableHeight / 2) / usableHeight;
      if (newValue < 0) newValue = 0;
      if (newValue > maxVal) newValue = maxVal;

      if (newValue != mScrollOffset) {
        scrollToOffset(newValue);
      }
    }
  } else if (part == kInUpButton) {
    do {
      Point mousePt;
      GetMouse(&mousePt);
      if (TestControl(mVScrollbar, mousePt) == kInUpButton) {
        scrollToOffset(mScrollOffset - mRowHeight);
      }
      unsigned long dummy;
      Delay(3, &dummy);
    } while (StillDown());
  } else if (part == kInDownButton) {
    do {
      Point mousePt;
      GetMouse(&mousePt);
      if (TestControl(mVScrollbar, mousePt) == kInDownButton) {
        scrollToOffset(mScrollOffset + mRowHeight);
      }
      unsigned long dummy;
      Delay(3, &dummy);
    } while (StillDown());
  } else if (part == kInPageUp) {
    scrollToOffset(mScrollOffset - (visibleHeight - mRowHeight));
  } else if (part == kInPageDown) {
    scrollToOffset(mScrollOffset + (visibleHeight - mRowHeight));
  }

  return true;
}

bool ColumnListViewImpl::handleClick(Point localPt) {
  Rect bounds = absoluteFrame();

  fprintf(stderr, "[CLV-DBG] ColumnListView::handleClick pt=(%d,%d) bounds=(%d,%d,%d,%d)\n",
    localPt.h, localPt.v, bounds.left, bounds.top, bounds.right, bounds.bottom);

  if (!PtInRect(localPt, &bounds)) {
    fprintf(stderr, "[CLV-DBG]   -> PtInRect FAILED, returning false\n");
    return false;
  }

  // If editing, check if click is within the editor field
  if (mEditTE && sActiveEditor == this) {
    if (PtInRect(localPt, &mEditRect)) {
      // Click within editor — reposition cursor via TEClick
      TEClick(localPt, false, mEditTE);
      return true;
    }
    // Click outside editor — commit and continue
    endEditing(true);
  }

  // Check scrollbar
  int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
  int headerH = mShowsHeaders ? kHeaderHeight : 0;
  int borderInset = mShowsBorder ? 1 : 0;
  int visibleHeight = (bounds.bottom - bounds.top) - (2 * borderInset) - headerH;
  bool needsScrollbar = mShowsScrollbar && (contentHeight > visibleHeight);

  if (needsScrollbar && handleScrollbarClick(localPt)) {
    return true;
  }

  // Content area coordinates
  Rect contentBounds = bounds;
  contentBounds.left += borderInset;
  contentBounds.top += borderInset + headerH;
  contentBounds.right -= borderInset;
  contentBounds.bottom -= borderInset;
  if (needsScrollbar) {
    contentBounds.right -= kScrollbarWidth;
  }

  // Click in header area - ignore
  if (localPt.v < contentBounds.top) return true;

  int relX = localPt.h - contentBounds.left;
  int relY = localPt.v - contentBounds.top + mScrollOffset;

  int clickedRow = rowIndexAtPoint(relY);
  if (clickedRow < 0 || clickedRow >= static_cast<int>(mVisibleRows.size())) {
    return false;
  }

  const VisibleRow& row = mVisibleRows[clickedRow];
  int colIndex = columnAtX(relX, contentBounds);

  // Check for disclosure triangle click (hierarchical, first column)
  if (mHierarchical && colIndex == 0 && row.hasChildren) {
    int triEndX = triangleEndXForRow(row);
    if (relX < triEndX) {
      // Save row ID before expandItem/collapseItem calls
      // rebuildVisibleRows(), which invalidates the row reference.
      std::string rowId = row.id;
      if (row.isExpanded) {
        collapseItem(rowId);
      } else {
        expandItem(rowId);
      }
      if (mOnExpandToggle) {
        mOnExpandToggle(rowId);
      }
      return true;
    }
  }

  // Check for checkbox click
  if (colIndex >= 0 && colIndex < static_cast<int>(row.source->cells.size())) {
    const auto& cell = row.source->cells[colIndex];
    if (cell.type == CellCheckbox) {
      if (mOnCheckboxToggle) {
        lastEventCol = colIndex;
        lastEventChecked = !cell.checked;
        mOnCheckboxToggle(row.id);
      }
      return true;
    }

    // Check for editable text click
    // Placeholder cells (textfields) start editing on first click;
    // regular cells use Finder-like behavior (only if already selected)
    if (cell.editable && cell.type == CellText && mOnCellEdit
        && (mSelectedRowId == row.id || !cell.placeholder.empty())) {
      mSelectedRowId = row.id;
      beginEditing(row.id, colIndex, &localPt);
      return true;
    }
  }

  // Row selection
  mSelectedRowId = row.id;
  sFocusedList = this;
  if (mOnSelection) {
    mOnSelection(row.id);
  }
  return true;
}

void ColumnListViewImpl::handleDrag(Point localPt) {
  // Native scrollbar handles its own drag tracking via StillDown()
}

void ColumnListViewImpl::handleMouseUp(Point /*localPt*/) {
  // Native scrollbar handles its own mouse up
}

// ============================================================================
// In-place Editing
// ============================================================================

void ColumnListViewImpl::beginEditing(const std::string& rowId, int colIndex,
                                      Point* clickPt) {
  // Find the row index
  int rowIndex = -1;
  for (size_t i = 0; i < mVisibleRows.size(); i++) {
    if (mVisibleRows[i].id == rowId) {
      rowIndex = static_cast<int>(i);
      break;
    }
  }
  if (rowIndex < 0) return;

  const auto& row = mVisibleRows[rowIndex];
  if (colIndex >= static_cast<int>(row.source->cells.size())) return;
  const auto& cell = row.source->cells[colIndex];

  // Calculate cell rect (must match draw()'s content bounds exactly)
  Rect bounds = absoluteFrame();
  int headerH = mShowsHeaders ? kHeaderHeight : 0;
  int borderInset = mShowsBorder ? 1 : 0;
  Rect contentBounds = bounds;
  contentBounds.left += borderInset;
  contentBounds.top += borderInset + headerH;
  contentBounds.right -= borderInset;
  contentBounds.bottom -= borderInset;

  // Account for scrollbar, same as draw()
  int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
  int visibleHeight = contentBounds.bottom - contentBounds.top;
  if (mShowsScrollbar && contentHeight > visibleHeight) {
    contentBounds.right -= kScrollbarWidth;
  }

  mEditRect = cellRectForRow(rowIndex, colIndex, contentBounds);
  InsetRect(&mEditRect, 2, 2);  // Inset inside the chrome frame

  // Create TE with a wide destRect for horizontal scrolling
  Rect destRect = mEditRect;
  destRect.right = destRect.left + 2000;  // Wide enough for any text
  mEditTE = TENew(&destRect, &mEditRect);
  if (!mEditTE) return;

  // For placeholder cells, start with empty text so user doesn't have to delete it
  if (!cell.placeholder.empty() && cell.text.empty()) {
    TESetText("", 0, mEditTE);
  } else {
    TESetText(cell.text.c_str(), cell.text.length(), mEditTE);
  }
  TEActivate(mEditTE);

  if (clickPt) {
    // Mouse-initiated: place cursor at click position
    TEClick(*clickPt, false, mEditTE);
  } else {
    // Keyboard-initiated (Enter): select all
    TESetSelect(0, 32767, mEditTE);
  }

  mEditingRowIndex = rowIndex;
  mEditingColIndex = colIndex;
  sActiveEditor = this;
}

void ColumnListViewImpl::endEditing(bool save) {
  if (!mEditTE) return;

  if (save && mOnCellEdit && mEditingRowIndex >= 0 &&
      mEditingRowIndex < static_cast<int>(mVisibleRows.size())) {
    CharsHandle text = TEGetText(mEditTE);
    int len = (*mEditTE)->teLength;
    lastEventCol = mEditingColIndex;
    lastEventText = std::string(reinterpret_cast<const char*>(*text), len);
    mOnCellEdit(mVisibleRows[mEditingRowIndex].id);
  }

  TEDispose(mEditTE);
  mEditTE = nullptr;
  mEditingRowIndex = -1;
  mEditingColIndex = -1;

  if (sActiveEditor == this) {
    sActiveEditor = nullptr;
  }

  // Invalidate to erase edit field
  Rect bounds = absoluteFrame();
  InvalRect(&bounds);

}

void ColumnListViewImpl::autoScrollTE() {
  if (!mEditTE) return;

  // Measure caret X: width of text up to selStart
  int selPos = (*mEditTE)->selStart;
  CharsHandle text = TEGetText(mEditTE);
  int textLen = selPos;

  // Save/restore port text state
  TextFont(mFontID);
  TextSize(mFontSize);
  TextFace(normal);

  // Measure text width up to caret
  int caretX = TextWidth(*text, 0, textLen);

  // destRect.left is the scroll offset relative to viewRect.left
  int viewLeft = mEditRect.left;
  int viewRight = mEditRect.right;
  int viewWidth = viewRight - viewLeft;
  int destLeft = (*mEditTE)->destRect.left;
  int caretScreen = destLeft + caretX;

  // Margin so caret doesn't sit right at the edge
  int margin = 8;

  if (caretScreen > viewRight - margin) {
    // Scroll left: shift destRect so caret is near the right edge
    int newDestLeft = viewRight - margin - caretX;
    (*mEditTE)->destRect.left = newDestLeft;
    (*mEditTE)->destRect.right = newDestLeft + 2000;
    InvalRect(&mEditRect);
  } else if (caretScreen < viewLeft + margin) {
    // Scroll right: shift destRect so caret is near the left edge
    int newDestLeft = viewLeft + margin - caretX;
    if (newDestLeft > viewLeft) newDestLeft = viewLeft;  // Don't scroll past start
    (*mEditTE)->destRect.left = newDestLeft;
    (*mEditTE)->destRect.right = newDestLeft + 2000;
    InvalRect(&mEditRect);
  }
}

void ColumnListViewImpl::beginEditingDeferred(const std::string& rowId, int colIndex) {
  mDeferredEditRowId = rowId;
  mDeferredEditColIndex = colIndex;
  setNeedsRedraw();  // Ensure a draw pass happens to consume the request
}

int ColumnListViewImpl::firstEditableColumn(const std::string& rowId) const {
  for (const auto& vr : mVisibleRows) {
    if (vr.id == rowId) {
      for (size_t i = 0; i < vr.source->cells.size(); i++) {
        if (vr.source->cells[i].editable) {
          return static_cast<int>(i);
        }
      }
      return -1;
    }
  }
  return -1;
}

bool ColumnListViewImpl::handleKeyEvent(const EventRecord& event) {
  // If actively editing, route keys to the editor
  if (sActiveEditor && sActiveEditor->mEditTE) {
    char key = event.message & charCodeMask;
    if (key == 0x0D || key == 0x03) {  // Return or Enter
      sActiveEditor->endEditing(true);
      return true;
    }
    if (key == 0x1B) {  // Escape
      sActiveEditor->endEditing(false);
      return true;
    }

    TEKey(key, sActiveEditor->mEditTE);
    sActiveEditor->autoScrollTE();
    return true;
  }

  // When not editing, Return/Enter on focused list starts editing
  if (sFocusedList && !sFocusedList->mSelectedRowId.empty()) {
    char key = event.message & charCodeMask;
    if (key == 0x0D || key == 0x03) {
      int col = sFocusedList->firstEditableColumn(sFocusedList->mSelectedRowId);
      if (col >= 0) {
        sFocusedList->beginEditing(sFocusedList->mSelectedRowId, col);
        return true;
      }
    }
  }

  return false;
}

void ColumnListViewImpl::idleTick() {
  if (sActiveEditor && sActiveEditor->mEditTE) {
    TEIdle(sActiveEditor->mEditTE);
  }
}

// ============================================================================
// Scroll support
// ============================================================================

void ColumnListViewImpl::setParentScrollOffset(int offset) {
  mScrollOffset = offset;
}

void ColumnListViewImpl::setShowsScrollbar(bool shows) {
  mShowsScrollbar = shows;
}

int ColumnListViewImpl::scrollableContentHeight() const {
  int headerH = mShowsHeaders ? kHeaderHeight : 0;
  return headerH + static_cast<int>(mVisibleRows.size()) * mRowHeight;
}

} // namespace ClassicUI

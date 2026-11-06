/*
 * ResourceView - Load ClassicUI view trees from CUIv resources
 *
 * Parses CUIv binary data and constructs a ClassicUI view hierarchy.
 */

#include "ResourceView.h"
#include "ClassicUI.h"
#include "Text.h"
#include "TextField.h"
#include "TextEditor.h"
#include "Button.h"
#include "Checkbox.h"
#ifdef CLASSICUI_HAS_GA_CONTROLS
#include "RadioButton.h"
#include "GroupBox.h"
#include "ProgressBar.h"
#include "ChasingArrows.h"
#endif
#include "Divider.h"
#include "Rectangle.h"
#include "Image.h"
#include "ScrollView.h"
#include "PopupMenu.h"
#include "MenuBar.h"
#include "OutlineView.h"
#ifdef CLASSICUI_HAS_COLUMN_LIST_VIEW
#include "ColumnListView.h"
#endif

#include <cstring>

#include <yoga/Yoga.h>

namespace ClassicUI {

// ============================================================================
// Binary format constants
// ============================================================================

// View type tags (matching CUIvEncoder.swift ViewType.binaryTag)
enum CUIvTypeTag : unsigned short {
    kTypeVStack     = 0x0001,
    kTypeHStack     = 0x0002,
    kTypeScrollView = 0x0003,
    kTypeList       = 0x0004,
    kTypeGroupBox   = 0x0005,
    kTypeText       = 0x0010,
    kTypeButton     = 0x0011,
    kTypeCheckbox   = 0x0012,
    kTypeRadioButton= 0x0013,
    kTypeTextField  = 0x0014,
    kTypeSeparator  = 0x0020,
    kTypeSpacer     = 0x0021,
    kTypeProgressBar= 0x0022,
    kTypePopupMenu  = 0x0023,
    kTypeIcon       = 0x0024,
    kTypeTextEditor = 0x0015,
    kTypeRectangle  = 0x0025,
    kTypeImage      = 0x0026,
    kTypeOutlineView= 0x0030,
    kTypeChasingArrows = 0x0031,
    kTypeColumnListView = 0x0032,
};

// Layout TLV tags (matching CUIvEncoder.swift LayoutTag)
enum CUIvLayoutTag : unsigned char {
    kLayoutFlexDirection  = 0x01,
    kLayoutJustifyContent = 0x02,
    kLayoutAlignItems     = 0x03,
    kLayoutAlignSelf      = 0x04,
    kLayoutFlexGrow       = 0x05,
    kLayoutFlexShrink     = 0x06,
    kLayoutWidth          = 0x10,
    kLayoutHeight         = 0x11,
    kLayoutMinWidth       = 0x12,
    kLayoutMinHeight      = 0x13,
    kLayoutMaxWidth       = 0x14,
    kLayoutMaxHeight      = 0x15,
    kLayoutMarginTop      = 0x20,
    kLayoutMarginBottom   = 0x21,
    kLayoutMarginLeft     = 0x22,
    kLayoutMarginRight    = 0x23,
    kLayoutPaddingTop     = 0x30,
    kLayoutPaddingBottom  = 0x31,
    kLayoutPaddingLeft    = 0x32,
    kLayoutPaddingRight   = 0x33,
    kLayoutGap            = 0x40,
    kLayoutPositionType   = 0x41,
    kLayoutPositionTop    = 0x50,
    kLayoutPositionBottom = 0x51,
    kLayoutPositionLeft   = 0x52,
    kLayoutPositionRight  = 0x53,
};

// Layout value types
enum CUIvValueType : unsigned char {
    kValuePoints  = 0x00,
    kValuePercent = 0x01,
    kValueAuto    = 0x02,
};

// ============================================================================
// Binary reading helpers
// ============================================================================

struct CUIvReader {
    const unsigned char* ptr;
    const unsigned char* end;

    bool hasBytes(long count) const {
        return (end - ptr) >= count;
    }

    unsigned short readUInt16() {
        if (!hasBytes(2)) return 0;
        unsigned short val = (static_cast<unsigned short>(ptr[0]) << 8)
                           | static_cast<unsigned short>(ptr[1]);
        ptr += 2;
        return val;
    }

    float readFloat32() {
        if (!hasBytes(4)) return 0.0f;
        unsigned long bits = (static_cast<unsigned long>(ptr[0]) << 24)
                           | (static_cast<unsigned long>(ptr[1]) << 16)
                           | (static_cast<unsigned long>(ptr[2]) << 8)
                           | static_cast<unsigned long>(ptr[3]);
        ptr += 4;
        float result;
        // Type-pun via memcpy (safe, no strict-aliasing violation)
        memcpy(&result, &bits, sizeof(float));
        return result;
    }

    unsigned char readByte() {
        if (!hasBytes(1)) return 0;
        unsigned char val = *ptr;
        ptr += 1;
        return val;
    }

    std::string readPascalString() {
        if (!hasBytes(1)) return "";
        unsigned char length = readByte();
        if (length == 0) return "";
        if (!hasBytes(length)) return "";
        std::string result(reinterpret_cast<const char*>(ptr), length);
        ptr += length;
        return result;
    }

    void skip(long count) {
        if (hasBytes(count)) {
            ptr += count;
        } else {
            ptr = end;
        }
    }
};

// ============================================================================
// Parsed node data
// ============================================================================

// Button style constants (matching CUIv flags bits 5-7)
enum ButtonStyleType : unsigned char {
    kButtonStylePush = 0,
};

struct CUIvColumnDef {
    std::string id;
    std::string title;
    unsigned short width;
    unsigned char alignment;
    unsigned char cellType;   // 0=empty, 1=text, 2=checkbox, 3=custom
    unsigned char cellFlags;  // bit 0 = isEditable, bit 1 = hasFlexGrow
    int flexGrow;             // flex grow factor (0 = fixed width)
    std::vector<unsigned char> prototypeData;  // raw CUIv sub-tree for cellType 3

    CUIvColumnDef() : width(100), alignment(0), cellType(1), cellFlags(0), flexGrow(0) {}
};

struct CUIvProps {
    std::string name;
    std::string title;
    bool bold = false;
    bool isDefault = false;
    bool isChecked = false;
    bool readOnly = false;
    bool showsBorder = false;
    bool isIndeterminate = false;
    unsigned char buttonStyle = kButtonStylePush;
    unsigned short fontSize = 0;
    unsigned short spacing = 0;
    std::string placeholder;
    unsigned short progress = 0;
    std::vector<std::string> options;
    std::string groupTitle;
    std::string bindingId;
    std::string actionId;
    // Column list properties
    std::vector<CUIvColumnDef> columns;
    unsigned char selectionMode = 1;
    unsigned char columnListFlags = 0;  // bit 0: showsBorder, bit 1: isHierarchical, bit 2: showsHeaders
};

// ============================================================================
// Layout application
// ============================================================================

static void applyLayoutTLV(YGNodeRef node, CUIvReader& reader, long layoutLength) {
    const unsigned char* layoutEnd = reader.ptr + layoutLength;

    while (reader.ptr < layoutEnd) {
        unsigned char tag = reader.readByte();

        switch (tag) {
            case kLayoutFlexDirection: {
                unsigned char val = reader.readByte();
                YGFlexDirection dir;
                switch (val) {
                    case 0: dir = YGFlexDirectionColumn; break;
                    case 1: dir = YGFlexDirectionRow; break;
                    case 2: dir = YGFlexDirectionColumnReverse; break;
                    case 3: dir = YGFlexDirectionRowReverse; break;
                    default: dir = YGFlexDirectionColumn; break;
                }
                YGNodeStyleSetFlexDirection(node, dir);
                break;
            }

            case kLayoutJustifyContent: {
                unsigned char val = reader.readByte();
                YGJustify jc;
                switch (val) {
                    case 0: jc = YGJustifyFlexStart; break;
                    case 1: jc = YGJustifyCenter; break;
                    case 2: jc = YGJustifyFlexEnd; break;
                    case 3: jc = YGJustifySpaceBetween; break;
                    case 4: jc = YGJustifySpaceAround; break;
                    case 5: jc = YGJustifySpaceEvenly; break;
                    default: jc = YGJustifyFlexStart; break;
                }
                YGNodeStyleSetJustifyContent(node, jc);
                break;
            }

            case kLayoutAlignItems: {
                unsigned char val = reader.readByte();
                YGAlign align;
                switch (val) {
                    case 0: align = YGAlignFlexStart; break;
                    case 1: align = YGAlignCenter; break;
                    case 2: align = YGAlignFlexEnd; break;
                    case 3: align = YGAlignStretch; break;
                    case 4: align = YGAlignBaseline; break;
                    default: align = YGAlignStretch; break;
                }
                YGNodeStyleSetAlignItems(node, align);
                break;
            }

            case kLayoutAlignSelf: {
                unsigned char val = reader.readByte();
                YGAlign align;
                switch (val) {
                    case 0: align = YGAlignAuto; break;
                    case 1: align = YGAlignFlexStart; break;
                    case 2: align = YGAlignCenter; break;
                    case 3: align = YGAlignFlexEnd; break;
                    case 4: align = YGAlignStretch; break;
                    case 5: align = YGAlignBaseline; break;
                    default: align = YGAlignAuto; break;
                }
                YGNodeStyleSetAlignSelf(node, align);
                break;
            }

            case kLayoutFlexGrow: {
                float val = reader.readFloat32();
                YGNodeStyleSetFlexGrow(node, val);
                break;
            }

            case kLayoutFlexShrink: {
                float val = reader.readFloat32();
                YGNodeStyleSetFlexShrink(node, val);
                break;
            }

            // Size properties (width, height, min/max variants)
            case kLayoutWidth:
            case kLayoutHeight:
            case kLayoutMinWidth:
            case kLayoutMinHeight:
            case kLayoutMaxWidth:
            case kLayoutMaxHeight: {
                unsigned char valueType = reader.readByte();
                float val = reader.readFloat32();

                switch (tag) {
                    case kLayoutWidth:
                        if (valueType == kValuePoints) YGNodeStyleSetWidth(node, val);
                        else if (valueType == kValuePercent) YGNodeStyleSetWidthPercent(node, val);
                        else YGNodeStyleSetWidthAuto(node);
                        break;
                    case kLayoutHeight:
                        if (valueType == kValuePoints) YGNodeStyleSetHeight(node, val);
                        else if (valueType == kValuePercent) YGNodeStyleSetHeightPercent(node, val);
                        else YGNodeStyleSetHeightAuto(node);
                        break;
                    case kLayoutMinWidth:
                        if (valueType == kValuePoints) YGNodeStyleSetMinWidth(node, val);
                        else if (valueType == kValuePercent) YGNodeStyleSetMinWidthPercent(node, val);
                        break;
                    case kLayoutMinHeight:
                        if (valueType == kValuePoints) YGNodeStyleSetMinHeight(node, val);
                        else if (valueType == kValuePercent) YGNodeStyleSetMinHeightPercent(node, val);
                        break;
                    case kLayoutMaxWidth:
                        if (valueType == kValuePoints) YGNodeStyleSetMaxWidth(node, val);
                        else if (valueType == kValuePercent) YGNodeStyleSetMaxWidthPercent(node, val);
                        break;
                    case kLayoutMaxHeight:
                        if (valueType == kValuePoints) YGNodeStyleSetMaxHeight(node, val);
                        else if (valueType == kValuePercent) YGNodeStyleSetMaxHeightPercent(node, val);
                        break;
                }
                break;
            }

            // Margin properties
            case kLayoutMarginTop:
            case kLayoutMarginBottom:
            case kLayoutMarginLeft:
            case kLayoutMarginRight: {
                unsigned char valueType = reader.readByte();
                float val = reader.readFloat32();
                YGEdge edge;
                switch (tag) {
                    case kLayoutMarginTop: edge = YGEdgeTop; break;
                    case kLayoutMarginBottom: edge = YGEdgeBottom; break;
                    case kLayoutMarginLeft: edge = YGEdgeLeft; break;
                    case kLayoutMarginRight: edge = YGEdgeRight; break;
                    default: edge = YGEdgeTop; break;
                }
                if (valueType == kValuePoints) YGNodeStyleSetMargin(node, edge, val);
                else if (valueType == kValuePercent) YGNodeStyleSetMarginPercent(node, edge, val);
                else YGNodeStyleSetMarginAuto(node, edge);
                break;
            }

            // Padding properties
            case kLayoutPaddingTop:
            case kLayoutPaddingBottom:
            case kLayoutPaddingLeft:
            case kLayoutPaddingRight: {
                unsigned char valueType = reader.readByte();
                float val = reader.readFloat32();
                YGEdge edge;
                switch (tag) {
                    case kLayoutPaddingTop: edge = YGEdgeTop; break;
                    case kLayoutPaddingBottom: edge = YGEdgeBottom; break;
                    case kLayoutPaddingLeft: edge = YGEdgeLeft; break;
                    case kLayoutPaddingRight: edge = YGEdgeRight; break;
                    default: edge = YGEdgeTop; break;
                }
                if (valueType == kValuePoints) YGNodeStyleSetPadding(node, edge, val);
                else if (valueType == kValuePercent) YGNodeStyleSetPaddingPercent(node, edge, val);
                break;
            }

            case kLayoutGap: {
                float val = reader.readFloat32();
                YGNodeStyleSetGap(node, YGGutterAll, val);
                break;
            }

            case kLayoutPositionType: {
                unsigned char val = reader.readByte();
                YGPositionType posType;
                switch (val) {
                    case 0: posType = YGPositionTypeRelative; break;
                    case 1: posType = YGPositionTypeAbsolute; break;
                    default: posType = YGPositionTypeRelative; break;
                }
                YGNodeStyleSetPositionType(node, posType);
                break;
            }

            case kLayoutPositionTop:
            case kLayoutPositionBottom:
            case kLayoutPositionLeft:
            case kLayoutPositionRight: {
                unsigned char valueType = reader.readByte();
                float val = reader.readFloat32();
                YGEdge edge;
                switch (tag) {
                    case kLayoutPositionTop: edge = YGEdgeTop; break;
                    case kLayoutPositionBottom: edge = YGEdgeBottom; break;
                    case kLayoutPositionLeft: edge = YGEdgeLeft; break;
                    case kLayoutPositionRight: edge = YGEdgeRight; break;
                    default: edge = YGEdgeTop; break;
                }
                if (valueType == kValuePoints) YGNodeStyleSetPosition(node, edge, val);
                else if (valueType == kValuePercent) YGNodeStyleSetPositionPercent(node, edge, val);
                break;
            }

            default:
                // Unknown tag - we can't know its size, so bail out
                reader.ptr = layoutEnd;
                break;
        }
    }

    // Ensure we're exactly at the end
    reader.ptr = layoutEnd;
}

// ============================================================================
// Node parsing and view construction
// ============================================================================

static CUIvProps readProperties(CUIvReader& reader, long propsLength) {
    CUIvProps props;
    const unsigned char* propsEnd = reader.ptr + propsLength;

    props.name = reader.readPascalString();
    props.title = reader.readPascalString();

    unsigned short flags = reader.readUInt16();
    props.bold = (flags & 0x0001) != 0;
    props.isDefault = (flags & 0x0002) != 0;
    props.isChecked = (flags & 0x0004) != 0;
    props.readOnly = (flags & 0x0008) != 0;
    props.showsBorder = (flags & 0x0010) != 0;
    props.buttonStyle = static_cast<unsigned char>((flags >> 5) & 0x07);
    props.isIndeterminate = (flags & 0x0100) != 0;

    props.fontSize = reader.readUInt16();
    props.spacing = reader.readUInt16();

    props.placeholder = reader.readPascalString();

    props.progress = reader.readUInt16();

    unsigned short optionCount = reader.readUInt16();
    for (unsigned short i = 0; i < optionCount; i++) {
        props.options.push_back(reader.readPascalString());
    }

    props.groupTitle = reader.readPascalString();

    // Binding and action IDs (added for resource binding support)
    if (reader.ptr < propsEnd) {
        props.bindingId = reader.readPascalString();
    }
    if (reader.ptr < propsEnd) {
        props.actionId = reader.readPascalString();
    }

    // Column list properties (added for ColumnListView)
    if (reader.ptr < propsEnd) {
        unsigned char colCount = reader.readByte();
        for (unsigned char i = 0; i < colCount && reader.ptr < propsEnd; i++) {
            CUIvColumnDef col;
            col.id = reader.readPascalString();
            col.title = reader.readPascalString();
            col.width = reader.readUInt16();
            col.alignment = reader.readByte();
            if (reader.ptr < propsEnd) col.cellType = reader.readByte();
            if (reader.ptr < propsEnd) col.cellFlags = reader.readByte();
            // bit 1 = hasFlexGrow: read flexGrow byte
            if ((col.cellFlags & 0x02) && reader.ptr < propsEnd) {
                col.flexGrow = reader.readByte();
            }
            // cellType 3 = custom prototype: read inline sub-tree
            if (col.cellType == 3 && reader.ptr + 2 <= propsEnd) {
                unsigned short protoLen = reader.readUInt16();
                if (reader.ptr + protoLen <= propsEnd) {
                    col.prototypeData.assign(reader.ptr, reader.ptr + protoLen);
                    reader.ptr += protoLen;
                }
            }
            props.columns.push_back(col);
        }
    }
    if (reader.ptr < propsEnd) {
        props.selectionMode = reader.readByte();
    }
    if (reader.ptr < propsEnd) {
        props.columnListFlags = reader.readByte();
    }

    // Skip any remaining bytes in the properties block
    reader.ptr = propsEnd;
    return props;
}

static ViewPtr readNode(CUIvReader& reader, unsigned short parentTypeTag = 0);

static ViewPtr readNode(CUIvReader& reader, unsigned short parentTypeTag) {
    if (!reader.hasBytes(2)) return nullptr;

    // Type tag
    unsigned short typeTag = reader.readUInt16();

    // Properties
    unsigned short propsLength = reader.readUInt16();
    CUIvProps props = readProperties(reader, propsLength);

    // Layout
    unsigned short layoutLength = reader.readUInt16();
    // Save layout position - we'll apply it after creating the view
    const unsigned char* layoutStart = reader.ptr;
    reader.skip(layoutLength);

    // Child count
    unsigned short childCount = reader.readUInt16();

    // Read children recursively (pass our type as parent context)
    std::vector<ViewPtr> children;
    for (unsigned short i = 0; i < childCount; i++) {
        ViewPtr child = readNode(reader, typeTag);
        if (child) {
            children.push_back(child);
        }
    }

    // Create the view based on type tag
    ViewPtr view;

    switch (typeTag) {
        case kTypeVStack: {
            float spacing = static_cast<float>(props.spacing);
            ViewList childList(children.begin(), children.end());
            view = VStack(std::move(childList), spacing);
            break;
        }

        case kTypeHStack: {
            float spacing = static_cast<float>(props.spacing);
            ViewList childList(children.begin(), children.end());
            view = HStack(std::move(childList), spacing);
            break;
        }

        case kTypeText: {
            auto textView = Text(props.title);
            if (props.bold) textView->bold();
            if (props.fontSize > 0) textView->fontSize(props.fontSize);
            view = textView;
            break;
        }

        case kTypeButton: {
            auto btn = std::make_shared<ButtonView>(
                props.title, nullptr);
            if (props.isDefault) btn->setDefault(true);
            view = btn;
            break;
        }

        case kTypeCheckbox: {
            auto cb = std::make_shared<CheckboxView>(
                props.title, props.isChecked, nullptr);
            view = cb;
            break;
        }

        case kTypeTextField: {
            auto field = TextField();
            if (!props.placeholder.empty()) {
                field->placeholder(props.placeholder);
            }
            view = field;
            break;
        }

        case kTypeSeparator: {
            // Create correct orientation based on parent direction:
            // In HStack (row), use vertical divider; in VStack (column), use horizontal
            if (parentTypeTag == kTypeHStack) {
                view = VDivider();
            } else {
                view = HDivider();
            }
            break;
        }

        case kTypeSpacer: {
            view = Spacer();
            break;
        }

        case kTypeScrollView: {
            auto scroll = std::make_shared<ScrollViewImpl>();
            if (!children.empty()) {
                scroll->setContent(children[0]);
            }
            view = scroll;
            break;
        }

        case kTypePopupMenu: {
            // Build menu items from options
            std::vector<MenuItemConfig> items;
            for (const auto& opt : props.options) {
                items.push_back(ClassicUI::MenuItem(opt));
            }
            auto popup = std::make_shared<PopupMenuView>(std::move(items));
            view = popup;
            break;
        }

        case kTypeTextEditor: {
            auto editor = TextEditor(props.title);
            if (props.readOnly) editor->readOnly(true);
            if (props.showsBorder) editor->showsBorder(true);
            view = editor;
            break;
        }

        case kTypeRectangle: {
            auto rect = Rectangle();
            rect->stroke();
            view = rect;
            break;
        }

        case kTypeImage: {
            auto img = Image();
            view = img;
            break;
        }

#ifdef CLASSICUI_HAS_GA_CONTROLS
        case kTypeGroupBox: {
            ViewList childList(children.begin(), children.end());
            std::string title = props.groupTitle.empty() ? props.title : props.groupTitle;
            view = GroupBox(title, std::move(childList));
            break;
        }

        case kTypeRadioButton: {
            auto rb = std::make_shared<RadioButtonView>(
                props.title, props.isChecked, nullptr);
            view = rb;
            break;
        }

        case kTypeProgressBar: {
            float progressValue = static_cast<float>(props.progress) / 100.0f;
            auto pb = ProgressBar(progressValue);
            if (props.isIndeterminate) {
                pb->setIndeterminate(true);
            }
            view = pb;
            break;
        }

        case kTypeChasingArrows: {
            view = ChasingArrows();
            break;
        }
#endif

        case kTypeOutlineView: {
            auto outlineView = OutlineView();
            if (props.spacing > 0) outlineView->rowHeight(props.spacing);
            view = outlineView;
            break;
        }

#ifdef CLASSICUI_HAS_COLUMN_LIST_VIEW
        case kTypeColumnListView: {
            auto colList = ColumnListView();
            // Set columns from properties
            std::vector<ListColumn> cols;
            for (const auto& cd : props.columns) {
                ListColumn lc(
                    cd.id, cd.title, cd.width,
                    static_cast<ColumnAlignment>(cd.alignment),
                    static_cast<CellType>(cd.cellType),
                    (cd.cellFlags & 0x01) != 0);
                lc.prototypeData = cd.prototypeData;
                lc.flexGrow = cd.flexGrow;
                cols.push_back(lc);
            }
            colList->setColumns(cols);
            if (props.spacing > 0) colList->rowHeight(props.spacing);
            colList->showsBorder((props.columnListFlags & 0x01) != 0);
            colList->hierarchical((props.columnListFlags & 0x02) != 0);
            colList->showsHeaders((props.columnListFlags & 0x04) != 0);
            view = colList;
            break;
        }
#endif

        default: {
            // Unknown type - create a spacer as placeholder
            view = Spacer();
            break;
        }
    }

    if (!view) return nullptr;

    // Set view ID from name
    if (!props.name.empty()) {
        view->setViewId(props.name);
    }

    // Set binding and action IDs for resource binding
    if (!props.bindingId.empty()) {
        view->setBindingId(props.bindingId);
    }
    if (!props.actionId.empty()) {
        view->setActionId(props.actionId);
    }

    // Apply layout TLV to the view's yoga node
    if (layoutLength > 0) {
        CUIvReader layoutReader;
        layoutReader.ptr = layoutStart;
        layoutReader.end = layoutStart + layoutLength;
        applyLayoutTLV(view->yogaNode(), layoutReader, layoutLength);
    }

    return view;
}

// ============================================================================
// Public API
// ============================================================================

ViewPtr LoadViewFromResource(short resID) {
    Handle resHandle = GetResource('CUIv', resID);
    if (resHandle == nullptr) return nullptr;

    HLock(resHandle);
    long size = GetHandleSize(resHandle);
    const unsigned char* data = reinterpret_cast<const unsigned char*>(*resHandle);

    ViewPtr result = LoadViewFromData(data, size);

    HUnlock(resHandle);
    ReleaseResource(resHandle);

    return result;
}

ViewPtr LoadViewFromData(const unsigned char* data, long length) {
    if (data == nullptr || length < 8) return nullptr;

    CUIvReader reader;
    reader.ptr = data;
    reader.end = data + length;

    return readNode(reader);
}

WindowInfo LoadWindowInfoFromResource(short resID) {
    WindowInfo info;

    Handle resHandle = GetResource('CUIw', resID);
    if (resHandle == nullptr) return info;

    HLock(resHandle);
    const unsigned char* ptr = reinterpret_cast<const unsigned char*>(*resHandle);
    long size = GetHandleSize(resHandle);
    if (size < 4) {
        HUnlock(resHandle);
        ReleaseResource(resHandle);
        return info;
    }

    // Skip version (2 bytes)
    ptr += 2;

    // Read Pascal string (title)
    unsigned char titleLen = *ptr++;
    if (titleLen > 0) {
        info.title = std::string(reinterpret_cast<const char*>(ptr), titleLen);
        ptr += titleLen;
    }

    // Read width and height (big-endian UInt16)
    info.width = (ptr[0] << 8) | ptr[1]; ptr += 2;
    info.height = (ptr[0] << 8) | ptr[1]; ptr += 2;

    // Skip procID (2 bytes) and flags (2 bytes)
    ptr += 4;

    // Read contentViewResID
    info.contentViewResID = (ptr[0] << 8) | ptr[1];

    HUnlock(resHandle);
    ReleaseResource(resHandle);
    return info;
}

} // namespace ClassicUI

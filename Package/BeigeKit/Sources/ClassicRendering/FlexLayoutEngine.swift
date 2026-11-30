import BeigeModels
import Foundation

/// Pure-Swift flexbox layout engine for Classic Mac view hierarchies.
///
/// Computes positioned frames for every view in a tree based on
/// ``YogaLayout`` properties. Does not perform any drawing — the
/// results are consumed by ``ClassicViewRenderer`` to position views.
enum FlexLayoutEngine {

  // MARK: - Public API

  /// Lays out root views within an implicit column container with default padding.
  ///
  /// Returns a mapping of view ID to computed frame in the container's
  /// coordinate space.
  static func layout(
    _ views: [ViewDefinition],
    in containerRect: CGRect
  ) -> [String: CGRect] {
    var frames: [String: CGRect] = [:]

    // Root acts as implicit column container with no padding and default gap
    let padding = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    let contentRect = containerRect.inset(by: padding)
    let axis = FlexAxis(isRow: false)
    let gap: CGFloat = ClassicViewRenderer.defaultSpacing

    layoutChildren(
      views,
      in: contentRect,
      axis: axis,
      justify: .flexStart,
      align: .stretch,
      gap: gap,
      frames: &frames
    )

    // Recursively lay out each child that is a container
    for view in views {
      if let frame = frames[view.id], view.type.isContainer {
        layoutNode(view, in: frame, frames: &frames)
      }
    }

    return frames
  }

  // MARK: - Recursive Layout

  /// Lays out a container node's children within its frame.
  private static func layoutNode(
    _ view: ViewDefinition,
    in rect: CGRect,
    frames: inout [String: CGRect]
  ) {
    guard view.type.isContainer else { return }

    // List uses fixed-row layout, not flex
    if view.type == .list { return }

    let layout = view.layout

    // Compute content rect (padding + chrome insets)
    let chrome = chromeInsets(for: view)
    let userPadding = resolveEdgeInsets(
      top: layout.paddingTop,
      bottom: layout.paddingBottom,
      left: layout.paddingLeft,
      right: layout.paddingRight,
      containerSize: rect.size
    )
    let totalPadding = NSEdgeInsets(
      top: chrome.top + userPadding.top,
      left: chrome.left + userPadding.left,
      bottom: chrome.bottom + userPadding.bottom,
      right: chrome.right + userPadding.right
    )
    let contentRect = rect.inset(by: totalPadding)
    guard contentRect.width > 0, contentRect.height > 0 else { return }

    // Determine flex properties
    let direction = layout.flexDirection ?? defaultDirection(for: view.type)
    let isRow = direction == .row || direction == .rowReverse
    let isReversed = direction == .columnReverse || direction == .rowReverse
    let axis = FlexAxis(isRow: isRow)
    let justify = layout.justifyContent ?? .flexStart
    let align = layout.alignItems ?? defaultAlign(for: view.type)
    let gap = CGFloat(
      layout.gap ?? Float(view.properties.spacing ?? Int(ClassicViewRenderer.defaultSpacing)))

    // A tab bar lays out only the tab it shows; the other panes take no
    // space, as the hidden views they are on the Mac.
    var laidOutChildren = view.children
    if view.type == .tabView, !view.children.isEmpty {
      let index = min(max(view.properties.selectedIndex ?? 0, 0), view.children.count - 1)
      laidOutChildren = [view.children[index]]
    }
    let children = isReversed ? laidOutChildren.reversed() : laidOutChildren

    layoutChildren(
      Array(children),
      in: contentRect,
      axis: axis,
      justify: justify,
      align: align,
      gap: gap,
      frames: &frames
    )

    // Recurse into container children
    for child in laidOutChildren {
      if let frame = frames[child.id], child.type.isContainer {
        layoutNode(child, in: frame, frames: &frames)
      }
    }
  }

  // MARK: - Core Flex Algorithm

  /// Computes child frames within a content rect using flexbox rules.
  private static func layoutChildren(
    _ children: [ViewDefinition],
    in contentRect: CGRect,
    axis: FlexAxis,
    justify: YogaLayout.JustifyContent,
    align: YogaLayout.AlignItems,
    gap: CGFloat,
    frames: inout [String: CGRect]
  ) {
    guard !children.isEmpty else { return }

    // Partition: absolute-positioned children are removed from flex flow
    let flexChildren = children.filter { $0.layout.positionType != .absolute }
    let absoluteChildren = children.filter { $0.layout.positionType == .absolute }

    // Lay out flex children in the normal flow
    layoutFlexChildren(
      flexChildren,
      in: contentRect,
      axis: axis,
      justify: justify,
      align: align,
      gap: gap,
      frames: &frames
    )

    // Position absolute children relative to the content rect
    for child in absoluteChildren {
      layoutAbsoluteChild(child, in: contentRect, frames: &frames)
    }
  }

  /// Positions an absolutely-positioned child within its parent's content rect.
  private static func layoutAbsoluteChild(
    _ child: ViewDefinition,
    in contentRect: CGRect,
    frames: inout [String: CGRect]
  ) {
    let intrinsic = ClassicViewRenderer.measure(child, maxWidth: contentRect.width)
    let childWidth =
      resolveLayoutValue(child.layout.width, against: contentRect.width)
      ?? intrinsic.width
    let childHeight =
      resolveLayoutValue(child.layout.height, against: contentRect.height)
      ?? intrinsic.height

    let posTop = resolveLayoutValue(child.layout.positionTop, against: contentRect.height)
    let posBottom = resolveLayoutValue(child.layout.positionBottom, against: contentRect.height)
    let posLeft = resolveLayoutValue(child.layout.positionLeft, against: contentRect.width)
    let posRight = resolveLayoutValue(child.layout.positionRight, against: contentRect.width)

    // Resolve X position
    let x: CGFloat
    if let left = posLeft {
      x = contentRect.minX + left
    } else if let right = posRight {
      x = contentRect.maxX - right - childWidth
    } else {
      x = contentRect.minX
    }

    // Resolve Y position
    let y: CGFloat
    if let top = posTop {
      y = contentRect.minY + top
    } else if let bottom = posBottom {
      y = contentRect.maxY - bottom - childHeight
    } else {
      y = contentRect.minY
    }

    frames[child.id] = CGRect(x: x, y: y, width: childWidth, height: childHeight)
  }

  /// Computes frames for flex-flow children (non-absolute) using flexbox rules.
  private static func layoutFlexChildren(
    _ children: [ViewDefinition],
    in contentRect: CGRect,
    axis: FlexAxis,
    justify: YogaLayout.JustifyContent,
    align: YogaLayout.AlignItems,
    gap: CGFloat,
    frames: inout [String: CGRect]
  ) {
    guard !children.isEmpty else { return }

    let containerMainSize = axis.mainSize(of: contentRect.size)
    let containerCrossSize = axis.crossSize(of: contentRect.size)

    // Step 1: Measure children and resolve sizes
    var measurements: [ChildMeasurement] = children.map { child in
      let margin = resolveEdgeInsets(
        top: child.layout.marginTop,
        bottom: child.layout.marginBottom,
        left: child.layout.marginLeft,
        right: child.layout.marginRight,
        containerSize: contentRect.size
      )

      let intrinsic = ClassicViewRenderer.measure(
        child,
        maxWidth: axis.isRow
          ? containerMainSize  // In row, maxWidth is the full main axis
          : contentRect.width - margin.left - margin.right
      )

      // Resolve explicit sizes
      let resolvedWidth = resolveLayoutValue(
        child.layout.width,
        against: contentRect.width
      )
      let resolvedHeight = resolveLayoutValue(
        child.layout.height,
        against: contentRect.height
      )

      var mainSize =
        axis.isRow
        ? (resolvedWidth ?? intrinsic.width)
        : (resolvedHeight ?? intrinsic.height)
      var crossSize =
        axis.isRow
        ? (resolvedHeight ?? intrinsic.height)
        : (resolvedWidth ?? intrinsic.width)

      // Apply min/max constraints
      if axis.isRow {
        mainSize = clampSize(
          mainSize,
          min: resolveLayoutValue(child.layout.minWidth, against: contentRect.width),
          max: resolveLayoutValue(child.layout.maxWidth, against: contentRect.width)
        )
        crossSize = clampSize(
          crossSize,
          min: resolveLayoutValue(child.layout.minHeight, against: contentRect.height),
          max: resolveLayoutValue(child.layout.maxHeight, against: contentRect.height)
        )
      } else {
        mainSize = clampSize(
          mainSize,
          min: resolveLayoutValue(child.layout.minHeight, against: contentRect.height),
          max: resolveLayoutValue(child.layout.maxHeight, against: contentRect.height)
        )
        crossSize = clampSize(
          crossSize,
          min: resolveLayoutValue(child.layout.minWidth, against: contentRect.width),
          max: resolveLayoutValue(child.layout.maxWidth, against: contentRect.width)
        )
      }

      // Spacers default to flexGrow 1; so do a tab bar's panes (its SDK
      // class stretches the tab it shows over the panel).
      let defaultGrow: Float = (child.type == .spacer || child.type == .tabItem) ? 1 : 0
      let grow = child.layout.flexGrow ?? defaultGrow
      let shrink = child.layout.flexShrink ?? 0

      // Like `flex: 1`, a growing child with no size of its own starts from
      // nothing and takes its share of the free space. Measuring it instead
      // would let fill-width content (text editors, fields) claim the whole
      // row first and push everything past the edge.
      if grow > 0, (axis.isRow ? resolvedWidth : resolvedHeight) == nil {
        mainSize =
          axis.isRow
          ? clampSize(
            0,
            min: resolveLayoutValue(child.layout.minWidth, against: contentRect.width),
            max: resolveLayoutValue(child.layout.maxWidth, against: contentRect.width)
          )
          : clampSize(
            0,
            min: resolveLayoutValue(child.layout.minHeight, against: contentRect.height),
            max: resolveLayoutValue(child.layout.maxHeight, against: contentRect.height)
          )
      }

      return ChildMeasurement(
        view: child,
        mainSize: mainSize,
        crossSize: crossSize,
        flexGrow: CGFloat(grow),
        flexShrink: CGFloat(shrink),
        margin: margin
      )
    }

    // Step 2: Flex sizing (grow/shrink)
    let totalGaps = gap * CGFloat(max(0, children.count - 1))
    let totalMainMargins = measurements.reduce(CGFloat(0)) { sum, m in
      sum
        + (axis.isRow
          ? m.margin.left + m.margin.right
          : m.margin.top + m.margin.bottom)
    }
    let totalChildMainSize = measurements.reduce(CGFloat(0)) { $0 + $1.mainSize }
    let usedSpace = totalChildMainSize + totalGaps + totalMainMargins
    let remainingSpace = containerMainSize - usedSpace

    if remainingSpace > 0 {
      // Distribute extra space via flexGrow
      let totalGrow = measurements.reduce(CGFloat(0)) { $0 + $1.flexGrow }
      if totalGrow > 0 {
        for i in measurements.indices {
          let share = (measurements[i].flexGrow / totalGrow) * remainingSpace
          measurements[i].mainSize += share
        }
      }
    } else if remainingSpace < 0 {
      // Remove deficit via flexShrink
      let totalShrink = measurements.reduce(CGFloat(0)) { $0 + $1.flexShrink * $1.mainSize }
      if totalShrink > 0 {
        let deficit = -remainingSpace
        for i in measurements.indices {
          let contribution = measurements[i].flexShrink * measurements[i].mainSize
          let share = (contribution / totalShrink) * deficit
          measurements[i].mainSize = max(0, measurements[i].mainSize - share)
        }
      }
    }

    // Step 3: Main-axis positioning (justifyContent)
    let finalTotalMain = measurements.reduce(CGFloat(0)) { $0 + $1.mainSize }
    let finalUsed = finalTotalMain + totalMainMargins
    let freeSpace = max(0, containerMainSize - finalUsed - totalGaps)

    var mainPosition: CGFloat
    var mainGap: CGFloat = gap

    switch justify {
    case .flexStart:
      mainPosition = 0
    case .flexEnd:
      mainPosition = freeSpace
    case .center:
      mainPosition = freeSpace / 2
    case .spaceBetween:
      mainPosition = 0
      if children.count > 1 {
        mainGap = (containerMainSize - finalUsed) / CGFloat(children.count - 1)
      }
    case .spaceAround:
      let segment = (containerMainSize - finalUsed) / CGFloat(children.count)
      mainPosition = segment / 2
      mainGap = segment
    case .spaceEvenly:
      let segment = (containerMainSize - finalUsed) / CGFloat(children.count + 1)
      mainPosition = segment
      mainGap = segment
    }

    // Step 4: Position each child
    for i in measurements.indices {
      let m = measurements[i]

      // Main-axis margin before
      let mainMarginBefore = axis.isRow ? m.margin.left : m.margin.top
      let mainMarginAfter = axis.isRow ? m.margin.right : m.margin.bottom
      let crossMarginBefore = axis.isRow ? m.margin.top : m.margin.left
      let crossMarginAfter = axis.isRow ? m.margin.bottom : m.margin.right

      mainPosition += mainMarginBefore

      // Cross-axis alignment
      let alignSelf = resolveAlignSelf(m.view.layout.alignSelf, fallback: align)
      let availableCross = containerCrossSize - crossMarginBefore - crossMarginAfter

      let childCrossSize: CGFloat
      let crossPosition: CGFloat

      switch alignSelf {
      case .stretch where hasDefiniteCrossSize(m.view, isRow: axis.isRow):
        childCrossSize = min(m.crossSize, availableCross)
        crossPosition = crossMarginBefore
      case .stretch:
        childCrossSize = availableCross
        crossPosition = crossMarginBefore
      case .flexStart:
        childCrossSize = min(m.crossSize, availableCross)
        crossPosition = crossMarginBefore
      case .flexEnd:
        childCrossSize = min(m.crossSize, availableCross)
        crossPosition = containerCrossSize - crossMarginAfter - childCrossSize
      case .center:
        childCrossSize = min(m.crossSize, availableCross)
        crossPosition = crossMarginBefore + (availableCross - childCrossSize) / 2
      case .baseline:
        // Treat baseline as flexStart (proper baseline would need font metrics)
        childCrossSize = min(m.crossSize, availableCross)
        crossPosition = crossMarginBefore
      }

      let frame = axis.makeRect(
        mainOrigin: mainPosition,
        crossOrigin: crossPosition,
        mainSize: m.mainSize,
        crossSize: childCrossSize,
        in: contentRect
      )
      frames[m.view.id] = frame

      mainPosition += m.mainSize + mainMarginAfter + mainGap
    }
  }

  // MARK: - Chrome Insets

  /// Container-specific decoration insets (border, title, scrollbar).
  private static func chromeInsets(for view: ViewDefinition) -> NSEdgeInsets {
    switch view.type {
    case .groupBox:
      let titleHeight: CGFloat = 14
      let padding: CGFloat = 10
      return NSEdgeInsets(
        top: titleHeight / 2 + padding,
        left: padding,
        bottom: padding,
        right: padding
      )
    case .scrollView:
      let scrollbarWidth: CGFloat = 15
      return NSEdgeInsets(
        top: 1, left: 1,
        bottom: 1, right: scrollbarWidth + 1
      )
    case .tabView:
      // TabBarView pads itself this much in the SDK: the tab strip above
      // the panel, the panel's edge around the pane it shows.
      return NSEdgeInsets(
        top: ClassicViewRenderer.tabStripHeight + ClassicViewRenderer.tabPanelPadding,
        left: ClassicViewRenderer.tabPanelPadding,
        bottom: ClassicViewRenderer.tabPanelPadding,
        right: ClassicViewRenderer.tabPanelPadding
      )
    default:
      return .zero
    }
  }

  // MARK: - Defaults

  private static func defaultDirection(for type: ViewType) -> YogaLayout.FlexDirection {
    type == .hStack ? .row : .column
  }

  private static func defaultAlign(for type: ViewType) -> YogaLayout.AlignItems {
    .stretch
  }

  // MARK: - Resolution Helpers

  /// Converts a LayoutValue to concrete points. Returns nil for auto/nil.
  private static func resolveLayoutValue(
    _ value: YogaLayout.LayoutValue?,
    against containerDimension: CGFloat
  ) -> CGFloat? {
    switch value {
    case .points(let v): CGFloat(v)
    case .percent(let v): containerDimension * CGFloat(v) / 100
    case .auto, nil: nil
    }
  }

  /// Converts margin/padding edge values to NSEdgeInsets.
  private static func resolveEdgeInsets(
    top: YogaLayout.LayoutValue?,
    bottom: YogaLayout.LayoutValue?,
    left: YogaLayout.LayoutValue?,
    right: YogaLayout.LayoutValue?,
    containerSize: CGSize
  ) -> NSEdgeInsets {
    NSEdgeInsets(
      top: resolveLayoutValue(top, against: containerSize.height) ?? 0,
      left: resolveLayoutValue(left, against: containerSize.width) ?? 0,
      bottom: resolveLayoutValue(bottom, against: containerSize.height) ?? 0,
      right: resolveLayoutValue(right, against: containerSize.width) ?? 0
    )
  }

  /// Clamps a size value between optional min and max bounds.
  private static func clampSize(
    _ value: CGFloat,
    min minVal: CGFloat?,
    max maxVal: CGFloat?
  ) -> CGFloat {
    var result = value
    if let minVal { result = max(result, minVal) }
    if let maxVal { result = min(result, maxVal) }
    return result
  }

  /// Resolves alignSelf, falling back to the container's alignItems.
  /// Yoga stretches a child across the cross axis only when its size there
  /// is auto. A size set in the document is definite, and so is the size of
  /// a control the SDK sizes itself when it's created.
  private static func hasDefiniteCrossSize(_ view: ViewDefinition, isRow: Bool) -> Bool {
    switch isRow ? view.layout.height : view.layout.width {
    case .points, .percent: return true
    case .auto: return false
    case nil: return selfSizingTypes.contains(view.type)
    }
  }

  /// Views whose SDK class sets a Yoga width and height in its constructor.
  private static let selfSizingTypes: Set<ViewType> = [
    .button, .checkbox, .radioButton, .popupMenu, .text, .chasingArrows, .icon, .image,
    .datePicker,
  ]

  private static func resolveAlignSelf(
    _ alignSelf: YogaLayout.AlignSelf?,
    fallback: YogaLayout.AlignItems
  ) -> YogaLayout.AlignItems {
    switch alignSelf {
    case nil, .auto:
      return fallback
    case .flexStart:
      return .flexStart
    case .center:
      return .center
    case .flexEnd:
      return .flexEnd
    case .stretch:
      return .stretch
    case .baseline:
      return .baseline
    }
  }
}

// MARK: - FlexAxis

/// Abstracts over row/column direction so layout code is written once.
private struct FlexAxis {
  let isRow: Bool

  func mainSize(of size: CGSize) -> CGFloat {
    isRow ? size.width : size.height
  }

  func crossSize(of size: CGSize) -> CGFloat {
    isRow ? size.height : size.width
  }

  /// Creates a rect from main/cross coordinates within a container rect.
  func makeRect(
    mainOrigin: CGFloat,
    crossOrigin: CGFloat,
    mainSize: CGFloat,
    crossSize: CGFloat,
    in container: CGRect
  ) -> CGRect {
    if isRow {
      return CGRect(
        x: container.minX + mainOrigin,
        y: container.minY + crossOrigin,
        width: mainSize,
        height: crossSize
      )
    } else {
      return CGRect(
        x: container.minX + crossOrigin,
        y: container.minY + mainOrigin,
        width: crossSize,
        height: mainSize
      )
    }
  }
}

// MARK: - ChildMeasurement

/// Intermediate per-child data during flex layout computation.
private struct ChildMeasurement {
  let view: ViewDefinition
  var mainSize: CGFloat
  var crossSize: CGFloat
  var flexGrow: CGFloat
  var flexShrink: CGFloat
  var margin: NSEdgeInsets
}

// MARK: - CGRect + NSEdgeInsets

extension CGRect {
  /// Insets the rect by the given edge insets.
  fileprivate func inset(by insets: NSEdgeInsets) -> CGRect {
    CGRect(
      x: minX + insets.left,
      y: minY + insets.top,
      width: max(0, width - insets.left - insets.right),
      height: max(0, height - insets.top - insets.bottom)
    )
  }
}

extension NSEdgeInsets {
  fileprivate static var zero: NSEdgeInsets {
    NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
  }
}

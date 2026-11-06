import Foundation

/// Pixel drawing on an icon bitmap: the IconForge algorithms. A nil colour
/// erases.
extension IconBitmap {
  public mutating func plot(_ x: Int, _ y: Int, _ color: RGBColor?) {
    self[x, y] = color.map(IconPixel.init) ?? .clear
  }

  /// Bresenham's line.
  public mutating func line(from start: (x: Int, y: Int), to end: (x: Int, y: Int), color: RGBColor?) {
    var x0 = start.x
    var y0 = start.y
    let dx = abs(end.x - x0)
    let dy = -abs(end.y - y0)
    let sx = x0 < end.x ? 1 : -1
    let sy = y0 < end.y ? 1 : -1
    var err = dx + dy
    while true {
      plot(x0, y0, color)
      if x0 == end.x && y0 == end.y { break }
      let e2 = 2 * err
      if e2 >= dy {
        err += dy
        x0 += sx
      }
      if e2 <= dx {
        err += dx
        y0 += sy
      }
    }
  }

  public mutating func rectangle(from start: (x: Int, y: Int), to end: (x: Int, y: Int), color: RGBColor?, filled: Bool = false) {
    let (x0, x1) = (min(start.x, end.x), max(start.x, end.x))
    let (y0, y1) = (min(start.y, end.y), max(start.y, end.y))
    for y in y0...y1 {
      for x in x0...x1 where filled || x == x0 || x == x1 || y == y0 || y == y1 {
        plot(x, y, color)
      }
    }
  }

  /// The ellipse inside the rectangle from `start` to `end`.
  public mutating func ellipse(from start: (x: Int, y: Int), to end: (x: Int, y: Int), color: RGBColor?, filled: Bool = false) {
    let (x0, x1) = (min(start.x, end.x), max(start.x, end.x))
    let (y0, y1) = (min(start.y, end.y), max(start.y, end.y))
    let cx = Double(x0 + x1) / 2
    let cy = Double(y0 + y1) / 2
    let rx = Double(x1 - x0) / 2 + 0.5
    let ry = Double(y1 - y0) / 2 + 0.5
    func inside(_ x: Int, _ y: Int) -> Bool {
      let nx = (Double(x) - cx) / rx
      let ny = (Double(y) - cy) / ry
      return nx * nx + ny * ny <= 1
    }
    for y in y0...y1 {
      for x in x0...x1 where inside(x, y) {
        // Outline: inside pixels with a 4-neighbour outside.
        if filled || !inside(x - 1, y) || !inside(x + 1, y) || !inside(x, y - 1) || !inside(x, y + 1) {
          plot(x, y, color)
        }
      }
    }
  }

  /// Fills the region of matching pixels around (x, y).
  public mutating func floodFill(_ x: Int, _ y: Int, color: RGBColor?) {
    guard contains(x, y) else { return }
    let target = self[x, y]
    let replacement = color.map(IconPixel.init) ?? .clear
    guard target != replacement else { return }
    var stack = [(x, y)]
    while let (px, py) = stack.popLast() {
      guard contains(px, py), self[px, py] == target else { continue }
      self[px, py] = replacement
      stack += [(px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1)]
    }
  }

  public func flippedHorizontally() -> IconBitmap {
    var result = self
    for y in 0..<height {
      for x in 0..<width { result[x, y] = self[width - 1 - x, y] }
    }
    return result
  }

  /// Every pixel moved by (dx, dy); pixels pushed off the edge are lost.
  public func offset(dx: Int, dy: Int) -> IconBitmap {
    var result = IconBitmap(width: width, height: height)
    for y in 0..<height {
      for x in 0..<width { result[x + dx, y + dy] = self[x, y] }
    }
    return result
  }
}

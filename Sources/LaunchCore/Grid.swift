import CoreGraphics
import Foundation

/// Positions are in the flipped coordinates of a single page.
public struct Grid {
    public enum Style {
        case home, folder
    }

    public let columns: Int
    public let rows: Int
    public let area: CGRect
    public let iconSize: CGFloat

    public var capacity: Int { columns * rows }
    public var cellWidth: CGFloat { area.width / CGFloat(columns) }
    public var cellHeight: CGFloat { area.height / CGFloat(rows) }

    public init(bounds: CGRect, folder: Bool) {
        self.init(bounds: bounds, style: folder ? .folder : .home)
    }

    public init(bounds: CGRect, style: Style) {
        columns = 7
        rows = 5
        // A folder uses the same seven columns as the home grid. Its board
        // already sits inside the panel margins.
        let width = min(bounds.width * (style == .home ? 7 / 8 : 1), bounds.height * 1.84)
        let height = min(bounds.height, width * 0.72)
        area = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        iconSize = floor(min(width / CGFloat(columns) * 0.66, height / CGFloat(rows) * 0.65, 180))
    }

    public func cell(_ index: Int) -> CGRect {
        CGRect(x: area.minX + CGFloat(index % columns) * cellWidth,
               y: area.minY + CGFloat(index / columns) * cellHeight,
               width: cellWidth, height: cellHeight)
    }

    public func icon(_ index: Int) -> CGRect {
        let rect = cell(index)
        return CGRect(x: rect.midX - iconSize / 2, y: rect.midY - iconSize / 2 - min(11, cellHeight * 0.09),
                      width: iconSize, height: iconSize)
    }

    public func slot(at point: CGPoint) -> Int {
        let row = min(rows - 1, max(0, Int((point.y - area.minY) / cellHeight)))
        let col = min(columns - 1, max(0, Int((point.x - area.minX) / cellWidth)))
        return row * columns + col
    }

    public func hit(at point: CGPoint, count: Int) -> Int? {
        guard area.contains(point) else { return nil }
        let index = slot(at: point)
        let rect = icon(index).insetBy(dx: -4, dy: -4)
        let label = CGRect(x: cell(index).minX + 4, y: rect.maxY - 10, width: cellWidth - 8, height: 24)
        return index < count && (rect.contains(point) || label.contains(point)) ? index : nil
    }

    public enum Drop: Equatable {
        case group(Int)
        case insert(Int)
    }

    /// The central region groups, the outer edges insert before/after the icon.
    /// Layout.move uses a final slot (after removing the source).
    public func drop(at point: CGPoint, count: Int, source: Int?, canGroup: Bool) -> Drop {
        let index = slot(at: point)
        let rect = icon(index)
        if canGroup, index < count, index != source,
           rect.insetBy(dx: iconSize * 0.22, dy: iconSize * 0.22).contains(point) {
            return .group(index)
        }
        if point.y > area.maxY { return .insert(max(0, count - (source == nil ? 0 : 1))) }
        if point.y < area.minY { return .insert(0) }
        let boundary = min(count, index + (point.x > rect.midX ? 1 : 0))
        let removed = source.map { $0 < boundary } ?? false
        return .insert(min(capacity - 1, boundary - (removed ? 1 : 0)))
    }
}

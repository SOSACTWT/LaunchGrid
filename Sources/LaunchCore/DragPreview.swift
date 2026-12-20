/// Maps each original tile to its slot during a drag. The dragged tile is
/// drawn separately, and a tile pushed onto the next page is hidden here.
public struct DragPreview {
    public static func slots(count: Int, source: Int?, insertion: Int, capacity: Int) -> [Int?] {
        guard count > 0 else { return [] }
        guard capacity > 0 else { return Array(repeating: nil, count: count) }
        let indices = 0..<count
        let removed = source.flatMap { indices.contains($0) ? $0 : nil } ?? count
        let gap = min(max(0, insertion), capacity - 1)
        return indices.map { index in
            guard index != removed else { return nil }
            // Grid.drop supplies a slot after removal, just like Layout.move.
            let packed = index > removed ? index - 1 : index
            let slot = packed >= gap ? packed + 1 : packed
            return slot < capacity ? slot : nil
        }
    }
}

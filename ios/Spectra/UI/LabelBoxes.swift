import CoreGraphics

/// Which labels of a chart have room.
nonisolated enum LabelBoxes {
    /// The places of the labels that stay, going from the first: one that would touch a label already kept is left out.
    /// `gap` is the least distance between two of them, sideways and up.
    static func kept(_ boxes: [CGRect], limit: Int, gap: CGFloat) -> [Int] {
        var kept: [Int] = []
        for (index, box) in boxes.enumerated() where kept.count < limit {
            let room = box.insetBy(dx: -gap, dy: -gap)
            if !kept.contains(where: { boxes[$0].intersects(room) }) { kept.append(index) }
        }
        return kept
    }
}

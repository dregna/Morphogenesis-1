/// What only observers need: the form of a branch as it is drawn. Nothing here changes it.
extension Branch {
    /// Arc length between neighbouring nodes.
    public var nodeSpacing: Double { spacing }

    /// Where the next node will be laid. The bend of the cell at the tip is settled when the cell
    /// begins, so the tip goes exactly there, and what it passes on the way can be drawn between
    /// two steps.
    public var nodeAhead: Node {
        let cell = line.count - 1, s = Double(line.count) * spacing
        let station = line.following(line.last, cell: cell, for: spacing)
        return Node(position: station.position, frame: station.frame, s: s, radius: surfaceRadius(at: s),
                    birth: .infinity)
    }

    /// The radius of the tissue at every node, without the cost of following the centreline.
    public var nodeRadii: [Double] {
        let surface = self.surface
        return (0..<line.count).map { surface.radius(at: Double($0) * spacing) }
    }

    /// The radius of the tissue at arc length `s`.
    public func tissueRadius(at s: Double) -> Double { surfaceRadius(at: s) }
}

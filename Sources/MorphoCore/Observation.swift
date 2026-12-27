import simd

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

    /// So far ahead of its front withering can be seen in the tissue.
    public static let witheringReach = 28.0

    /// Over this length the beginning of a body comes out of the dark, when what was before it is forgotten, see `Succession.dusk`.
    public static let duskReach = 56.0

    /// How far it has come, with all that stands on it, from giving way to being forgotten, 0 to 1. It keeps its form all the while.
    public var dusk: Double { abides ? decay : 0 }

    /// How far it has decayed as observers were last told, see `Organism.changedBranches`.
    public var reportedDecay: Double { Double(reported[4]) / 5 }

    /// Whether it has taken over the lead from the limb on which it stands, which gives way and leaves nothing beyond it.
    public var isHeirOfItsMother: Bool { succeeds }

    /// How much of its girth goes on in the limb that bears it, beyond the joint: less as the front of withering comes near, if it is the heir.
    public var shareBeyondJoint: Double { succeeds && hasSuccession ? Surface.shareBeyondFork(-rear) : 1 }

    /// The radius that the limb has at `s` where nothing withers or decays.
    public func soundRadius(at s: Double) -> Double { taper.radius(at: s) }

    /// Further ahead of the front than this, `standingRadius` is `tissueRadius`.
    public static let wallReach = Surface.wallReach

    /// The radius of its skin at `s`: that of the tissue, but at an end that withers from behind that of the hollow wall, which is as wide as ever.
    public func standingRadius(at s: Double) -> Double { hasSuccession ? surface.standingRadius(at: s) : surfaceRadius(at: s) }

    /// The radius of the tissue at arc length `s`.
    public func tissueRadius(at s: Double) -> Double { surfaceRadius(at: s) }
}

extension Organism {
    /// Where on a limb the front of withering stands, in arc length from its base, or by how much it has yet to come; never less than
    /// `-Branch.witheringReach`, and that in lives in which nothing withers. Every change is among `changedBranches`.
    public func witheringFront(on branch: Branch) -> Double {
        guard branch.hasSuccession, !branch.abides else { return -Branch.witheringReach }
        // It sets in little by little: the young founder stands on a sound horn.
        let founder = branches[0], onset = founder.forebear == nil ? min(max(founder.rear / 8, 0), 1) : 1
        return min(max(branch.rear - (1 - onset) * Branch.witheringReach, -Branch.witheringReach), branch.length)
    }

    /// Up to where on a limb it is night for whoever is not to look at where the body begins, in arc length from its base: beyond, it grows light over
    /// `Branch.duskReach`. That is where the limb begins from which all others hang, once this is not the seed's. Only in lives with a dusk.
    public func nightfall(on branch: Branch) -> Double? {
        guard branch.abides else { return nil }
        guard !branch.isOnTheWayOut else { return branch.length }
        var first = branch
        while let mother = first.mother, !mother.isOnTheWayOut { first = mother }
        return first.id == 0 ? -Branch.duskReach : max(first.pathDistanceAtBase - branch.pathDistanceAtBase, -Branch.duskReach)
    }

    /// Nodes from one point of an `outline` to the next.
    public static let outlineStride = Branch.tissueStride

    /// A coarse course of a limb: every tenth node and at last the tip, with the radius of the tissue
    /// there as the fourth number. It is what the organism itself feels its limbs by, so it is at hand
    /// and costs little; the tissue between two points strays from the straight line by less than a
    /// tenth of the limb's `scale`.
    /// The places are as seen from `origin`, and so as exact as they are near to it.
    public func outline(of branch: Branch, from origin: SIMD3<Double> = .zero) -> [SIMD4<Float>] {
        var points: [SIMD4<Float>] = []
        points.reserveCapacity(branch.tissueHandles.count + 1)
        let surface = branch.surface
        for (index, handle) in branch.tissueHandles.enumerated() {
            let radius = surface.radius(at: Double(index * Branch.tissueStride) * branch.nodeSpacing)
            points.append(SIMD4(SIMD3<Float>(tissue.position(of: handle) - origin), Float(radius)))
        }
        let tip = branch.sample(at: branch.length)
        points.append(SIMD4(SIMD3<Float>(tip.position - origin), Float(tip.radius)))
        return points
    }

    /// The middle of the block of space, 4096 units wide, in which the oldest limb begins: an origin near the body for all that is kept in single precision,
    /// which goes with it wherever it grows. For a body near the origin it is the origin.
    public var neighbourhood: SIMD3<Double> { (branches[0].line.origin.position / 4096).rounded(.toNearestOrAwayFromZero) * 4096 + 0 }
}

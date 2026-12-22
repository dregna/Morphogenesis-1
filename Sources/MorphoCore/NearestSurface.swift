import simd

extension Organism {
    /// The branch surface nearest to `point`, if any is within `limit`. The distance is
    /// negative inside the tissue. Equal distances go to the lower ID. Membranes and
    /// fans do not count.
    public func nearestSurface(to point: SIMD3<Double>, within limit: Double)
        -> (distance: Double, branch: BranchID)? {
        // Search outward, so that the cost depends on how near the surface is.
        var reach = min(limit, 0.25)
        while true {
            if let found = nearestSurface(to: point, searching: reach), found.distance <= reach { return found }
            if reach >= limit { return nil }
            reach = min(limit, reach * 2)
        }
    }

    /// Finds the nearest surface provided that it is at most `reach` away.
    private func nearestSurface(to point: SIMD3<Double>, searching reach: Double)
        -> (distance: Double, branch: BranchID)? {
        // A ball stands for the tissue up to the next one, which is no thicker. Its radius
        // may lag behind by the growth since the branch's last turn, in which tissue widens
        // by less than the length grown.
        let fastest = config.growthVelocity * Trait.growthVelocity.range.upperBound
        let lag = fastest * config.timeStep * Double(config.structureInterval)
        // The founder's horn is the exception: it widens by less than half the distance.
        let gap = config.latticeSpacing * Double(Branch.tissueStride) * 1.5
        // Decaying tissue may already be a little thinner than its balls.
        let slack = 0.05
        var near: [SpatialHash.Entry] = []
        tissue.collect(around: point, reach: reach + gap + lag, into: &near)
        // No ball is nearer than the surface, which rules out most of what was found.
        func clearance(_ entry: SpatialHash.Entry) -> Double {
            simd_distance(entry.position, point) - Double(entry.radius)
        }
        let atMost = (near.lazy.filter { $0.radius > 0 }.map(clearance).min() ?? 0) + slack
        var candidates: [(bound: Double, branch: Branch, node: Int)] = []
        for entry in near where clearance(entry) - gap - lag <= atMost && entry.radius > 0 {
            let branch = self.branch(id: entry.branch)!
            let bound = clearance(entry) - (gap + lag) * branch.scale
            if bound <= atMost { candidates.append((bound, branch, entry.node)) }
        }
        candidates.sort { ($0.bound, $0.branch.id, $0.node) < ($1.bound, $1.branch.id, $1.node) }

        var best: (distance: Double, branch: BranchID)?
        for candidate in candidates {
            if let best, candidate.bound > best.distance { break }
            guard let distance = candidate.branch.surfaceDistance(
                to: point, fromNode: candidate.node, limit: best?.distance ?? reach) else { continue }
            if best == nil || (distance, candidate.branch.id) < best! { best = (distance, candidate.branch.id) }
        }
        return best
    }
}

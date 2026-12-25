import simd

extension Branch {
    /// `tissue` holds the balls of this branch.
    func digest(into digest: inout StateDigest, tissue: SpatialHash) {
        for value in [id, parent ?? -1, childOrdinal, generation, lineage, attachNode,
                      clock.eventCount, Int(state.rawValue), children.count, mutations.count] {
            digest.add(value)
        }
        for mutation in mutations { mutation.digest(into: &digest) }
        children.forEach { digest.add($0) }
        for value in [attachS, pathDistanceAtBase, bornAt, scale, length, previousLength, velocity,
                      energy, clock.unit, clock.previousThreshold, clock.nextThreshold, anchorTime,
                      anchorLength, lengthTime, nextBirthTime, nextBirthExact, steering.x, steering.y,
                      nextAzimuth, mass, energyFlow, fullVelocity, closingLength ?? -1, vigor, outlook, glow,
                      pulsePhase, pulseVelocity, damage, porosity, decay, diedAt ?? -1,
                      membraneRestUntil, membraneAffinity] {
            digest.add(value)
        }
        digest.add(energyOpportunity)
        digest.add(identity)
        for value in [regenerationCount, membraneCount, fusedTo ?? -1, contact ?? -1, isEngulfed ? 1 : 0,
                      isCollapsing ? 1 : 0, isCrowded ? 1 : 0, isAtRest ? 1 : 0, scars.count] {
            digest.add(value)
        }
        for scar in scars {
            digest.add(scar.s)
            digest.add(scar.direction)
            digest.add(scar.radius)
            digest.add(scar.time)
        }
        // As other tips sense it, which lags behind the surface.
        for handle in tissueHandles { digest.add(tissue.radius(of: handle)) }
        ledger.digest(into: &digest)
        genome.digest(into: &digest)
        taper.digest(into: &digest)
        line.digest(into: &digest)
        trajectory.digest(into: &digest)
        random.digest(into: &digest)
        guard hasSuccession else { return }
        for value in [rear, haste, axisDistance, stump ?? -1] { digest.add(value) }
        for value in [isLeading ? 1 : 0, hasResigned ? 1 : 0, rank, forebear ?? -1, successor ?? -1] { digest.add(value) }
    }
    /// Everything that neither follows from the genome, the mother and the configuration nor
    /// belongs to someone else. The centreline goes apart, and so do the radii of its balls.
    func write(to writer: inout ByteWriter) {
        writer.put(id)
        writer.put(parent)
        if hasSuccession { SuccessionRecord(self).write(to: &writer) }
        for value in [childOrdinal, regenerationCount, lineage] { writer.put(value) }
        writer.put(attachS)
        writer.put(attachNode)
        writer.put(pathDistanceAtBase)
        writer.put(bornAt)
        genome.write(to: &writer)
        Mutation.write(mutations, to: &writer)
        writer.put(identity)

        for value in [scale, length, previousLength, velocity] { writer.put(value) }
        writer.put(state.rawValue)
        clock.write(to: &writer)
        for value in [anchorTime, anchorLength, lengthTime, nextAzimuth] { writer.put(value) }
        random.write(to: &writer)
        trajectory.write(to: &writer)

        taper.write(to: &writer)
        writer.put(mass)
        writer.put(energyFlow)
        writer.put(energyOpportunity)
        writer.put(steering)

        for value in [energy, vigor, glow, pulsePhase, pulseVelocity, damage, porosity, decay, outlook] { writer.put(value) }
        ledger.write(to: &writer)
        writer.put(diedAt)
        writer.put(fusedTo)
        writer.put(contact)
        for value in [isEngulfed, isCollapsing, isCrowded, isAtRest] { writer.put(value) }
        writer.put(scars.count)
        for scar in scars { scar.write(to: &writer) }
        writer.put(membraneCount)
        writer.put(membraneRestUntil)
        writer.put(fanCount)
        writer.put(fanRestUntil)
        writer.put(reported)
        writer.put(revision)
    }

    /// Limbs between it and the one on which all of them stand.
    private var depth: Int {
        var depth = 0, next = mother
        while let limb = next, depth <= Plausible.chain { (depth, next) = (depth + 1, limb.mother) }
        return depth
    }

    /// Refuses a branch that was put together wrongly: one that would make the next step run
    /// for ever or end the program. All of this holds by a wide margin in life.
    func check(_ reader: ByteReader, config: SimConfig, now: Double) throws {
        func require(_ holds: Bool, _ what: String) throws { try reader.require(holds, "\(what) of branch \(id)") }
        try require((mother != nil) == (parent != nil) && (forebear != nil) == (id != 0) && (parent == nil || parent == forebear),
                    "ancestry")
        try require(depth < Plausible.chain, "generation")
        if let mother {
            try require(generation == mother.generation + 1, "generation")
            try require(attachNode < mother.line.count && attachS <= mother.length + mother.spacing, "attachment")
        } else {
            // The last of an axis that has passed on the lead stands for a while by itself.
            try require(isLiving || hasSuccession, "death")
        }
        try require((successor == nil) == (stump == nil), "successor")
        try require(stump.map { (0...length).contains($0) } ?? true && successor.map { $0 > id } ?? true, "successor")
        try require(abs(spacing / (config.latticeSpacing * scale) - 1) < 1e-9, "lattice")
        // The next step grows from here to where time says the tip should be.
        let slack = 2 * spacing
        try require(abs(Double(line.count - 1) * spacing - length) <= slack, "centreline")
        if isGrowing {
            try require(abs(anchorLength + velocity * (now - anchorTime) - length) <= slack, "length")
            try require(velocity <= fullVelocity * 1.001, "velocity")
        }
        try require(previousLength <= length, "previous length")
        try require(clock.previousThreshold <= length + slack && length <= clock.nextThreshold + slack, "clock")
        try require(trajectory.scale == scale && closingLength ?? .infinity >= length, "trajectory")
        // Not true of what is not a number.
        try require(radius <= Plausible.radius, "radius")
    }
}

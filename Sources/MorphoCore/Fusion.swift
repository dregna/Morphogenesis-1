extension Organism {
    /// A tip that is losing strength may join a limb it touches; a vigorous one grows past.
    /// It then rests without a closing spiral, and the two share their energy. Returns
    /// whether it did.
    func fuse(_ branch: Branch, fused: Int, living: Int) -> Bool {
        guard let other = branch.contact, branch.closingLength == nil, branch.milestoneCount > 0,
              branch.velocity < branch.fullVelocity,
              Double(fused + 1) < config.fusionShare * Double(living),
              // A limb does not end with a child at its very tip.
              branch.length - branch.previousThreshold > 2 * branch.scale,
              self.branch(id: other)?.isLiving == true,
              // Whether these two are compatible is settled once and for all.
              RandomStream.identity(ofChild: other, of: branch.identity) % 8 == 0 else { return false }
        branch.fusedTo = other
        branch.isAtRest = true
        setVelocity(0, of: branch)
        branch.state = .mature
        events.record(.fusion, time: time, branch: branch, at: branch.sample(at: branch.length).position)
        return true
    }
}

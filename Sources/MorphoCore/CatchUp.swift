extension Organism {
    /// Lives through `ticks` steps at once, as after a pause between sessions, exactly as it
    /// would have in its own time. Before the first step, after every 16 and after the last
    /// one `progress` is told how many are done, and whether to go on is its decision: with
    /// false it ends there, and another call can take it up again. Returns how many steps were
    /// taken.
    ///
    /// More branches may retire on the way than the archive queue holds; `progress` may
    /// collect them with `drainArchive`.
    @discardableResult
    public func catchUp(ticks: Int, progress: (_ done: Int, _ total: Int) -> Bool) -> Int {
        guard ticks > 0 else { return 0 }
        var done = 0
        while progress(done, ticks), done < ticks {
            let steps = min(16, ticks - done)
            advance(ticks: steps)
            done += steps
        }
        return done
    }
}

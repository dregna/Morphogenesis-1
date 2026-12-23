/// Counts what is really drawn for a frame: every draw command in every pass, and the triangles that these ask for.
/// Only for the thread that encodes.
final class DrawTally {
    private(set) var calls = 0, triangles = 0

    func reset() { (calls, triangles) = (0, 0) }

    /// `corners` is the number of indices of a list of triangles.
    func add(corners: Int, instances: Int = 1) { add(triangles: corners / 3, instances: instances) }

    func add(triangles count: Int, instances: Int = 1) {
        calls += 1
        triangles += count * instances
    }
}

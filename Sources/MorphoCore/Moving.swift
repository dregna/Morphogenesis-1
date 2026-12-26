import simd

extension Organism {
    /// The same body elsewhere, further by `path` from the founder, and what waves there are in the water along with it. In steps of 200 units it comes to lie in the
    /// same cells of the water as before. The waves come from the seed when a life is loaded, and have to be moved again then. For tests.
    func move(by shift: SIMD3<Double>, path: Double = 0) {
        for branch in branches {
            branch.move(by: shift, path: path)
            for (index, handle) in branch.tissueHandles.enumerated() {
                let node = index * Branch.tissueStride
                Self.replace(handle, in: &tissue, at: branch.line.station(node).position, branch: branch.id, node: node)
            }
        }
        for web in membranes {
            for (index, handle) in web.handles.enumerated() {
                Self.replace(handle, in: &veil, at: veil.position(of: handle) + shift, branch: web.id, node: index)
            }
        }
        for fan in fans {
            for (index, handle) in fan.handles.enumerated() {
                Self.replace(handle, in: &veil, at: veil.position(of: handle) + shift, branch: -fan.id, node: index)
            }
        }
        economy.environment.move(by: shift)
    }

    private static func replace(_ handle: SpatialHash.Handle, in hash: inout SpatialHash, at place: SIMD3<Double>, branch: Int, node: Int) {
        let radius = hash.radius(of: handle)
        hash.remove(handle)
        let new = hash.insert(position: place, radius: radius, branch: branch, node: node)
        precondition(new == handle, "what is put in after something was taken out gets the same handle")
    }
}

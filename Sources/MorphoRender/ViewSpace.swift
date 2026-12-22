import Foundation
import Metal
import MorphoCamera
import simd

/// A view of the scene by an eye, or by the lamp: how places become pixels.
struct ViewSpace {
    let pose: CameraPose
    /// Pixels of the whole picture.
    let width: Int, height: Int
    let right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>
    /// Pixels per unit at distance 1.
    let focal: Float

    init(_ pose: CameraPose, width: Int, height: Int) {
        self.pose = pose
        self.width = width
        self.height = height
        forward = SIMD3<Float>(simd_normalize(pose.forward))
        var right = simd_cross(forward, SIMD3<Float>(pose.up))
        if simd_length(right) < 1e-6 { right = simd_cross(forward, abs(forward.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)) }
        self.right = simd_normalize(right)
        up = simd_cross(self.right, forward)
        focal = Float(height) / (2 * Float(tan(pose.fovY / 2)))
    }

    /// Tangents of the angles from the middle of the whole picture to the edges of a tile of it.
    func window(_ tile: Tile) -> (low: SIMD2<Float>, high: SIMD2<Float>) {
        let left = (Float(tile.x) - Float(width) / 2) / focal, top = (Float(height) / 2 - Float(tile.y)) / focal
        return (SIMD2(left, top - Float(tile.height) / focal), SIMD2(left + Float(tile.width) / focal, top))
    }

    func frustum(_ tile: Tile) -> Frustum {
        let (low, high) = window(tile)
        return Frustum(eye: pose.position, right: right, up: up, forward: forward, low: low, high: high)
    }

    func clipFromEye(_ tile: Tile) -> simd_float4x4 {
        let (low, high) = window(tile), size = high - low, middle = (high + low) / 2
        // No far plane: depth is the near distance over the distance.
        let clipFromView = simd_float4x4(rows: [
            SIMD4(2 / size.x, 0, -2 * middle.x / size.x, 0), SIMD4(0, 2 / size.y, -2 * middle.y / size.y, 0),
            SIMD4(0, 0, 0, Frustum.near), SIMD4(0, 0, 1, 0),
        ])
        return clipFromView * simd_float4x4(rows: [SIMD4(right, 0), SIMD4(up, 0), SIMD4(forward, 0), SIMD4(0, 0, 0, 1)])
    }

    var whole: Tile { Tile(x: 0, y: 0, width: width, height: height) }

    /// From components to the right, up, and back.
    func direction(_ v: SIMD3<Float>) -> SIMD3<Float> { simd_normalize(v.x * right + v.y * up - v.z * forward) }
}

/// A part of a picture, from its upper left corner.
struct Tile: Equatable {
    var x: Int, y: Int, width: Int, height: Int

    /// Tiles at the edges may be smaller than what they are drawn into.
    var viewport: MTLViewport { MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height), znear: 0, zfar: 1) }

    static func covering(width: Int, height: Int, largest: Int) -> [Tile] {
        stride(from: 0, to: height, by: largest).flatMap { y in
            stride(from: 0, to: width, by: largest).map { x in
                Tile(x: x, y: y, width: min(largest, width - x), height: min(largest, height - y))
            }
        }
    }
}

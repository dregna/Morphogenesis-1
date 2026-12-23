import MorphoRender

/// What a film that is made frame by frame is to be like.
public struct FilmPlan: Codable, Equatable, Sendable {
    public var seconds = 30, framesPerSecond = 30
    /// Lines of the picture. Its width follows from the window.
    public var height = 1080

    public static let lengths = [10, 30, 60, 180, 600], rates = [30, 60], heights = [1080, 1440, 2160]

    public init() {}

    var sound: FilmPlan {
        let usual = FilmPlan()
        var plan = self
        if !Self.lengths.contains(seconds) { plan.seconds = usual.seconds }
        if !Self.rates.contains(framesPerSecond) { plan.framesPerSecond = usual.framesPerSecond }
        if !Self.heights.contains(height) { plan.height = usual.height }
        return plan
    }

    public var frames: Int { seconds * framesPerSecond }

    func bytes(aspect: Double, codec: FilmFile.Codec) -> Int64 { FilmFile.bytes(codec, size(aspect: aspect), framesPerSecond: framesPerSecond, seconds: Double(seconds)) }

    /// What can be told before it is begun. How long it takes depends on what there will be to see, and is told once it is under way.
    public func promise(aspect: Double, codec: FilmFile.Codec) -> String {
        let size = size(aspect: aspect), megabytes = Double(bytes(aspect: aspect, codec: codec)) / 1e6
        let weight = megabytes >= 9950 ? String(format: "%.0f GB", megabytes / 1000) : megabytes >= 995 ? String(format: "%.1f GB", megabytes / 1000) : String(format: "%.0f MB", megabytes)
        return "\(seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min") of \(size.x) × \(size.y): about \(weight). How long it takes is told once it has begun."
    }

    /// For a window of these proportions. Films need even numbers, and no codec takes more than `longest` in a row.
    public func size(aspect: Double, longest: Int = 3840) -> SIMD2<Int> { Self.size(height: height, aspect: aspect, longest: longest) }

    public static func size(height: Int, aspect: Double, longest: Int = 3840) -> SIMD2<Int> {
        let aspect = aspect.isFinite && aspect > 0 ? min(max(aspect, 0.2), 5) : 16.0 / 9
        let wide = Double(height) * aspect, share = min(1, Double(longest) / max(wide, Double(height)))
        func even(_ value: Double) -> Int { max(Int((value * share / 2).rounded()) * 2, 2) }
        return SIMD2(even(wide), even(Double(height)))
    }
}

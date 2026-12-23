import Foundation
import MorphoCore
import MorphoRender

/// One value that the user can set, within bounds in which it does no harm, and its way back to what it usually is.
public protocol Dial {
    /// Under which it is remembered: never change one.
    var id: String { get }
    var title: String { get }
    /// What it does, in a few words.
    var help: String { get }
    var range: ClosedRange<Double> { get }
    var usual: Double { get }
    /// Whether it only takes whole numbers.
    var isWhole: Bool { get }
    /// Whether equal ways on it are equal factors.
    var isByFactors: Bool { get }
    func text(_ value: Double) -> String
}

extension Dial {
    public var isWhole: Bool { false }
    public var isByFactors: Bool { false }
    public func text(_ value: Double) -> String { String(format: "%.0f%%", 100 * value / usual) }

    public func sound(_ value: Double) -> Double {
        guard value.isFinite else { return usual }
        let value = min(max(value, range.lowerBound), range.upperBound)
        return isWhole ? value.rounded() : value
    }

    /// The place of a value on the dial, from 0 to 1, and the value at a place.
    public func place(of value: Double) -> Double {
        let value = sound(value), (low, high) = (range.lowerBound, range.upperBound)
        return isByFactors ? log(value / low) / log(high / low) : (value - low) / (high - low)
    }

    public func value(at place: Double) -> Double {
        let place = min(max(place, 0), 1), (low, high) = (range.lowerBound, range.upperBound)
        let value = sound(isByFactors ? low * pow(high / low, place) : low + place * (high - low))
        // What is usual can be found again by hand.
        return abs(self.place(of: value) - self.place(of: usual)) < 0.012 ? usual : value
    }
}

/// How the organism is presented. Acts at once, and never on the organism.
public struct LookDial: Dial {
    public enum Part: String, CaseIterable, Sendable {
        case surface = "Surface", material = "Material", light = "Inner Light", air = "Air", webs = "Webs and Fans", picture = "Picture"
    }

    public let id: String, part: Part, title: String, help: String
    public let range: ClosedRange<Double>
    let path: WritableKeyPath<LookConfig, Float>
    public var usual: Double { Double(LookConfig()[keyPath: path]) }

    private init(_ id: String, _ part: Part, _ title: String, _ range: ClosedRange<Double>, _ path: WritableKeyPath<LookConfig, Float>, _ help: String) {
        (self.id, self.part, self.title, self.range, self.path, self.help) = (id, part, title, range, path, help)
    }

    public static let all: [LookDial] = [
        LookDial("relief", .surface, "Relief of Strands", 0...1.5, \.skin.relief, "How strongly the strands stand out in the light"),
        LookDial("contrast", .surface, "Difference of Strands", 0...0.42, \.tissue.strandContrast, "How much one strand differs in shade from the next"),
        LookDial("hairs", .surface, "Loose Hairs", 0...1, \.hairs.density, "How many fine hairs stand off along outlines"),
        LookDial("sheen", .material, "Sheen", 0...0.2, \.tissue.sheen, "Strength of the soft highlight"),
        LookDial("velvet", .material, "Velvet", 0...3, \.tissue.velvet, "How strongly the finest fibres shine toward the outline"),
        LookDial("aging", .material, "Color of Age", 0...1, \.tissue.aging, "How far old tissue goes from ivory to champagne"),
        LookDial("glow", .light, "Inner Light", 0...2.5, \.glow.strength, "All the light that the organism makes itself"),
        LookDial("pulse", .light, "Crests of Energy", 0...7, \.glow.pulse, "The light that travels out from the root"),
        LookDial("embers", .light, "Embers", 0...22, \.glow.embers, "The light deep in old tissue"),
        LookDial("haze", .air, "Density of the Air", 0...2.75, \.atmosphere.hazeDensity, "How soon the haze veils what is far away"),
        LookDial("shafts", .air, "Light from Above", 0...4, \.atmosphere.shafts, "Faint light that falls in from above"),
        LookDial("webDensity", .webs, "Density of Film", 0.05...0.7, \.sheets.density, "How much of the light behind it the film keeps back"),
        LookDial("iridescence", .webs, "Iridescence", 0...1, \.sheets.iridescence, "How much color the pearly shimmer of the film has"),
        LookDial("lace", .webs, "Width of Lace", 0...0.75, \.sheets.laceWidth, "How far lace reaches in from the margin"),
        LookDial("rim", .webs, "Light in the Margin", 0...11, \.sheets.rimGlow, "How brightly the margins of webs and fans glow"),
        LookDial("breath", .webs, "Breath", 0...2.5, \.sheets.breath, "How far a sheet fills as a crest of energy passes"),
        LookDial("exposure", .picture, "Exposure", 0.4...2.5, \.film.exposure, "Brightness of the whole picture"),
        LookDial("bloom", .picture, "Bloom", 0...1.8, \.film.bloom, "The glow around bright light"),
    ]
}

/// What a life is born with. It stays so for as long as it lives, so a change is for the next one.
public struct LifeDial: Dial {
    public let id: String, title: String, help: String
    public let range: ClosedRange<Double>
    public let isWhole: Bool
    private let reading: @Sendable (SimConfig) -> Double
    private let writing: @Sendable (inout SimConfig, Double) -> Void
    private let words: (@Sendable (Double) -> String)?
    public var usual: Double { reading(.standard) }
    public func text(_ value: Double) -> String { words?(value) ?? String(format: "%.0f%%", 100 * value / usual) }
    public func value(in config: SimConfig) -> Double { reading(config) }
    public func apply(_ value: Double, to config: inout SimConfig) { writing(&config, sound(value)) }

    private init(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ path: WritableKeyPath<SimConfig, Double> & Sendable, _ help: String, _ words: (@Sendable (Double) -> String)? = nil) {
        (self.id, self.title, self.range, self.help, self.words, isWhole) = (id, title, range, help, words, false)
        (reading, writing) = ({ $0[keyPath: path] }, { $0[keyPath: path] = $1 })
    }

    private init(thresholds range: ClosedRange<Double>) {
        (id, title, self.range, isWhole) = ("thresholds", "Branching Thresholds", range, true)
        help = "The Fibonacci lengths at which a limb bears its children"
        (reading, writing) = ({ Double($0.firstThresholdIndex) }, { $0.firstThresholdIndex = Int($1) })
        words = { index in
            var (first, second) = (1, 1)
            for _ in 1..<max(Int(index), 1) { (first, second) = (second, first + second) }
            return "\(first), \(second), \(first + second), …"
        }
    }

    /// The bounds are where a life still keeps within its budgets for hours. Below the usual thresholds, or with a smaller scale, limbs bear children
    /// before want can stop them, and there is no end to it: 250 000 of them by an age of 400 s. With twice the mutation some lineages get there by themselves within hours.
    public static let all: [LifeDial] = [
        LifeDial(thresholds: 5...7),
        LifeDial("unit", "Fibonacci Scale", 1...1.6, \.fibonacciUnit, "The length that a Fibonacci number stands for"),
        LifeDial("angle", "Golden Angle Variation", 0...0.35, \.goldenAngleVariation, "How far children stray from 137.5°") { String(format: "± %.1f°", $0 * 180 / .pi) },
        LifeDial("curvature", "Spiral Curvature", 0.6...1.5, \.spiralCurvature, "How tightly limbs wind"),
        LifeDial("torsion", "Torsion", 0...0.36, \.torsion, "How far spirals leave their plane"),
        LifeDial("thickness", "Thickness", 0.6...1.6, \.structuralThickness, "How stout limbs are"),
        LifeDial("mutation", "Mutation", 0...1.5, \.mutationIntensity, "How much children differ from their parents"),
        LifeDial("growth", "Growth Velocity", 0.1...0.24, \.growthVelocity, "How fast tips grow"),
        LifeDial("membranes", "Density of Webs", 0...2, \.membraneDensity, "How readily webs form between limbs"),
    ]
}

/// How fast something goes. 1 is its natural pace.
public struct SpeedDial: Dial {
    public let id: String, title: String, help: String, range: ClosedRange<Double>
    public let usual = 1.0
    public let isByFactors = true
    public func text(_ value: Double) -> String { String(format: value < 0.995 ? "× %.2f" : "× %.1f", value) }

    public static let life = SpeedDial(id: "lifeSpeed", title: "Speed of Life", help: "How fast the organism lives. It grows into the same form at any speed", range: 0.25...8)
    public static let camera = SpeedDial(id: "cameraSpeed", title: "Speed of the Camera", help: "How fast the camera moves, by itself and in your hand", range: 0.25...3)
}

/// Dials that stand elsewhere than usual, by their names. Empty is exactly what it is without any of this.
public typealias DialPositions = [String: Double]

extension Dictionary where Key == String, Value == Double {
    public func value(of dial: some Dial) -> Double { self[dial.id].map(dial.sound) ?? dial.usual }

    public mutating func set(_ value: Double, for dial: some Dial) {
        let value = dial.sound(value)
        self[dial.id] = value == dial.usual ? nil : value
    }

    /// The presentation that these make.
    public var look: LookConfig {
        var look = LookConfig()
        for dial in LookDial.all where self[dial.id] != nil { look[keyPath: dial.path] = Float(value(of: dial)) }
        return look
    }

    /// What a life is born with by these, without its seed.
    public var config: SimConfig {
        var config = SimConfig.standard
        for dial in LifeDial.all where self[dial.id] != nil { dial.apply(value(of: dial), to: &config) }
        return config
    }
}

/// Goes from one presentation to another without a jump.
public struct LookFader: Equatable {
    public private(set) var look: LookConfig
    public var goal: LookConfig
    private static let ease = 0.15

    public init(_ look: LookConfig = LookConfig()) { (self.look, goal) = (look, look) }

    public mutating func advance(by dt: Double) {
        guard look != goal, dt > 0 else { return }
        let share = Float(1 - exp(-min(dt, 1) / Self.ease))
        for dial in LookDial.all {
            let from = look[keyPath: dial.path], to = goal[keyPath: dial.path], near = Float(dial.range.upperBound - dial.range.lowerBound) * 0.002
            look[keyPath: dial.path] = abs(to - from) <= near ? to : from + share * (to - from)
        }
    }
}

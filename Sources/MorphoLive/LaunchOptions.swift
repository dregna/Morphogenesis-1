import Foundation
import MorphoCamera
import MorphoRender

/// What the application was told when it was started.
public struct LaunchOptions: Equatable {
    /// Who leads the camera, or that the numbers are to be seen from the start.
    public enum Mode: String, CaseIterable, Codable, Sendable { case observer, manual, research }

    /// How a new life is first shown (SPEC §04).
    public enum Beginning: String, CaseIterable, Codable, Sendable {
        /// From the seed on.
        case genesis
        /// Already grown.
        case continuum
    }

    /// Faults that `--autotest` can be given to find, so that it can be seen to fail.
    public enum Fault: String, CaseIterable, Sendable {
        /// Nothing but darkness is drawn.
        case darkness
        /// The organism does not go on.
        case standstill
        /// A byte of what was saved changes on the disk.
        case damage
        /// Research tells of another moment than the present.
        case numbers
        /// Words in the panel have less room than they need.
        case clipped
        /// A tile of the captured picture is drawn a little brighter.
        case seam
        /// Films lose every second frame.
        case film
        /// The next life is not given what was set for it.
        case bequest
        /// Dials turn, and nothing follows.
        case stuck
    }

    public struct InvalidArgument: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    public var mode: Mode?
    /// Of a new life. One that is there goes on, whatever its seed.
    public var seed: UInt64?
    public var beginning: Beginning?
    public var profile: RenderProfile.Kind?
    public var time: TemporalDirector.Mode?
    /// If none is asked for, that of the life, and for a new one the one that was in use last.
    public var palette: Palette?
    public var isWindowed = false
    /// Of the window, in points.
    public var size: SIMD2<Int>?
    /// Where lives are kept, if not in the usual place.
    public var folder: URL?
    /// A life from elsewhere to go to. It is copied in.
    public var load: URL?
    /// Seconds for which the application tries itself.
    public var autotest: Double?
    /// Seconds for which it measures its frames, and then ends.
    public var measure: Double?
    /// Where a trial puts what it has written and drawn.
    public var output: URL?
    /// Seconds from one captured picture to the next while it measures.
    public var every: Double?
    public var fault: Fault?

    public init() {}

    /// Whether it is a trial, which keeps away from the user's own lives and settings and shows no dialogues.
    public var isTrial: Bool { autotest != nil || measure != nil }

    public static let usage = """
        Morphogenesis [--mode observer|manual|research] [--seed N] [--begin genesis|continuum] [--windowed] [--size WxH]
                      [--profile development|interactive|exhibition] [--time cinematic|realTime]
                      [--palette \(Palette.names)] [--folder FOLDER] [--load FILE]
                      [--autotest SECONDS [--fault \(Fault.allCases.map(\.rawValue).joined(separator: "|"))]]
                      [--measure SECONDS [--every SECONDS]] [--output FOLDER]
        --seed and --begin are for a new life; one that is there goes on. --load copies a life in and goes to it.
        --palette is how it is presented, and never bears on the organism:
        \(Palette.allCases.map { "  \($0.rawValue): \($0.title). \($0.help)." }.joined(separator: "\n        "))
        --autotest and --measure use a folder of their own if they are given none.
        """

    /// `arguments` without the name of the program.
    public init(arguments: [String]) throws {
        var rest = arguments[...]
        while let option = rest.popFirst() {
            // The Finder and the system add some of their own.
            if option.hasPrefix("-psn") { continue }
            if option.hasPrefix("-NS") || option.hasPrefix("-Apple") {
                _ = rest.popFirst()
                continue
            }
            if option == "--windowed" {
                isWindowed = true
                continue
            }
            guard option.hasPrefix("--") else { throw InvalidArgument(description: "unknown argument \(option)") }
            guard let value = rest.popFirst() else { throw InvalidArgument(description: "\(option) needs a value") }
            func choice<T: RawRepresentable>(_ type: T.Type) throws -> T where T.RawValue == String {
                guard let found = T(rawValue: value) else { throw InvalidArgument(description: "invalid value \(value) for \(option)") }
                return found
            }
            func seconds() throws -> Double {
                guard let number = Double(value), number > 0, number <= 1e6 else { throw InvalidArgument(description: "invalid value \(value) for \(option)") }
                return number
            }
            switch option {
            case "--mode": mode = try choice(Mode.self)
            case "--begin": beginning = try choice(Beginning.self)
            case "--profile": profile = try choice(RenderProfile.Kind.self)
            case "--time": time = try choice(TemporalDirector.Mode.self)
            case "--palette":
                guard let found = Palette(named: value) else { throw InvalidArgument(description: "there is no palette \(value), only \(Palette.names)") }
                palette = found
            case "--fault": fault = try choice(Fault.self)
            case "--seed":
                guard let number = UInt64(value) else { throw InvalidArgument(description: "invalid value \(value) for \(option)") }
                seed = number
            case "--size":
                let numbers = value.split(separator: "x").compactMap { Int($0) }
                guard numbers.count == 2, numbers.allSatisfy({ 100...10_000 ~= $0 }) else { throw InvalidArgument(description: "invalid value \(value) for \(option)") }
                size = SIMD2(numbers[0], numbers[1])
            case "--folder": folder = URL(fileURLWithPath: value, isDirectory: true)
            case "--load": load = URL(fileURLWithPath: value)
            case "--output": output = URL(fileURLWithPath: value, isDirectory: true)
            case "--autotest": autotest = try seconds()
            case "--measure": measure = try seconds()
            case "--every": every = try seconds()
            default: throw InvalidArgument(description: "unknown option \(option)")
            }
        }
        if fault != nil, autotest == nil { throw InvalidArgument(description: "--fault is for --autotest only") }
        if autotest != nil, measure != nil { throw InvalidArgument(description: "--autotest and --measure exclude each other") }
    }
}

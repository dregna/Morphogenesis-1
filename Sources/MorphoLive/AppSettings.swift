import Foundation
import MorphoCamera
import MorphoRender

/// What the application remembers from one start to the next, apart from the lives themselves.
public struct AppSettings: Codable, Equatable {
    /// The life that was saved last. If there is one here and it cannot be found any more, something is wrong.
    public struct KnownLife: Codable, Equatable, Sendable {
        public var life: UUID
        public var seed: UInt64
        public var tick: Int

        public init(life: UUID, seed: UInt64, tick: Int) { (self.life, self.seed, self.tick) = (life, seed, tick) }
    }

    public var knownLife: KnownLife?
    public var beginning = LaunchOptions.Beginning.continuum
    public var time = TemporalDirector.Mode.cinematic
    public var profile = RenderProfile.Kind.interactive
    /// Seconds from one autosave to the next.
    public var autosaveInterval = 180.0
    /// Whether a life is brought forward at the start by the time that nobody was there.
    public var catchesUp = false
    /// Saves that could not be loaded and of which the user has been told.
    public var toldOf: [String] = []

    /// The palette in use, whoever chose it: the user, or the life that was loaded.
    public var palette = Palette.usual
    /// Only what stands elsewhere than usual. That of a life is for the next one.
    public var look: DialPositions = [:], nextLife: DialPositions = [:], speeds: DialPositions = [:]
    /// Of captured pictures, along the longer side.
    public var pictureLength = 5120
    public var film = FilmPlan()

    /// All in all, how lives are to be presented.
    public var presentation: LookConfig { look.look(on: palette) }

    public static let autosaveIntervals = [60.0, 180, 600, 1800]

    public static let pictureLengths = [3840, 5120, 7680]

    public init() {}

    /// Anything that is missing or unknown has its usual value, and none is a reason to lose the others.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { (try? values.decodeIfPresent(T.self, forKey: key)) ?? usual }
        knownLife = read(.knownLife, nil as KnownLife?)
        beginning = read(.beginning, beginning)
        time = read(.time, time)
        profile = read(.profile, profile)
        let interval = read(.autosaveInterval, autosaveInterval)
        autosaveInterval = interval.isFinite ? min(max(interval, 10), 86_400) : 180
        catchesUp = read(.catchesUp, catchesUp)
        toldOf = read(.toldOf, toldOf)
        palette = read(.palette, palette)
        // One by one: what is not known, or is no number, is left out.
        func positions(_ key: CodingKeys, _ dials: [any Dial]) -> DialPositions {
            let given = read(key, [:] as [String: Double])
            var found: DialPositions = [:]
            for dial in dials { if let value = given[dial.id] { found.set(value, for: dial) } }
            return found
        }
        look = positions(.look, LookDial.all)
        nextLife = positions(.nextLife, LifeDial.all)
        speeds = positions(.speeds, [SpeedDial.life, SpeedDial.camera])
        pictureLength = Self.pictureLengths.contains(read(.pictureLength, 0)) ? read(.pictureLength, pictureLength) : pictureLength
        film = read(.film, film).sound
    }
}

/// Keeps the settings outside the store, so that they still know of a life whose saves are gone. May be used from any thread.
public final class SettingsKeeper: @unchecked Sendable {
    private let lock = NSLock()
    private var settings: AppSettings
    private let write: (Data) -> Void

    init(read: () -> Data?, write: @escaping (Data) -> Void) {
        settings = read().flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
        self.write = write
    }

    /// The user's own, among the preferences of the application.
    public static func ofUser() -> SettingsKeeper {
        let defaults = UserDefaults.standard, key = "settings"
        return SettingsKeeper(read: { defaults.data(forKey: key) }, write: { defaults.set($0, forKey: key) })
    }

    /// For lives that are kept elsewhere: in a file beside their folder.
    public static func beside(_ folder: URL) -> SettingsKeeper {
        let folder = folder.standardizedFileURL, url = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".settings.json")
        return SettingsKeeper(read: { try? Data(contentsOf: url) }, write: {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? $0.write(to: url, options: .atomic)
        })
    }

    public var value: AppSettings { lock.withLock { settings } }

    public func change(_ body: (inout AppSettings) -> Void) {
        lock.withLock {
            let before = settings
            body(&settings)
            if settings != before, let data = try? JSONEncoder().encode(settings) { write(data) }
        }
    }
}

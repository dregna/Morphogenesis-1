import Foundation

/// A life as it is saved: the organism with all that bears on its future, and what others
/// want to find again beside it.
///
/// To save during a performance, freeze it on the thread that owns the organism, which takes
/// a few milliseconds, and encode or store the result on any other:
///
///     let frozen = SaveFile(organism: organism, life: life, camera: camera).frozen()
///     background.async { try store.autosave(frozen) }
///
/// To change the format, raise `formatVersion` and let the types that changed read by
/// `ByteReader.version`. Files of every earlier version must go on loading.
public struct SaveFile {
    /// 2: lives without a centre, see `SuccessionRecord`, and events of kind `passing`.
    /// 3: lives in which what has grown stays, see `Succession.dusk`. Nothing is written otherwise, but an earlier app would go on with them by its own rules.
    public static let formatVersion = 3

    /// About a save, without having to load it. No part of the organism.
    public struct Meta: Codable, Equatable, Sendable {
        public let life: UUID
        /// Counts the saves of a `SaveStore`, of all kinds together, in the order in which they
        /// were made. The store sets it; nil for others, and for what was imported.
        public internal(set) var sequence: Int?
        /// By the clock on the wall, for a catch-up between sessions.
        public let savedAt: Date
        public let note: String
        public let seed: UInt64
        public let tick: Int
        /// In simulated seconds.
        public let age: Double
        public let living: Int
        public let retained: Int
    }

    public let organism: Organism
    /// Tells this life from every other, even one of the same seed. Whoever begins a life makes
    /// a new one, `UUID()`, and hands on the same from then on; a loaded file has that of the
    /// life that was saved. The organism knows nothing of it and does not depend on it.
    public let life: UUID
    /// The state of the camera and of the renderer, in whatever form these choose.
    public var camera: Data?
    public var render: Data?
    /// What a file that was loaded says about itself; nil for a new one.
    public let meta: Meta?

    public init(organism: Organism, life: UUID, camera: Data? = nil, render: Data? = nil) {
        self.init(organism: organism, life: life, camera: camera, render: render, meta: nil)
    }

    private init(organism: Organism, life: UUID, camera: Data?, render: Data?, meta: Meta?) {
        (self.organism, self.life, self.camera, self.render, self.meta) = (organism, life, camera, render, meta)
    }

    /// Everything as it is now, whatever becomes of the organism.
    public func frozen(savedAt: Date = Date(), note: String = "") -> FrozenSave {
        let meta = Meta(life: life, sequence: nil, savedAt: savedAt, note: note, seed: organism.config.seed, tick: organism.tick,
                        age: organism.time, living: organism.branches.reduce(0) { $0 + ($1.isLiving ? 1 : 0) },
                        retained: organism.branches.count)
        return FrozenSave(organism: organism.frozen(), camera: camera, render: render, meta: meta)
    }

    /// The same state, time and note always give the same bytes. Changes nothing in the organism.
    public func encode(savedAt: Date = Date(), note: String = "") -> Data { frozen(savedAt: savedAt, note: note).encode() }

    /// Throws a `SaveError` if there is anything wrong with the file.
    public static func decode(_ data: Data) throws -> SaveFile {
        let (version, container) = try SaveContainer.decode(data, only: FrozenSave.names)
        guard let state = container[FrozenSave.organismName] else { throw SaveError.corrupt("no organism") }
        var reader = ByteReader(state, version: version)
        let organism = try Organism(reading: &reader)
        try reader.finish()
        let meta = try meta(in: container)
        return SaveFile(organism: organism, life: meta.life, camera: container[FrozenSave.cameraName].map { Data($0) },
                        render: container[FrozenSave.renderName].map { Data($0) }, meta: meta)
    }

    /// Only what the file says about itself. The rest may still be damaged.
    public static func meta(of data: Data) throws -> Meta {
        try meta(in: SaveContainer.decode(data, only: [FrozenSave.metaName]).container)
    }

    private static func meta(in container: SaveContainer) throws -> Meta {
        guard let content = container[FrozenSave.metaName],
              let meta = try? JSONDecoder().decode(Meta.self, from: Data(content)) else {
            throw SaveError.corrupt("description")
        }
        return meta
    }
}

/// A `SaveFile` that shares nothing with the living organism, ready to be encoded on any thread.
public struct FrozenSave: @unchecked Sendable {
    let organism: FrozenOrganism
    let camera: Data?, render: Data?
    public internal(set) var meta: SaveFile.Meta

    static let metaName = SaveContainer.name("META"), organismName = SaveContainer.name("ORGN")
    static let cameraName = SaveContainer.name("CAMR"), renderName = SaveContainer.name("RNDR")
    static let names: Set = [metaName, organismName, cameraName, renderName]

    public func encode() -> Data { container().encode() }

    func container() -> SaveContainer {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // Its few numbers are finite, or the organism would long have come to grief.
        var sections = [SaveContainer.Section(name: Self.metaName, content: [UInt8](try! encoder.encode(meta))),
                        SaveContainer.Section(name: Self.organismName, content: organism.encode())]
        if let camera { sections.append(.init(name: Self.cameraName, content: [UInt8](camera))) }
        if let render { sections.append(.init(name: Self.renderName, content: [UInt8](render))) }
        return SaveContainer(sections: sections)
    }
}

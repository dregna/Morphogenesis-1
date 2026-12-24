import Foundation
import MorphoCore
import MorphoRender
import Testing
@testable import MorphoLive

@Suite struct OptionsTests {
    @Test func argumentsAreUnderstood() throws {
        let options = try LaunchOptions(arguments: ["-psn_0_1", "--mode", "manual", "--seed", "42", "--begin", "genesis", "--windowed", "--size", "1280x720", "--profile", "development",
                                                    "-NSDocumentRevisionsDebugMode", "YES", "--time", "realTime", "--folder", "/tmp/a b", "--autotest", "30", "--fault", "damage", "--palette", "deep-sea"])
        #expect(options.palette == .deepSea && LaunchOptions().palette == nil)
        #expect(options.mode == .manual && options.seed == 42 && options.beginning == .genesis && options.isWindowed && options.size == SIMD2(1280, 720))
        #expect(options.profile == .development && options.time == .realTime && options.folder?.path == "/tmp/a b" && options.autotest == 30 && options.fault == .damage)
        #expect(try LaunchOptions(arguments: ["--mode", "research"]).mode == .research)
        #expect(options.isTrial && !LaunchOptions().isTrial)
        #expect(try LaunchOptions(arguments: []) == LaunchOptions())
    }

    @Test(arguments: [["--seed"], ["--seed", "-1"], ["--seed", "x"], ["--mode", "splendid"], ["--palette", "neon"], ["--palette"], ["--size", "12"], ["--autotest", "0"], ["--autotest", "nan"], ["--measure", "inf"], ["--what", "1"],
                      ["file"], ["--fault", "damage"], ["--autotest", "3", "--measure", "3"]])
    func nonsenseIsRefused(arguments: [String]) {
        #expect(throws: LaunchOptions.InvalidArgument.self) { try LaunchOptions(arguments: arguments) }
    }

    @Test func settingsComeBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings " + UUID().uuidString)
        let file = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".settings.json")
        defer { try? FileManager.default.removeItem(at: file) }
        let keeper = SettingsKeeper.beside(folder), known = AppSettings.KnownLife(life: UUID(), seed: .max, tick: 9)
        #expect(keeper.value == AppSettings())
        keeper.change { ($0.knownLife, $0.catchesUp, $0.time) = (known, true, .realTime) }
        let again = SettingsKeeper.beside(folder).value
        keeper.change { $0.palette = .roseCopper }
        #expect(SettingsKeeper.beside(folder).value.palette == .roseCopper && SettingsKeeper.beside(folder).value.presentation == Palette.roseCopper.look)
        #expect(again.palette == .ivoryAmber && again.knownLife == known && again.catchesUp && again.time == .realTime)
        // Outside the store, so that it is not gone with that.
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    /// What one part of the settings has suffered must not make a known life unknown.
    @Test func brokenSettingsKeepWhatTheyCan() throws {
        let life = UUID(), text = #"{"palette":"neon","knownLife":{"life":"\#(life.uuidString)","seed":3,"tick":7},"profile":"splendid","autosaveInterval":-5,"later":1}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(text.utf8))
        #expect(settings.knownLife == .init(life: life, seed: 3, tick: 7) && settings.profile == .interactive && settings.autosaveInterval == 10)
        #expect(settings.palette == .ivoryAmber && settings.look.isEmpty && settings.nextLife.isEmpty && settings.speeds.isEmpty && settings.film == FilmPlan() && settings.pictureLength == 5120)
        // Of dials, what is known and is a number.
        let dials = #"{"look":{"relief":0.2,"what":3,"bloom":900},"nextLife":{"torsion":0.12,"thresholds":6.4},"speeds":{"lifeSpeed":0},"pictureLength":7,"film":{"seconds":31,"framesPerSecond":60,"height":2160}}"#
        let turned = try JSONDecoder().decode(AppSettings.self, from: Data(dials.utf8))
        #expect(turned.look == ["relief": 0.2, "bloom": 1.8] && turned.nextLife == ["thresholds": 6] && turned.speeds == ["lifeSpeed": 0.25] && turned.pictureLength == 5120)
        #expect(turned.film.seconds == 30 && turned.film.framesPerSecond == 60 && turned.film.height == 2160)
        #expect(SettingsKeeper(read: { Data([1, 2]) }, write: { _ in }).value == AppSettings())
    }
}

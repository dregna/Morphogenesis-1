import Foundation
import Testing
@testable import MorphoCore

@Suite struct SimConfigTests {
    private func object(_ config: SimConfig) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
    }

    private func decode(_ object: [String: Any]) throws -> SimConfig {
        try JSONDecoder().decode(SimConfig.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @Test func referenceLawSwitchesOffEverythingButTheLaw() {
        let law = SimConfig.referenceLaw
        #expect(law.childScaleRatio == 1)
        #expect(law.mutationIntensity == 0)
        #expect(law.goldenAngleVariation == 0)
        #expect(law.formVariation == 0)
        #expect(!law.energyLimited)
        #expect(law.steeringStrength == 0)
        #expect(law.fibonacciUnit == 1)
        #expect(law.firstThresholdIndex == 5)
        #expect(SimConfig.standard.childScaleRatio == Golden.phi)
        #expect(SimConfig.standard.energyLimited)
    }

    /// A file without a setting is from before there was one, and its life goes on by the rules of then.
    @Test func missingKeysTakeTheValuesOfTheFirstLives() throws {
        #expect(try decode([:]) == SimConfig())
        #expect(SimConfig() != SimConfig.standard)
        var expected = SimConfig()
        expected.seed = 99
        #expect(try decode(["seed": 99, "someFutureKey": true]) == expected)
    }

    // Guards the hand-written decoder: a field added without a decode line fails here.
    @Test func everyEncodedFieldIsDecoded() throws {
        let standard = try object(.standard)
        #expect(standard.count >= 15)
        for (key, value) in standard {
            var changed = standard
            let number = try #require(value as? NSNumber, "unhandled type for \(key)")
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                changed[key] = !number.boolValue
            } else {
                changed[key] = number.intValue + 3
            }
            let decoded = try object(decode(changed))
            #expect(decoded[key] as? NSNumber == changed[key] as? NSNumber, "\(key) was not decoded")
        }
    }

    @Test func wrongTypeThrows() {
        #expect(throws: DecodingError.self) { try decode(["timeStep": "fast"]) }
    }

    @Test func savesAndLoadsJSON() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("morpho config \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json")

        var config = SimConfig.referenceLaw
        config.seed = UInt64.max
        config.torsion = 0.1234567890123456
        try config.save(to: url)
        #expect(try SimConfig.load(from: url) == config)
        #expect(throws: (any Error).self) {
            try SimConfig.load(from: directory.appendingPathComponent("absent.json"))
        }
    }

    // A field without its line in `init(from:)` would silently load as the standard value.
    @Test func everyFieldSurvivesCoding() throws {
        let standard = try JSONEncoder().encode(SimConfig.standard)
        var fields = try #require(JSONSerialization.jsonObject(with: standard) as? [String: Any])
        for (key, value) in fields where key != "energyLimited" {
            fields[key] = (value as! NSNumber).intValue + 3
        }
        fields["energyLimited"] = false
        let changed = try JSONDecoder().decode(SimConfig.self, from: JSONSerialization.data(withJSONObject: fields))
        let again = try JSONSerialization.jsonObject(with: JSONEncoder().encode(changed)) as? NSDictionary
        #expect(again == fields as NSDictionary)
    }
}

import Foundation
import Testing
@testable import MorphoCamera

@Suite struct TemporalTests {
    private func rate(_ behaviour: Behaviour, _ scale: Double, rare: Bool = false, radius: Double = 55, mode: TemporalDirector.Mode = .cinematic) -> Double {
        TemporalDirector.rate(for: Observation(behaviour: behaviour, scale: scale, bodyRadius: radius, isRare: rare), mode: mode)
    }

    /// SPEC §23.
    @Test func ratesSuitWhatIsSeen() {
        for scale in [2.5, 3, 5] { #expect((5...10).contains(rate(.establish, scale))) }
        #expect((5...10).contains(rate(.establish, 3, radius: 5)))
        for scale in [0.3, 0.5, 0.9, 1.2] { #expect((2...4).contains(rate(.approach, scale))) }
        #expect(rate(.follow, 0.35) == 1)
        for scale in [0.005, 0.02, 0.05, 0.1] { #expect((0.25...1).contains(rate(.microscopic, scale))) }
        #expect(rate(.observe, 0.4, rare: true) == 0.25)
        for scale in [0.01, 0.5, 3] { #expect(rate(.reveal, scale, mode: .realTime) == 1) }
        for scale in [Double.nan, .infinity, -1, 0] { #expect(rate(.approach, scale).isFinite) }
    }

    @Test func changesAreGradual() {
        var time = TemporalDirector(), last = time.rate, most = 0.0
        for index in 0..<6000 {
            let observation = Observation(behaviour: .approach, scale: index / 900 % 2 == 0 ? 3 : 0.01, bodyRadius: 60, isRare: false)
            let dt = index % 5 == 0 ? 1.0 / 30 : 1.0 / 60, now = time.advance(for: observation, mode: .cinematic, dt: dt)
            most = max(most, abs(log(now / last)) / dt)
            #expect(now >= 0.24 && now <= 10.01)
            last = now
        }
        // At most as if it were halved or doubled in a second.
        #expect(most < log(2))
        for odd in [Double.nan, -1, 0, .infinity] { #expect(time.advance(for: Observation(behaviour: .approach, scale: 1, bodyRadius: 60, isRare: false), mode: .realTime, dt: odd) == last) }
    }
}

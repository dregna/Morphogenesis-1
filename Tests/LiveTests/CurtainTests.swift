import Testing
@testable import MorphoLive

@Suite struct CurtainTests {
    @Test func itOpensSlowlyAfterItsRehearsals() {
        var curtain = Curtain()
        #expect(curtain.isDark && curtain.light == 0)
        curtain.open(over: 1, rehearsals: 3)
        for _ in 0..<3 {
            curtain.advance(by: 0.5)
            #expect(curtain.light == 0 && !curtain.isDark, "it has to be drawn, though nobody sees it")
        }
        var last = 0.0
        for _ in 0..<31 {
            curtain.advance(by: 1.0 / 30)
            #expect(curtain.light >= last && curtain.light - last < 0.11)
            last = curtain.light
        }
        #expect(curtain.isOpen && curtain.light == 1)
    }

    @Test func aStallDoesNotSwallowIt() {
        var curtain = Curtain()
        curtain.open(over: 1)
        curtain.advance(by: 30)
        #expect(curtain.light < 0.01)
    }

    @Test func itTurnsBackWhereItIs() {
        var curtain = Curtain()
        curtain.open(over: 1)
        for _ in 0..<15 { curtain.advance(by: 1.0 / 30) }
        let half = curtain.light
        curtain.close(over: 1)
        curtain.advance(by: 1.0 / 30)
        #expect(curtain.light < half && curtain.light > 0.5 * half)
        for _ in 0..<20 { curtain.advance(by: 1.0 / 30) }
        #expect(curtain.isDark)
    }
}

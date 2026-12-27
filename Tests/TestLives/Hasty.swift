import MorphoCore

extension SimConfig {
    /// What lives without a centre were born with at first: three axes, stout as trunks, whose oldest end breaks off as a hollow wall. Saved ones go on so.
    public static let brokenEndless: SimConfig = {
        var config = SimConfig.endless
        // `Succession()` is what saves without the later settings decode.
        config.succession = Succession()
        (config.maxLiving, config.maxRetained) = (SimConfig.standard.maxLiving, SimConfig.standard.maxRetained)
        return config
    }()

    /// A life without a centre in a hurry, so that the lead passes on several times in a life that a test can wait for: within 3000 s.
    public static let hastyEndless: SimConfig = {
        var config = SimConfig.brokenEndless
        config.succession!.span = 500
        config.succession!.notice = 150
        config.succession!.foresight = 220
        config.succession!.heirIndex = 7
        config.yolk = 120
        config.environmentSupply = 6
        config.latticeSpacing = 0.2
        config.persistenceAfterDeath = 30
        config.decayTime = 200
        return config
    }()
}

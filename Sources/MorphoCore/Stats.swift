import simd

/// The biological counters of SPEC §27 and the populations of SPEC §30.
public struct OrganismStats: Codable, Equatable, Sendable {
    public var age = 0.0
    // Populations.
    /// Everything that ever grew.
    public var historical = 0
    public var living = 0
    /// Growing tips, the only branches that every step has to visit.
    public var active = 0
    /// Physically present, dead or alive: what there is to render.
    public var retained = 0
    public var archived = 0

    /// Living branches in the dormant state: at rest since their closing spiral.
    public var dormant = 0
    /// Living branches that were born and have not begun to grow, see `Branch.isBud`.
    public var buds = 0
    public var senescent = 0
    /// Dead but still present.
    public var dead = 0
    public var regenerating = 0
    /// Living branches whose tip lies inside another limb.
    public var engulfed = 0
    public var fused = 0
    /// Membranes present.
    public var membranes = 0
    /// Fans present.
    public var fans = 0
    public var deepestLivingGeneration = 0
    public var activeLineages = 0

    // Since the beginning.
    /// Each Fibonacci milestone bears one child, so this is also their number.
    public var milestones = 0
    public var regenerations = 0
    public var deaths = 0
    public var collapses = 0
    public var mutations = 0
    /// Including centres of regeneration.
    public var births: Int { milestones + regenerations }

    // Energy.
    public var totalEnergy = 0.0
    public var meanVigor = 0.0
    /// Energy collected per second.
    public var income = 0.0
    /// Left of the seed's reserve.
    public var yolk = 0.0

    public init() {}
}

extension Organism {
    public var stats: OrganismStats {
        var stats = OrganismStats()
        stats.age = time
        stats.historical = nextID
        stats.retained = branches.count
        stats.archived = archive.total
        stats.milestones = events.count(of: .branch)
        stats.regenerations = events.count(of: .regeneration)
        stats.collapses = events.count(of: .collapse)
        stats.deaths = economy.deaths
        stats.mutations = economy.mutations
        stats.membranes = membranes.count
        stats.fans = fans.count
        stats.income = economy.income
        stats.yolk = economy.yolk
        var lineages: Set<BranchID> = []
        for branch in branches where branch.isLiving {
            stats.living += 1
            if branch.isGrowing { stats.active += 1 }
            if branch.isBud { stats.buds += 1 }
            switch branch.state {
            case .dormant: stats.dormant += 1
            case .senescent: stats.senescent += 1
            case .regenerating: stats.regenerating += 1
            default: break
            }
            if branch.isEngulfed { stats.engulfed += 1 }
            if branch.fusedTo != nil { stats.fused += 1 }
            stats.deepestLivingGeneration = max(stats.deepestLivingGeneration, branch.generation)
            stats.totalEnergy += branch.energy
            stats.meanVigor += branch.vigor
            lineages.insert(branch.lineage)
        }
        stats.dead = stats.retained - stats.living
        stats.meanVigor /= Double(max(stats.living, 1))
        stats.activeLineages = lineages.count
        return stats
    }
}

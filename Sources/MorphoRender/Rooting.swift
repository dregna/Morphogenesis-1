import MorphoCore
import simd

/// Where and how a limb rises from its host.
///
/// A limb begins on the axis of its mother, so its first stretch is hidden in her. Where its axis
/// comes out of the older tissue its collar rests: a surface that leaves the skin of the host
/// smoothly, all around and at some distance, and bends up into the limb's own skin. The host is
/// the last of the limb's ancestors that its axis leaves, most often the mother, and is itself drawn
/// as if there were no collar. The shaders work out the collar's shape from what is settled here.
struct Rooting: Equatable {
    /// Nil if the limb has no collar: it is the first of all, or does not come out.
    var host: BranchID?
    var shape = LimbRoot()
    var collar = Collar()
    /// Nothing further than this from the limb's base has a bearing on any of it.
    var region: Double = 0

    /// A collar is about as wide as the host's radius, but no wider than about this many radii of the limb.
    static let spread = 2.2
    /// Up to this part of the width it reaches up the limb.
    private static let rise = 0.85
    /// It ends before the limb has turned by more than the angle with this cosine.
    private static let straightness = 0.6

    init() {}

    init(of limb: LimbForm, on ancestors: [LimbForm]) {
        let spacing = limb.spacing, base = limb.positions[1], girth = limb.roundedGirth(at: 0)
        guard let mother = ancestors.first, girth > 1e-5 else { return }
        region = 2 * (girth + mother.roundedGirth(at: limb.attachNode))
        // A quarter of its radius at a time.
        let stride = max(1, Int(girth / (4 * spacing)))

        // Its way out, and which limb it leaves last.
        var within: (host: LimbForm, depth: Double, node: Int)?
        var node = 0, exit: Int?
        // Up to this node it is known to be inside.
        var inside = -1
        while node <= limb.count {
            let place = limb.positions[node + 1]
            region = max(region, simd_distance(place, base) + 2 * girth)
            if node <= inside {
                node += stride
                continue
            }
            var deepest: (host: LimbForm, depth: Double)?
            for ancestor in ancestors {
                // Only what is deeper than the last has a bearing.
                if let near = ancestor.nearest(to: place, within: -(deepest?.depth ?? 0)), -near.distance > deepest?.depth ?? -1 {
                    deepest = (ancestor, -near.distance)
                }
            }
            guard let found = deepest else {
                exit = node
                break
            }
            within = (found.host, found.depth, node)
            // Nothing gets out of a limb by less than the depth at which it is. The last place that is surely inside is looked at,
            // as what is known of the last one before the exit counts.
            let sure = Int(0.999 * found.depth / (Double(stride) * spacing))
            inside = min(node + (sure - 1) * stride, limb.count - stride)
            node += stride
        }
        // Without a way out there is no collar, nor for the last thread of a limb that has decayed.
        guard let exit, let (host, depth, before) = within, limb.roundedGirth(at: exit) > 0.2 * spacing,
              let near = host.nearest(to: limb.positions[exit + 1], within: .infinity) else { return }
        // The end from which a host itself grows is hidden in another limb.
        guard near.u > 0 || host.mother == nil else { return }
        // In a bend sharper than its own girth the skin of a host folds into itself, and offers no rest.
        guard host.openness(at: near.u, toward: limb.positions[exit + 1]) > 0.3 else { return }
        let hold = host.roundedGirth(at: near.u), own = Self.spread * limb.roundedGirth(at: exit)
        var width = hold * own / (hold * hold + own * own).squareRoot()
        let start = Double(before) + Double(exit - before) * depth / (depth + max(near.distance, 0) + 1e-12)

        // How far up it is clear of the host. If the limb stays close to it the collar makes do
        // with less, so as not to follow it for long.
        let size = width + girth, usual = 1.3 * size, longest = 3 * size
        let furthest = exit + Int(longest / spacing)
        var end: Int?, best = (node: exit, clearance: -Double.infinity), isStraight = true
        let direction = limb.direction(at: exit, over: stride)
        node = exit
        while node <= min(furthest, limb.count) {
            let place = limb.positions[node + 1], girth = limb.roundedGirth(at: node)
            let late = min(max((Double(node - exit) * spacing - usual) / (longest - usual), 0), 1)
            let modest = width * (1 - 0.8 * late), wanted = girth + Self.rise * modest
            region = max(region, simd_distance(place, base) + 2 * (girth + width))
            // The curves of a collar cannot follow a limb that turns back, nor one that ends in a shoulder.
            guard simd_dot(limb.direction(at: node, over: stride), direction) > Self.straightness,
                  girth > 0.6 * limb.roundedGirth(at: exit) else {
                isStraight = false
                break
            }
            guard let near = host.nearest(to: place, within: wanted) else {
                end = node
                width = modest
                break
            }
            if near.distance - girth > best.clearance { best = (node, near.distance - girth) }
            node += stride
        }
        if end == nil {
            if isStraight, limb.count <= furthest {
                // Not yet long enough to tell.
                end = max(limb.count, exit + Int((usual / spacing).rounded(.up)))
            } else {
                // The collar ends where the limb is most nearly free.
                guard best.clearance > -0.5 * girth else { return }
                end = best.node
                width = min(width, max(best.clearance, 0.3 * girth))
            }
        }
        guard let end, Double(end) - start > 0.3 * girth / spacing else { return }

        self.host = host.id
        shape = LimbRoot(exit: Float(start), end: Float(end), seat: Float(near.u), width: Float(width))
        let center = limb.positions[exit + 1]
        let upper = simd_distance(limb.positions[min(end, limb.count) + 1], center) + 1.1 * girth
        let lower = Double(Self.longestFoot + 1) * 1.1 * girth + 1.1 * width
        collar = Collar(center: SIMD3<Float>(center - limb.origin.place), reach: Float(1.3 * max(upper, lower) + Double(stride) * spacing + 0.2 * hold),
                        girth: Float(girth + width))
    }

    /// Where a limb leaves its host at a small angle, its foot is drawn out to no more than this many of its radii.
    static let longestFoot: Float = 3.5
}

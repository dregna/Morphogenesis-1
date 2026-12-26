import Foundation
import MorphoCore
import simd

/// How far ahead of the front of withering an end may be broken off, in eight directions about the limb, from its normal on. Up to there nothing of it is
/// drawn but what is left standing at the rim. A limb that stands there keeps the skin under its joint, and so a splinter with it on it, while the rest
/// is gone.
struct EndRoom: Equatable {
    static let directions = 8
    private(set) var values = SIMD8<Float>.zero
    /// Up to here on the limb nothing is left of it whatever the room: of what stands on a hollow wall, the part that would lie within the hollow.
    private(set) var foot: Float = 0
    /// Where its heir stands. There the wall goes on in the heir, and so does the break when it comes there.
    private(set) var fork = LimbLife.noFork

    var mostRoom: Float { values.max() }
    var first: SIMD4<Float> { values.lowHalf }
    var second: SIMD4<Float> { values.highHalf }

    init() {}

    struct Joint {
        /// Where it is on the limb, and in which direction.
        var at: Double, angle: Double
        /// How far what stands there has decayed.
        var decay: Double

        /// So far the end may be broken off right under it: half way to it; and once the front has gone over it, nothing is left there to keep. Nor is
        /// there where all but nothing stands on it any more.
        func room(front: Double, most: Double) -> Double {
            let ahead = at - front, near = min(ahead > 0 ? 0.5 * ahead : -ahead, most), gone = min(max((decay - 0.85) / 0.15, 0), 1)
            return near + gone * gone * gone * (most - near)
        }

        /// The skin that it needs reaches so far about the limb, and is broken off as elsewhere further on by 0.7. As it decays its base becomes thin.
        var width: Double {
            let x = min(max(4 * decay - 3, 0), 1)
            return 0.15 + 0.5 * (1 - x * x * (3 - 2 * x))
        }
    }

    /// `radius` is that of the sound limb there.
    init(front: Double, radius: Double, joints: some Sequence<Joint>) {
        let most = Self.most(radius: radius)
        for index in 0..<Self.directions {
            let direction = 2 * .pi * Double(index) / Double(Self.directions)
            values[index] = Float(joints.reduce(most) { room, joint in
                let aside = abs(remainder(direction - joint.angle, 2 * .pi)), free = min(max((aside - joint.width) / 0.7, 0), 1)
                let kept = joint.room(front: front, most: most)
                return min(room, kept + (most - kept) * (free * free * (3 - 2 * free)))
            })
        }
    }

    init(of branch: Branch, front: Double, in organism: Organism) {
        guard front > -Branch.witheringReach else {
            self.init()
            return
        }
        if let mother = branch.parent.flatMap({ organism.branch(id: $0) }), !branch.isHeirOfItsMother {
            // Its foot goes with the skin on which it stands, and no sooner.
            let most = Self.most(radius: mother.soundRadius(at: branch.attachS))
            let room = Joint(at: branch.attachS, angle: 0, decay: branch.reportedDecay).room(front: front + branch.attachS, most: most)
            self.init()
            values = SIMD8(repeating: Float(room))
            foot = Float(0.75 * mother.soundRadius(at: branch.attachS))
            return
        }
        // An heir goes on from the axis that bore it, and is broken off as one with it.
        var joints: [Joint] = []
        for id in branch.children {
            guard let child = organism.branch(id: id), Self.depends(on: child, front: front) else { continue }
            let place = branch.sample(at: child.attachS), out = child.sample(at: 1.5 * branch.soundRadius(at: child.attachS)).position - place.position
            joints.append(Joint(at: child.attachS, angle: atan2(simd_dot(out, place.frame.binormal), simd_dot(out, place.frame.normal)), decay: child.reportedDecay))
        }
        self.init(front: front, radius: branch.soundRadius(at: min(max(front, 0) + 0.5 * Self.deepest, branch.length)), joints: joints)
        if let heir = branch.children.lazy.compactMap({ organism.branch(id: $0) }).first(where: \.isHeirOfItsMother) { fork = Float(heir.attachS) }
    }

    /// Whether what stands there says something about the end of the limb that bears it.
    static func depends(on child: Branch, front: Double) -> Bool {
        front > -Branch.witheringReach && !child.isHeirOfItsMother && abs(child.attachS - front) < 2 * deepest
    }

    /// The end is broken off where the limb has a good share of its full girth again.
    static let deepest = 0.6 * Branch.witheringReach
    static func most(radius: Double) -> Double { min(1.7 * radius, deepest) }
}

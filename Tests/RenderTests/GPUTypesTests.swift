import Metal
import Testing
import simd
@testable import MorphoRender

/// The two definitions of every shared type, by what the compiler of the shaders says of its own.
struct GPUTypesTests {
    private struct Layout {
        let name: String, size: Int
        let offsets: [String: Int]

        init<T>(_ type: T.Type, _ members: [(String, PartialKeyPath<T>)]) {
            name = "\(type)"
            size = MemoryLayout<T>.stride
            offsets = Dictionary(uniqueKeysWithValues: members.map { ($0.0, MemoryLayout<T>.offset(of: $0.1)!) })
        }
    }

    private static var layouts: [Layout] {
        [
            Layout(NodeShape.self, [("place", \.x), ("normal", \.normal), ("birthTick", \.birthTick)]),
            Layout(NodeGirth.self, [("before", \.before), ("now", \.now)]),
            Layout(LimbRoot.self, [("exit", \.exit), ("end", \.end), ("seat", \.seat), ("width", \.width)]),
            Layout(LimbLife.self, [
                ("glow", \.glow), ("vigor", \.vigor), ("damage", \.damage), ("porosity", \.porosity), ("decay", \.decay),
                ("growing", \.growing), ("ending", \.ending), ("front", \.front), ("foot", \.foot), ("fork", \.fork), ("dusk", \.dusk), ("roomA", \.roomA), ("roomB", \.roomB),
            ]),
            Layout(LimbRecord.self, [
                ("firstNode", \.firstNode), ("nodeCount", \.nodeCount), ("host", \.host), ("spacing", \.spacing),
                ("lengthBefore", \.lengthBefore), ("length", \.length), ("lengthTick", \.lengthTick), ("lengthTicks", \.lengthTicks),
                ("girthTick", \.girthTick), ("girthTicks", \.girthTicks), ("rootTick", \.rootTick), ("rootTicks", \.rootTicks),
                ("rootBefore", \.rootBefore), ("root", \.root), ("endLength", \.endLength),
                ("bornTick", \.bornTick), ("pathDistance", \.pathDistance), ("scale", \.scale), ("state", \.state),
                ("generation", \.generation), ("lifeTick", \.lifeTick), ("lifeTicks", \.lifeTicks),
                ("lifeBefore", \.lifeBefore), ("life", \.life),
                ("seed", \.seed),
            ]),
            Layout(LimbFlow.self, [
                ("start", \.start), ("exit", \.exit), ("ahead", \.ahead), ("power", \.power), ("own", \.own), ("reach", \.reach), ("fade", \.fade),
                ("kin", \.kin), ("ownKin", \.ownKin), ("vigor", \.vigor), ("ownVigor", \.ownVigor), ("stir", \.stir), ("past", \.past), ("aheadBefore", \.aheadBefore), ("settling", \.settling),
            ]),
            Layout(CollarColumn.self, [
                ("top", \.top), ("topHandle", \.topHandle), ("rimHandle", \.rimHandle), ("rim", \.rim),
                ("topAcross", \.topAcross), ("rimAcross", \.rimAcross), ("width", \.width), ("rimPlace", \.rimPlace),
            ]),
            Layout(CollarPlace.self, [
                ("place", \.place), ("bearing", \.bearingX), ("along", \.along), ("radius", \.radius), ("lift", \.lift), ("hostBearing", \.hostBearingX), ("hostPlace", \.hostPlace),
                ("hostRadius", \.hostRadius), ("hostAge", \.hostAge),
            ]),
            Layout(SurfacePiece.self, [("limb", \.limb), ("kind", \.kind), ("from", \.from), ("to", \.to)]),
            Layout(PieceGrid.self, [("level", \.level), ("rows", \.rows)]),
            Layout(FrameUniforms.self, [
                ("clipFromEye", \.clipFromEye), ("eyeCell", \.eyeCell), ("eyeOffset", \.eyeOffset), ("light", \.light), ("rim", \.rim),
                ("right", \.right), ("up", \.up), ("forward", \.forward), ("focalPixels", \.focalPixels), ("tolerance", \.tolerance),
                ("minimumRadius", \.minimumRadius), ("focusDistance", \.focusDistance), ("tick", \.tick), ("tickFraction", \.tickFraction),
                ("timeStep", \.timeStep), ("blur", \.blur), ("corner", \.corner), ("beat", \.beat),
                ("beatPart", \.beatPart), ("start", \.start),
            ]),
            Layout(ShadowUniforms.self, [
                ("clipFromEye", \.clipFromEye), ("texel", \.texel), ("uvPerUnit", \.uvPerUnit), ("size", \.size), ("search", \.search),
                ("lamp", \.lamp),
            ]),
            Layout(OcclusionUniforms.self, [
                ("middle", \.middle), ("perPixel", \.perPixel), ("reach", \.reach), ("contactReach", \.contactReach), ("strength", \.strength), ("taps", \.taps),
            ]),
            Layout(LensUniforms.self, [("widest", \.widest), ("taps", \.taps)]),
            Layout(SheetState.self, [("tension", \.tension), ("perforation", \.perforation), ("ruffle", \.ruffle), ("vitality", \.vitality), ("tear", \.tear), ("thickness", \.thickness), ("size", \.size), ("growing", \.growing)]),
            Layout(SheetRecord.self, [
                ("anchor", \.anchor), ("courses", \.courses), ("reaches", \.reaches), ("kind", \.kind), ("limbA", \.limbA), ("limbB", \.limbB), ("seed", \.seed), ("startA", \.startA), ("startB", \.startB),
                ("lengthBefore", \.lengthBefore), ("length", \.length), ("azimuth", \.azimuth), ("gauge", \.gauge), ("scale", \.scale), ("bornTick", \.bornTick), ("growthTick", \.growthTick), ("growthTicks", \.growthTicks),
                ("stateTick", \.stateTick), ("stateTicks", \.stateTicks), ("before", \.before), ("now", \.now),
            ]),
            Layout(SheetPosts.self, [("widths", \.widths), ("fill", \.fill)]),
            Layout(SheetColumn.self, [
                ("place", \.place), ("along", \.along), ("outside", \.outside), ("nextPlace", \.nextPlace), ("nextAlong", \.nextAlong), ("nextOutside", \.nextOutside), ("course", \.course), ("nextCourse", \.nextCourse),
                ("radius", \.radius), ("whole", \.whole), ("arc", \.arc), ("edge", \.edge),
            ]),
            Layout(SheetVertex.self, [
                ("place", \.place), ("normal", \.normal), ("rest", \.rest), ("across", \.across), ("out", \.out), ("edge", \.edge), ("spread", \.spread), ("skin", \.skin), ("heat", \.heat), ("along", \.along), ("hue", \.hue),
            ]),
            Layout(SheetItem.self, [("sheet", \.sheet)]),
            Layout(SheetGrid.self, [("columns", \.columns), ("rows", \.rows)]),
            Layout(StrandItem.self, [("owner", \.owner), ("kind", \.kind), ("index", \.index), ("share", \.share)]),
            Layout(StrandGrid.self, [("points", \.points), ("sides", \.sides), ("knots", \.knots)]),
            Layout(StrandPoint.self, [
                ("place", \.place), ("radius", \.radius), ("forth", \.forth), ("along", \.along), ("side", \.side), ("heat", \.heat), ("share", \.share), ("tone", \.tone), ("cool", \.cool), ("light", \.light), ("hue", \.hue),
            ]),
            Layout(LookUniforms.self, [
                ("pearl", \.pearl), ("ivory", \.ivory), ("champagne", \.champagne), ("gold", \.gold), ("amber", \.amber), ("bronze", \.bronze), ("key", \.key),
                ("rim", \.rim), ("ambientLow", \.ambientLow), ("ambientHigh", \.ambientHigh), ("scatter", \.scatter), ("ember", \.ember),
                ("emberCore", \.emberCore), ("deep", \.deep), ("haze", \.haze), ("bead", \.bead), ("shaft", \.shaft), ("thin", \.thin), ("cast", \.cast), ("stain", \.stain), ("first", \.first), ("second", \.second), ("third", \.third), ("fourth", \.fourth), ("strandCount", \.strandCount), ("strandRadius", \.strandRadius),
                ("strandGrowth", \.strandGrowth), ("swayStrands", \.swayStrands), ("swayLength", \.swayLength), ("gather", \.gather),
                ("poreCount", \.poreCount), ("poreLength", \.poreLength), ("poreGirth", \.poreGirth), ("poreAge", \.poreAge), ("relief", \.relief),
                ("streakPixels", \.streakPixels), ("strandContrast", \.strandContrast), ("gapOpenness", \.gapOpenness),
                ("poreOpenness", \.poreOpenness), ("matureAge", \.matureAge), ("oldAge", \.oldAge), ("aging", \.aging), ("sheen", \.sheen), ("shineWidth", \.shineWidth),
                ("wrap", \.wrap), ("scatterDepth", \.scatterDepth), ("innerWarmth", \.innerWarmth), ("glow", \.glow), ("glowReach", \.glowReach),
                ("glowThrough", \.glowThrough), ("birthGlow", \.birthGlow), ("birthGlowTime", \.birthGlowTime), ("healingGlow", \.healingGlow),
                ("pulseGlow", \.pulseGlow), ("crestSpacing", \.crestSpacing), ("crestLength", \.crestLength), ("emberGlow", \.emberGlow), ("emberShare", \.emberShare),
                ("hazeStart", \.hazeStart), ("hazeDensity", \.hazeDensity), ("hazeLimit", \.hazeLimit), ("hazeGlow", \.hazeGlow), ("shafts", \.shafts),
                ("exposure", \.exposure), ("bloom", \.bloom), ("bloomThreshold", \.bloomThreshold), ("vignette", \.vignette), ("grain", \.grain),
                ("hairLength", \.hairLength), ("hairDensity", \.hairDensity), ("hairLight", \.hairLight),
                ("tipGlow", \.tipGlow), ("fineRadius", \.fineRadius), ("velvet", \.velvet), ("contact", \.contact),
                ("filmDensity", \.filmDensity), ("fibreDensity", \.fibreDensity), ("filmGlow", \.filmGlow), ("filmPearl", \.filmPearl), ("filmShadow", \.filmShadow), ("laceCell", \.laceCell), ("laceWidth", \.laceWidth), ("laceWear", \.laceWear), ("scallop", \.scallop), ("ribGirth", \.ribGirth),
                ("rimGirth", \.rimGirth), ("rootReach", \.rootReach), ("rimGlow", \.rimGlow), ("threadLength", \.threadLength), ("sprayLength", \.sprayLength), ("sprayGirth", \.sprayGirth), ("beadSize", \.beadSize), ("beadLight", \.beadLight), ("budSize", \.budSize), ("budShare", \.budShare), ("iridescence", \.iridescence), ("breath", \.breath), ("wave", \.wave), ("drape", \.drape), ("tipShare", \.tipShare), ("knotSize", \.knotSize), ("curlLength", \.curlLength), ("poreGroups", \.poreGroups), ("budPoint", \.budPoint), ("swell", \.swell), ("glimmer", \.glimmer), ("undertow", \.undertow), ("leafDepth", \.leafDepth), ("shelter", \.shelter),
                ("variety", \.variety), ("hueWay", \.hueWay), ("hueLineage", \.hueLineage), ("hueVigor", \.hueVigor), ("hueDepth", \.hueDepth), ("wet", \.wet), ("wetLayer", \.wetLayer),
                ("hueFade", \.hueFade), ("hueSettled", \.hueSettled),
            ]),
        ]
    }

    @Test(.enabled(if: hasGPU, noGPU)) func sharedTypesAgree() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), layouts = Self.layouts
        let arguments = layouts.enumerated().map { "device \($1.name) *a\($0) [[buffer(\($0))]]" }.joined(separator: ", ")
        let uses = layouts.indices.map { "a\($0)[1] = a\($0)[0];" }.joined(separator: " ")
        let library = try ShaderLibrary.make(device: device, appending: "\nkernel void useAll(\(arguments)) { \(uses) }")
        var reflection: MTLComputePipelineReflection?
        _ = try device.makeComputePipelineState(function: #require(library.makeFunction(name: "useAll")),
                                                options: [.bindingInfo, .bufferTypeInfo], reflection: &reflection)
        let bindings = try #require(reflection).bindings.compactMap { $0 as? MTLBufferBinding }
        #expect(bindings.count == layouts.count)
        for binding in bindings {
            let layout = layouts[binding.index], type = try #require(binding.bufferStructType)
            #expect(binding.bufferDataSize == layout.size, "size of \(layout.name)")
            #expect(Dictionary(uniqueKeysWithValues: type.members.map { ($0.name, $0.offset) }) == layout.offsets, "\(layout.name)")
        }
    }
}

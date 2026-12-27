import Metal

/// Draws webs, fans and all fine strands, within the passes of the limbs.
///
/// Firm tissue goes the way of the limbs: first its depth, by samples where it covers only part of a
/// pixel, and then its material just where it is in front. The film between comes after everything
/// else and lets it through. So nothing has to be sorted.
final class FilamentPass {
    private let pipelines: SheetPipelines
    private let textures: SheetTextures
    private let view: SheetView

    init(device: MTLDevice, tally: DrawTally, library: MTLLibrary, queue: MTLCommandQueue, framesInFlight: Int) throws {
        pipelines = try SheetPipelines(device: device, library: library)
        textures = try SheetTextures(device: device, library: library, queue: queue)
        view = try SheetView(device: device, tally: tally, framesInFlight: framesInFlight)
    }

    var bytes: Int { pipelines.bytes + textures.bytes + view.bytes }

    var counts: (sheets: Int, strands: Int, triangles: Int) {
        let choice = view.choice
        return (choice.sheets.reduce(0) { $0 + $1.count }, (choice.strands + choice.roots + choice.hairs).reduce(0) { $0 + $1.count }, choice.triangleCount)
    }

    /// `lamp` is what the finer map of shadows shows. What casts shadows from outside of the picture is drawn coarsely.
    func choose(from store: MembraneStore, limbs: ContiguousArray<NodeStore.Limb>, frustum: Frustum, frame: FrameUniforms, departed: Departed, lamp: Frustum?,
                look: LookUniforms, profile: RenderProfile) {
        // Pixels between two columns of a sheet.
        let detail: Float = profile.kind == .exhibition ? 5 : profile.kind == .interactive ? 7 : 12
        view.choose(from: profile.hasSheets ? store.sheets.filter { !departed.hides(sheet: $0.index) } : [], limbs: limbs, departed: departed, frustum: frustum, frame: frame, look: look, detail: detail, lamp: lamp,
                    hasFilaments: profile.hasFilaments)
    }

    func prepare(slot: Int, sheets: MembraneStore) throws { try view.prepare(slot: slot, sheets: sheets.usedIndices) }
    func fill(slot: Int) { view.fill(slot: slot) }

    func shape(_ frame: FrameUniforms, slot: Int, limbs: [MTLBuffer], sheets: MTLBuffer, flows: MTLBuffer, look: LookUniforms,
               into commands: MTLCommandBuffer, timer: PassTimer?) {
        guard view.hasShapes else { return }
        let encoder = commands.makeComputeCommandEncoder(dispatchType: .concurrent)!
        encoder.label = "sheets"
        timer?.start("sheets", encoder)
        view.shape(frame, slot: slot, limbs: limbs, sheets: sheets, flows: flows, look: look, pipelines: pipelines, with: encoder)
        timer?.stop(encoder)
        encoder.endEncoding()
    }

    private func bind(_ sheets: MTLBuffer, with encoder: MTLRenderCommandEncoder) {
        encoder.setFragmentBuffer(sheets, offset: 0, index: 7)
        encoder.setFragmentTexture(textures.lace, index: 4)
        encoder.setFragmentTexture(textures.tangle, index: 5)
    }

    /// `eye` is the frame of the picture, `lamp` that of the map.
    func drawShadows(_ lamp: FrameUniforms, eye: FrameUniforms, slot: Int, sheets: MTLBuffer, look: LookUniforms, with encoder: MTLRenderCommandEncoder) {
        guard view.hasShapes else { return }
        var frame = lamp, look = look
        let shift = (eye.eyeCell - lamp.eyeCell) + (eye.eyeOffset - lamp.eyeOffset), between = SIMD3(shift.x, shift.y, shift.z)
        bind(sheets, with: encoder)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 2)
        view.drawStrands(frame, slot: slot, pipeline: pipelines.strandShadow, pipelines: pipelines, shift: between, isShadow: true, with: encoder)
        // A sheet is not to shade itself.
        encoder.setDepthBias(0, slopeScale: -3, clamp: 0)
        view.drawSheets(frame, slot: slot, pipeline: pipelines.sheetShadow, pipelines: pipelines, shift: between, isShadow: true, with: encoder)
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
    }

    /// `encoder` has the uniforms of the frame for its fragments.
    func drawDepth(_ frame: FrameUniforms, slot: Int, limbs: [MTLBuffer], sheets: MTLBuffer, look: LookUniforms, with encoder: MTLRenderCommandEncoder) {
        var fragmentLook = look
        bind(sheets, with: encoder)
        encoder.setFragmentBytes(&fragmentLook, length: MemoryLayout<LookUniforms>.stride, index: 2)
        view.drawStrands(frame, slot: slot, pipeline: pipelines.strandDepth, pipelines: pipelines, with: encoder)
        view.drawBeads(frame, slot: slot, limbs: limbs, look: look, beads: pipelines.beadDepth, buds: pipelines.budDepth, with: encoder)
        view.drawSheets(frame, slot: slot, pipeline: pipelines.sheetDepth, pipelines: pipelines, with: encoder)
    }

    /// `encoder` has all that surfaces need for their fragments.
    func drawSurface(_ frame: FrameUniforms, slot: Int, limbs: [MTLBuffer], sheets: MTLBuffer, look: LookUniforms, pipelines surface: SheetPipelines.Surface,
                     with encoder: MTLRenderCommandEncoder) {
        bind(sheets, with: encoder)
        view.drawStrands(frame, slot: slot, pipeline: surface.strand, pipelines: pipelines, with: encoder)
        view.drawBeads(frame, slot: slot, limbs: limbs, look: look, beads: surface.bead, buds: surface.bud, with: encoder)
        view.drawSheets(frame, slot: slot, pipeline: surface.sheet, pipelines: pipelines, with: encoder)
    }

    /// After `drawSurface`, with the same encoder.
    func drawFilm(_ frame: FrameUniforms, slot: Int, pipelines surface: SheetPipelines.Surface, with encoder: MTLRenderCommandEncoder) {
        view.drawFilm(frame, slot: slot, pipeline: surface.film, pipelines: pipelines, with: encoder)
    }
}

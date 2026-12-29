import Foundation
import simd
import Metal
import AppKit
import QuartzCore
import AVFoundation
setbuf(stdout, nil)
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path, out = here+"/out", settledBody = here+"/state/settled.body"
var say: [String: String] = [:]; for z in CommandLine.arguments.dropFirst(2) { let p = z.split(separator: "=", maxSplits: 1); say[String(p[0])] = p.count > 1 ? String(p[1]) : "1" }
func ask(_ k: String, _ v: Double) -> Double { say[k].flatMap(Double.init) ?? v }
func laws() -> Law { var L = Law(); for (k,p) in Law.names { if let v = say[k].flatMap(Double.init) { L[keyPath: p] = v } }; return L }
func f(_ x: Double, _ n: Int = 2) -> String { String(format: "%.\(n)f", x) }
func e(_ x: Double) -> String { String(format: "%.1e", x) }
/// The body to look at: the one named, or the settled one (grown once, from a single organ, and kept).
func body() -> Organism { let p = say["load"] ?? settledBody; if FileManager.default.fileExists(atPath: p) { return Organism.load(p) }; return grow(ask("until", 160)) }
func grow(_ until: Double) -> Organism { print("growing the body from one organ"); let b = Organism(laws()), t0 = Date(); while b.t < until { b.step(); if Int(b.t/b.L.dt+0.5) % 200 == 0 { print("  time \(f(b.t,0)): \(b.P) organs, \(b.births) births, \(b.deaths) deaths, \(f(Date().timeIntervalSince(t0),0)) s") } }; try? FileManager.default.createDirectory(atPath: here+"/state", withIntermediateDirectories: true); b.save(settledBody); return b }

struct Shot { var eye: V3, at: V3, degrees: Double, focus: Double, blur: Double, dim: Double, fade: Double, light: Double, line: Double }
let views: [String: Shot] = [
  "body":  Shot(eye: V3(1.15,-3.05,1.95), at: V3(0,0,-0.02), degrees: 41, focus: 2.9, blur: 4, dim: 3.0, fade: 1.6, light: 1.25, line: 1.0),
  "flank": Shot(eye: V3(0.5,-1.75,1.05), at: V3(-0.15,-0.4,0.55), degrees: 42, focus: 0.95, blur: 5, dim: 1.05, fade: 0.8, light: 1.2, line: 1.0),
  "near":  Shot(eye: V3(1.0,-1.35,0.5), at: V3(0.1,-0.55,0.6), degrees: 30, focus: 0.75, blur: 5, dim: 0.8, fade: 0.6, light: 1.15, line: 1.0)]
func aim(_ w: Wire, _ s: Shot, _ height: Int, _ over: Int) { w.view.aim(from: s.eye, at: s.at, degrees: s.degrees); let u = Float(height*over)/1080; w.view.blur = F4(Float(s.focus),Float(s.blur)*u,Float(s.dim),Float(s.fade)); w.view.look.x = Float(s.light*ask("ex",1)); w.view.look.y = max(Float(s.line*ask("line",1))*u*1.0, 0.9) }
func shot(_ n: String) -> Shot { var s = views[n]!; func v3(_ k: String) -> V3? { say[k].map { let q = $0.split(separator: ",").map { Double($0)! }; return V3(q[0],q[1],q[2]) } }; if let x = v3("eye") { s.eye = x }; if let x = v3("at") { s.at = x }; s.degrees = ask("deg",s.degrees); s.focus = ask("focus",s.focus); s.blur = ask("blur",s.blur); s.dim = ask("dim",s.dim); s.fade = ask("fade",s.fade); return s }

/// Difference of each picture from the last, over a coarse grid: a jump in the state shows as a spike above its neighbours.
final class Jumps { var last: [UInt8] = [], d: [Double] = [], mean = 0.0; func look(_ t: MTLTexture) { var b = [UInt8](repeating: 0, count: t.width*t.height*4); t.getBytes(&b, bytesPerRow: t.width*4, from: MTLRegionMake2D(0,0,t.width,t.height), mipmapLevel: 0); var all = 0; for i in stride(from: 1, to: b.count, by: 4) { all += Int(b[i]) }; mean = Double(all)/Double(b.count/4); if !last.isEmpty { var s = 0; for i in stride(from: 1, to: b.count, by: 4) { s += abs(Int(b[i])-Int(last[i])) }; d.append(Double(s)/Double(b.count/4)) }; last = b }
  var text: String { let q = d.sorted(); var spike = 0.0; for i in 2..<max(3,d.count-2) where d.count > 5 { spike = max(spike, d[i]/((d[i-2]+d[i-1]+d[i+1]+d[i+2])/4)) }; return "difference between successive pictures (0-255): median \(f(q[q.count/2],3)), largest \(f(q.last!,3)), largest against its four neighbours \(f(spike,2))x" } }
/// A film, picture by picture.
final class Film { let writer: AVAssetWriter, input: AVAssetWriterInput, put: AVAssetWriterInputPixelBufferAdaptor; var frames = 0; let fps: Int
  init(_ path: String, _ w: Int, _ h: Int, fps: Int = 30, megabits: Double = 45) { let u = URL(fileURLWithPath: path); try? FileManager.default.removeItem(at: u); writer = try! AVAssetWriter(outputURL: u, fileType: .mp4); self.fps = fps
    input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2], AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: megabits*1e6, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]); input.expectsMediaDataInRealTime = false
    put = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h]); writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero) }
  func add(_ i: CGImage) { while !input.isReadyForMoreMediaData { usleep(500) }; var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, put.pixelBufferPool!, &b); CVPixelBufferLockBaseAddress(b!,[]); let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!; c.draw(i, in: CGRect(x: 0,y: 0,width: i.width,height: i.height)); CVPixelBufferUnlockBaseAddress(b!,[]); put.append(b!, withPresentationTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps))); frames += 1 }
  func end() { input.markAsFinished(); let s = DispatchSemaphore(value: 0); writer.finishWriting { s.signal() }; s.wait(); if let e = writer.error { print(e) } } }

let pace = ask("pace", 0.35)                                   // units of the organism's time in one second
switch CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "help" {
case "grow": _ = grow(ask("until",160))
case "still": let b = body(), s = Shape(), k = Look(); for _ in 0..<60 { b.step(); s.take(b,k) }; let w = Wire(b.L,k), W = Int(ask("w",3840)), H = Int(ask("h",2160)), over = Int(ask("over",2)); w.size(W,H,over: over); w.load(s); let p = w.paper(W,H)
  for n in (say["views"] ?? "body,flank,near").split(separator: ",").map(String.init) { aim(w,shot(n),H,over); let i = w.picture(p); let path = (say["to"] ?? out)+"/still-\(n).\(say["type"] ?? "png")"; Wire.save(i,path); print("\(path): \(b.P) organs, \(f(w.gpu*1000,1)) ms, wall/tie/skin/small jobs \(w.tally)") }
case "film": let b = body(), s = Shape(), k = Look(); for _ in 0..<60 { b.step(); s.take(b,k) }; let w = Wire(b.L,k), W = Int(ask("w",1920)), H = Int(ask("h",1080)), over = Int(ask("over",2)), secs = ask("seconds",40); w.size(W,H,over: over); aim(w,shot(say["view"] ?? "flank"),H,over); let p = w.paper(W,H), path = say["to"] ?? out+"/still.mp4", film = Film(path,W,H); var when = b.t-b.L.dt; let b0 = b.births, d0 = b.deaths, t0 = Date(); w.load(s); let every = Int(ask("frames",0)), jump = Jumps()
  for i in 0..<Int(secs*30) { when += pace/30; while when > b.t { b.step(); s.take(b,k); w.load(s) }; let img = w.picture(p, between: Float(1-(b.t-when)/b.L.dt)); film.add(img); if say["jumps"] != nil { jump.look(p) }; if every > 0 && i % every == 0 { Wire.save(img,here+"/tmp/f\(i/every).jpg") } }; film.end(); if say["jumps"] != nil { print(jump.text) }; print("\(path): \(film.frames) pictures, camera still, pace \(pace); in it \(b.births-b0) births, \(b.deaths-d0) deaths; \(f(Date().timeIntervalSince(t0),0)) s")
case "live": Live.run()
case "descent": descent()
case "measure": measure()
case "controls": controls()
case "hour": hour()
default: print("run grow | live | still | film | descent | measure | controls | hour   [name=value ...]   see NOTES.md") }

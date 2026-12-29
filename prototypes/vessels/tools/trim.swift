import AVFoundation
// trim <in> <out> <frames> : the first pictures of a film, copied without encoding again
let a = CommandLine.arguments, x = AVAssetExportSession(asset: AVURLAsset(url: URL(fileURLWithPath: a[1])), presetName: AVAssetExportPresetPassthrough)!
x.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(Int(a[3])!), timescale: 30)); try await x.export(to: URL(fileURLWithPath: a[2]), as: .mp4)

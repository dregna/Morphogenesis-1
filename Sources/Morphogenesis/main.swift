import AppKit
import MorphoLive

// A life that can be watched.

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--help") {
    print(LaunchOptions.usage)
    exit(0)
}
let options: LaunchOptions
do {
    options = try LaunchOptions(arguments: arguments)
} catch {
    FileHandle.standardError.write(Data("Morphogenesis: \(error)\n\(LaunchOptions.usage)\n".utf8))
    exit(2)
}
let application = NSApplication.shared, delegate = AppDelegate(options: options)
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()

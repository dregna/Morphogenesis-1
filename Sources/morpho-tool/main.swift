import Foundation

struct UsageError: Error, CustomStringConvertible {
    let description: String
}

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch arguments.first {
    case "grow":
        try GrowCommand(arguments: Array(arguments.dropFirst())).run()
    case "still":
        try StillCommand(arguments: Array(arguments.dropFirst())).run()
    case "journey":
        try JourneyCommand(arguments: Array(arguments.dropFirst())).run()
    case "clip":
        try ClipCommand(arguments: Array(arguments.dropFirst())).run()
    case "bench":
        try BenchmarkCommand(arguments: Array(arguments.dropFirst())).run()
    case "axes":
        try AxesCommand(arguments: Array(arguments.dropFirst())).run()
    case "soak":
        try SoakCommand(arguments: Array(arguments.dropFirst())).run()
    default:
        print("""
            usage: morpho-tool grow [--seed N] [--duration SECONDS] [--rows N] [--config FILE] [--save FILE]
                   \(StillCommand.usage.split(separator: "\n").joined(separator: "\n       "))
                   \(JourneyCommand.usage.split(separator: "\n").joined(separator: "\n       "))
                   \(ClipCommand.usage.split(separator: "\n").joined(separator: "\n       "))
                   \(BenchmarkCommand.usage.split(separator: "\n").joined(separator: "\n       "))
                   \(SoakCommand.usage.split(separator: "\n").joined(separator: "\n       "))
                   \(AxesCommand.usage.split(separator: "\n").joined(separator: "\n       "))

            grow   Develops an organism without display and prints how it fares by simulated age.
            still  Draws pictures of one organism and prints what they cost the GPU.
                   POSE is \(StillPose.names).
            journey  Lets the autonomous camera watch a living organism: contact sheets, films, and statistics.
            clip   Films a living organism along a way from one pose to another, or sideways, or from one place.
            bench  Tests 01 to 04: grows organisms of 100 to 10,000 structures and measures what watching them live costs.
            soak   Test 05: lets an organism live for very long, with its saves, and tells what grows with time.
            axes   Lets a life of today grow and tells how its substance is spread over its limbs, and how far it reaches.
            """)
        exit(arguments.isEmpty ? 0 : 1)
    }
} catch {
    FileHandle.standardError.write(Data("morpho-tool \(arguments[0]): \(error)\n".utf8))
    exit(1)
}

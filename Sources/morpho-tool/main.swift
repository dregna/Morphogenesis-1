import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "grow":
    do {
        try GrowCommand(arguments: Array(arguments.dropFirst())).run()
    } catch {
        FileHandle.standardError.write(Data("morpho-tool grow: \(error)\n".utf8))
        exit(1)
    }
default:
    print("""
        usage: morpho-tool grow [--seed N] [--duration SECONDS] [--rows N] [--config FILE]

        grow   Develops an organism without display and prints how it fares by simulated age.
        """)
    exit(arguments.isEmpty ? 0 : 1)
}

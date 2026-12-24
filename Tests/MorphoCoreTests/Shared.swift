@testable import MorphoCore

/// Something dear to grow that several tests look at and none may change. Those that wait
/// for it leave their threads to others, and it goes ahead of whatever else is due.
struct Shared<Value> {
    private struct Box: @unchecked Sendable { let value: Value }
    private let task: Task<Box, Never>

    init(_ grow: @escaping @Sendable () async -> Value) {
        task = Task.detached(priority: .high) { Box(value: await grow()) }
    }

    var value: Value { get async { await task.value.value } }
}

extension SimConfig {
    /// The same by the rules of lives born before the founder grew without end and the young were slender.
    var ofBefore: SimConfig {
        var config = self
        (config.founderReach, config.youthfulSubstance, config.youth) = (nil, nil, nil)
        return config
    }
}

/// Independent lives side by side, in order.
func parallel<T>(_ count: Int, _ life: @escaping @Sendable (Int) -> T) async -> [T] {
    await withTaskGroup(of: Life<T>.self) { group in
        for index in 0..<count { group.addTask { Life(index: index, value: life(index)) } }
        var results = [T?](repeating: nil, count: count)
        for await life in group { results[life.index] = life.value }
        return results.map { $0! }
    }
}

private struct Life<Value>: @unchecked Sendable {
    let index: Int, value: Value
}

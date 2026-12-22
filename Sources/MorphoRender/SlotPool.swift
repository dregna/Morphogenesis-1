/// Hands out runs of slots in one large buffer, in sizes of powers of two, and takes them back.
/// Neighbouring free runs of equal size join, so that no churn uses the buffer up.
struct SlotPool {
    /// The least that is handed out.
    let smallest: Int
    private(set) var capacity: Int
    private(set) var used = 0
    /// Starts of the free runs by size class, descending. The lowest is given out first.
    private var free: [[Int]]

    init(smallest: Int, capacity: Int) {
        precondition(smallest.nonzeroBitCount == 1 && capacity.nonzeroBitCount == 1 && capacity >= smallest)
        self.smallest = smallest
        self.capacity = capacity
        free = Array(repeating: [], count: (capacity / smallest).trailingZeroBitCount + 1)
        free[free.count - 1] = [0]
    }

    /// Slots that a request for `count` occupies.
    func size(for count: Int) -> Int {
        var size = smallest
        while size < count { size *= 2 }
        return size
    }

    private func sizeClass(_ count: Int) -> Int { (size(for: count) / smallest).trailingZeroBitCount }

    /// The start of a run of at least `count` slots, a multiple of its size. `capacity` may rise.
    mutating func allocate(_ count: Int) -> Int {
        let wanted = sizeClass(count)
        while !free.indices.contains(wanted) || free[wanted...].allSatisfy(\.isEmpty) { double() }
        var found = free[wanted...].firstIndex { !$0.isEmpty }!
        let start = free[found].removeLast()
        while found > wanted {
            found -= 1
            insert(start + smallest << found, into: found)
        }
        used += smallest << wanted
        return start
    }

    mutating func release(_ start: Int, count: Int) {
        var level = sizeClass(count), start = start
        used -= smallest << level
        while level < free.count - 1 {
            let neighbour = start ^ (smallest << level)
            let index = free[level].partitioningIndex { $0 <= neighbour }
            guard index < free[level].count, free[level][index] == neighbour else { break }
            free[level].remove(at: index)
            start = min(start, neighbour)
            level += 1
        }
        insert(start, into: level)
    }

    private mutating func double() {
        free.append([])
        // The new half is free. It joins the old one if that is free as well.
        let top = free.count - 2
        if free[top] == [0] {
            free[top] = []
            free[top + 1] = [0]
        } else {
            insert(capacity, into: top)
        }
        capacity *= 2
    }

    private mutating func insert(_ start: Int, into level: Int) {
        free[level].insert(start, at: free[level].partitioningIndex { $0 <= start })
    }
}

extension Array {
    /// Binary search: the first index at which `predicate` holds, given that it holds for every
    /// element after one for which it does.
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if predicate(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

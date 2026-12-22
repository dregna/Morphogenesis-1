import Foundation
import Metal

/// Memory of the GPU's own that holds an array and grows with it. The processor writes to it by
/// way of a `StagingArea`.
final class GPUBuffer<Element> {
    private(set) var buffer: MTLBuffer
    private(set) var capacity: Int
    private let label: String

    init(device: MTLDevice, capacity: Int, label: String) throws {
        self.capacity = capacity
        self.label = label
        buffer = try Self.make(device, capacity, label)
    }

    private static func make(_ device: MTLDevice, _ capacity: Int, _ label: String) throws -> MTLBuffer {
        let length = capacity * MemoryLayout<Element>.stride
        guard let buffer = device.makeBuffer(length: length, options: .storageModePrivate) else {
            throw RenderError.outOfMemory("\(label), \(length >> 20) MB")
        }
        buffer.label = label
        return buffer
    }

    /// Makes room for `count` elements. What was there is kept if there is a staging area to copy
    /// it by, and else lost.
    func reserve(_ count: Int, staging: StagingArea? = nil) throws {
        guard count > capacity else { return }
        var larger = capacity
        while larger < count { larger *= 2 }
        let old = buffer
        buffer = try Self.make(old.device, larger, label)
        capacity = larger
        staging?.copy(from: old, to: buffer, length: old.length)
    }

    func write(_ elements: [Element], at index: Int, staging: StagingArea) throws {
        guard !elements.isEmpty else { return }
        try elements.withUnsafeBytes {
            try staging.write($0, to: buffer, offset: index * MemoryLayout<Element>.stride)
        }
    }
}

/// Collects what is to be copied to the GPU before the next frame. Its shared buffers are used
/// again once the frame that needed them is complete.
final class StagingArea: @unchecked Sendable {
    private struct Copy {
        let source: MTLBuffer, sourceOffset: Int
        let target: MTLBuffer, targetOffset: Int
        let length: Int
    }

    private let device: MTLDevice
    private var copies: [Copy] = []
    /// Those that the pending copies read. The last one still has room.
    private var filled: [MTLBuffer] = []
    private var offset = 0
    /// Written to when frames complete, on any thread.
    private var idle: [MTLBuffer] = []
    private let lock = NSLock()
    /// Bytes handed over since the last flush.
    private(set) var pendingBytes = 0
    /// Of all shared buffers in being.
    var allocatedBytes: Int { lock.withLock { allocated } }
    private var allocated = 0
    /// A failure for tests to try: there is memory for so many more blocks.
    var blocksLeft: Int?

    private static let blockSize = 2 << 20
    /// What a whole organism needs is given back; ordinary updates never need as much.
    private static let mostIdle = 8

    init(device: MTLDevice) { self.device = device }

    func write(_ bytes: UnsafeRawBufferPointer, to target: MTLBuffer, offset targetOffset: Int) throws {
        if filled.last.map({ offset + bytes.count > $0.length }) ?? true { try takeBlock(atLeast: bytes.count) }
        let source = filled[filled.count - 1]
        source.contents().advanced(by: offset).copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
        if let last = copies.last, last.source === source, last.target === target,
           last.sourceOffset + last.length == offset, last.targetOffset + last.length == targetOffset {
            copies[copies.count - 1] = Copy(source: source, sourceOffset: last.sourceOffset, target: target,
                                            targetOffset: last.targetOffset, length: last.length + bytes.count)
        } else {
            copies.append(Copy(source: source, sourceOffset: offset, target: target, targetOffset: targetOffset,
                               length: bytes.count))
        }
        offset += bytes.count
        pendingBytes += bytes.count
    }

    func copy(from source: MTLBuffer, at sourceOffset: Int = 0, to target: MTLBuffer, at targetOffset: Int = 0,
              length: Int) {
        copies.append(Copy(source: source, sourceOffset: sourceOffset, target: target, targetOffset: targetOffset,
                           length: length))
    }

    private func takeBlock(atLeast length: Int) throws {
        if let left = blocksLeft {
            guard left > 0 else { throw RenderError.outOfMemory("a test") }
            blocksLeft = left - 1
        }
        let reused: MTLBuffer? = lock.withLock {
            idle.firstIndex { $0.length >= length }.map { idle.remove(at: $0) }
        }
        if let reused {
            filled.append(reused)
            offset = 0
            return
        }
        let size = max(length, Self.blockSize)
        guard let block = device.makeBuffer(length: size, options: [.storageModeShared, .cpuCacheModeWriteCombined]) else {
            throw RenderError.outOfMemory("staging, \(size >> 20) MB")
        }
        block.label = "staging"
        lock.withLock { allocated += size }
        filled.append(block)
        offset = 0
    }

    var isEmpty: Bool { copies.isEmpty }

    /// Encodes all pending copies, in the order in which they were asked for. The memory comes back
    /// when they are complete, or when the result is called because they never will be.
    @discardableResult func flush(into commands: MTLCommandBuffer) -> Once {
        guard !copies.isEmpty else { return Once {} }
        let encoder = commands.makeBlitCommandEncoder()!
        encoder.label = "uploads"
        for copy in copies {
            encoder.copy(from: copy.source, sourceOffset: copy.sourceOffset, to: copy.target,
                         destinationOffset: copy.targetOffset, size: copy.length)
        }
        encoder.endEncoding()
        let used = filled
        copies = []
        filled = []
        pendingBytes = 0
        let finish = Once { self.takeBack(used) }
        commands.addCompletedHandler { _ in finish() }
        return finish
    }

    /// Forgets all pending copies. No command buffer knows of their memory, so it is free at once.
    func discard() {
        let used = filled
        copies = []
        filled = []
        pendingBytes = 0
        takeBack(used)
    }

    private func takeBack(_ blocks: [MTLBuffer]) {
        lock.withLock {
            for block in blocks {
                if block.length == Self.blockSize, idle.count < Self.mostIdle {
                    idle.append(block)
                } else {
                    allocated -= block.length
                }
            }
        }
    }
}

/// Work to be done one time, by whoever comes first.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var work: (() -> Void)?

    init(_ work: @escaping () -> Void) { self.work = work }

    func callAsFunction() {
        let work = lock.withLock {
            defer { self.work = nil }
            return self.work
        }
        work?()
    }
}

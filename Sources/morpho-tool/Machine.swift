import Darwin
import Foundation
import Metal

/// On what something was measured. Nothing in it tells whose machine it is.
struct Machine: Codable {
    var processor = "", cores = 0, memoryGB = 0.0, system = "", gpu = "", gpuMemoryGB = 0.0
    /// Average number of threads that wanted to run in the minute before: near 0 on a quiet machine.
    var loadBefore = 0.0

    init(_ device: MTLDevice?) {
        processor = Self.text("machdep.cpu.brand_string") ?? "unknown"
        let info = ProcessInfo.processInfo
        (cores, memoryGB) = (info.activeProcessorCount, Double(info.physicalMemory) / 1_073_741_824)
        let version = info.operatingSystemVersion
        system = "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        (gpu, gpuMemoryGB) = (device?.name ?? "none used", Double(device?.recommendedMaxWorkingSetSize ?? 0) / 1_073_741_824)
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { loadBefore = loads[0] }
    }

    private static func text(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        return sysctlbyname(name, &bytes, &size, nil, 0) == 0 ? String(cString: bytes) : nil
    }

    /// Memory the system charges to this process, in bytes.
    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}

/// Writes what was measured, with sorted names and no more digits than mean something.
func writeMeasurements<T: Encodable>(_ value: T, to url: URL) throws {
    func rounded(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.map(rounded) }
        if let object = value as? [String: Any] { return object.mapValues(rounded) }
        guard let number = value as? NSNumber, CFNumberIsFloatType(number), CFGetTypeID(number) != CFBooleanGetTypeID() else { return value }
        // As a decimal, or its binary digits would all be written.
        return NSDecimalNumber(string: String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), number.doubleValue.magnitude < 1e4 ? number.doubleValue : number.doubleValue.rounded()))
    }
    let object = rounded(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)))
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
}

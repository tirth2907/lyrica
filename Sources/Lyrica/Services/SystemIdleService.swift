import Foundation
import IOKit

/// Queries genuine macOS HID idle time via IOKit without Accessibility hacks.
public enum SystemIdleService {
    /// Returns seconds elapsed since the last hardware mouse, trackpad, or keyboard event.
    public static func systemIdleSeconds() -> TimeInterval {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOHIDSystem"),
            &iterator
        )
        guard result == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iterator) }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return 0 }
        defer { IOObjectRelease(entry) }

        var unmanagedDict: Unmanaged<CFMutableDictionary>?
        let propsResult = IORegistryEntryCreateCFProperties(
            entry,
            &unmanagedDict,
            kCFAllocatorDefault,
            0
        )
        guard propsResult == KERN_SUCCESS,
              let dict = unmanagedDict?.takeRetainedValue() as? [String: Any],
              let idleObj = dict["HIDIdleTime"] else {
            return 0
        }

        if let idleNs = idleObj as? UInt64 {
            return TimeInterval(idleNs) / 1_000_000_000.0
        }
        if let idleNs = idleObj as? Int64 {
            return TimeInterval(max(0, idleNs)) / 1_000_000_000.0
        }
        if let idleData = idleObj as? Data, idleData.count >= MemoryLayout<UInt64>.size {
            let idleNs = idleData.withUnsafeBytes { $0.load(as: UInt64.self) }
            return TimeInterval(idleNs) / 1_000_000_000.0
        }
        return 0
    }
}

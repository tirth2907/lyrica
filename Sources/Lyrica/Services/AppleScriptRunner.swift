import AppKit
import Foundation

public struct AppleScriptExecutionError: Error, Sendable {
    public let code: Int
    public let message: String
}

/// Runs AppleScript safely off the main thread on a dedicated serial queue,
/// guarding against inadvertently launching closed applications.
public final class AppleScriptRunner: @unchecked Sendable {
    public static let shared = AppleScriptRunner()

    private let queue = DispatchQueue(label: "com.lyrica.applescript", qos: .userInitiated)

    private init() {}

    /// Checks whether an application with any of the given bundle identifiers is currently running.
    public static func isAnyAppRunning(bundleIdentifiers: [String]) -> Bool {
        for identifier in bundleIdentifiers {
            if !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty {
                return true
            }
        }
        return false
    }

    public static func runningBundleIdentifier(from candidates: [String]) -> String? {
        for identifier in candidates {
            if !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty {
                return identifier
            }
        }
        return nil
    }

    /// Executes an AppleScript source string and returns its raw descriptor.
    public func execute(_ source: String) async -> Result<NSAppleEventDescriptor, AppleScriptExecutionError> {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(returning: .failure(AppleScriptExecutionError(code: -1, message: "Failed to compile AppleScript.")))
                    return
                }
                var errorDict: NSDictionary?
                let descriptor = script.executeAndReturnError(&errorDict)
                if let errorDict {
                    let code = (errorDict[NSAppleScript.errorNumber] as? Int) ?? -1
                    let msg = (errorDict[NSAppleScript.errorMessage] as? String) ?? "Unknown AppleScript error"
                    continuation.resume(returning: .failure(AppleScriptExecutionError(code: code, message: msg)))
                    return
                }
                continuation.resume(returning: .success(descriptor))
            }
        }
    }
}

import Foundation
import OSLog

public struct DiagnosticEvent: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: Date
    public let category: String
    public let message: String
    public let isError: Bool
}

/// Capped ring-buffer diagnostic logger + OSLog bridge for live troubleshooting.
@MainActor
public final class DiagnosticLogger: ObservableObject {
    public static let shared = DiagnosticLogger()

    @Published public private(set) var events: [DiagnosticEvent] = []
    private let logger = Logger(subsystem: "com.lyrica.macos", category: "runtime")
    private let maxEntries = 140

    private init() {}

    public func log(_ category: String, _ message: String, isError: Bool = false) {
        if isError {
            logger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
        } else {
            logger.debug("[\(category, privacy: .public)] \(message, privacy: .public)")
        }

        // Deduplicate identical consecutive messages within 4 seconds
        if let last = events.first,
           last.category == category,
           last.message == message,
           Date().timeIntervalSince(last.timestamp) < 4.0 {
            return
        }

        let entry = DiagnosticEvent(timestamp: Date(), category: category, message: message, isError: isError)
        events.insert(entry, at: 0)
        if events.count > maxEntries {
            events.removeLast(events.count - maxEntries)
        }
    }

    public func clear() {
        events.removeAll()
    }
}

import Foundation

/// Sent only over the anonymous pipe inherited by a DaysYet-owned helper.
struct MacDockTileMessage: Codable {
    let image: Data
    let title: String
    let accessibilityLabel: String
    let groupTitle: String
    let settingsTitle: String
    let returnTitle: String
    let quitTitle: String
    var displayRevision: UInt64? = nil
}

/// An acknowledgement confirms the helper called display() for this revision.
/// It is not a WindowServer fence; callers still allow a display update to land.
struct MacDockTileDisplayState {
    private(set) var sent: UInt64 = 0
    private(set) var displayed: UInt64 = 0
    var isCurrent: Bool { sent > 0 && displayed == sent }

    mutating func nextRevision() -> UInt64 {
        sent += 1
        return sent
    }

    static func acknowledgement(_ revision: UInt64) -> String { "displayed:\(revision)" }

    @discardableResult
    mutating func receive(_ line: String) -> Bool {
        let prefix = "displayed:"
        guard line.hasPrefix(prefix) else { return false }
        let raw = line.dropFirst(prefix.count)
        guard !raw.isEmpty, raw.utf8.allSatisfy({ (48...57).contains($0) }),
              let revision = UInt64(raw), revision > 0, revision <= sent else { return false }
        displayed = max(displayed, revision)
        return true
    }
}

enum MacDockTileAction: String {
    case openGroup, settings, returnToEdge, quit
}

/// A pipe read can split a line or include several complete lines. The
/// exclusive byte limit applies to one line, including its trailing LF.
struct MacDockTileLineReader {
    private let limit: Int
    private var partial = Data()

    init(limit: Int) {
        precondition(limit > 1)
        self.limit = limit
    }

    /// Consume only the next line, so callers can stop between actions.
    mutating func next(from unread: inout Data) throws -> Data? {
        guard !unread.isEmpty else { return nil }
        let available = limit - 1 - partial.count
        guard let newline = unread.prefix(available).firstIndex(of: 10) else {
            guard unread.count < available else { throw CocoaError(.fileReadTooLarge) }
            partial.append(unread)
            unread = Data()
            return nil
        }

        let bytes = unread[..<newline]
        unread = unread[unread.index(after: newline)...]
        guard !partial.isEmpty else { return bytes }
        partial.append(bytes)
        defer { partial = Data() }
        return partial
    }
}

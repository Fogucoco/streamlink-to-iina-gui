import Foundation

/// Logs in ~/Library/Logs/Streamlink to IINA: app.log, plus two files for every playback session.
public final class LogStore {
    public struct SessionFiles: Equatable {
        public let id, player, mpv: String
    }

    public static let shared = LogStore(folder: NSHomeDirectory() + "/Library/Logs/Streamlink to IINA")

    public let folder: String
    private let maxBytes: Int
    private let keptSessions: Int
    private let queue = DispatchQueue(label: "log")
    private let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    public init(folder: String, maxBytes: Int = 1 << 20, keptSessions: Int = 10) {
        self.folder = folder
        self.maxBytes = maxBytes
        self.keptSessions = keptSessions
    }

    public func write(_ message: String) {
        queue.sync {
            let files = FileManager.default
            try? files.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let path = folder + "/app.log"
            if let size = (try? files.attributesOfItem(atPath: path))?[.size] as? Int, size > maxBytes {
                try? files.removeItem(atPath: path + ".1")
                try? files.moveItem(atPath: path, toPath: path + ".1")
            }
            if !files.fileExists(atPath: path) { files.createFile(atPath: path, contents: nil) }
            guard let handle = FileHandle(forWritingAtPath: path) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("\(time.string(from: Date())) \(message)\n".utf8))
        }
    }

    /// Files for a new session. Removes the oldest sessions, except those in `active`.
    public func newSession(active: Set<String> = [], date: Date = Date()) -> SessionFiles {
        let files = FileManager.default
        try? files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let id = stamp.string(from: date) + "-" + UUID().uuidString.prefix(6)

        let names = (try? files.contentsOfDirectory(atPath: folder)) ?? []
        let ids = Set(names.compactMap { $0.wholeMatch(of: /(?:player|mpv)-(\d{8}-\d{6}-\w{6})\.log/).map { String($0.1) } })
        for old in ids.subtracting(active).sorted(by: >).dropFirst(keptSessions - 1) {
            try? files.removeItem(atPath: "\(folder)/player-\(old).log")
            try? files.removeItem(atPath: "\(folder)/mpv-\(old).log")
        }
        return SessionFiles(id: id, player: "\(folder)/player-\(id).log", mpv: "\(folder)/mpv-\(id).log")
    }
}

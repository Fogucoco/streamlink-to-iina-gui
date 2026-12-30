import Foundation
import StreamCore

/// Reads the front tab of a browser through Apple Events. macOS asks for permission the first time.
enum Browser {
    struct Tab {
        let url: String
        let title: String?
    }

    private static let safari: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]
    private static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.brave.Browser",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "org.chromium.Chromium", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
    ]

    static func isSupported(_ bundleID: String?) -> Bool {
        bundleID.map { safari.contains($0) || chromium.contains($0) } ?? false
    }

    /// Runs osascript, because NSAppleScript would block the main thread, for example while macOS shows
    /// its permission dialog. The permission still belongs to this app, which starts osascript.
    static func readTab(of bundleID: String, name: String,
                        completion: @escaping (Result<Tab, Failure>) -> Void) throws -> ChildProcess {
        let isSafari = safari.contains(bundleID)
        let tab = isSafari ? "front document" : "active tab of front window"
        let title = isSafari ? "name" : "title"
        let script = """
        tell application id "\(bundleID)"
          set theURL to URL of \(tab)
          set theTitle to ""
          try
            set theTitle to \(title) of \(tab)
          end try
        end tell
        return (theURL as text) & linefeed & (theTitle as text)
        """
        return try ChildProcess("/usr/bin/osascript", ["-e", script]) { result in
            let errors = String(decoding: result.errors, as: UTF8.self)
            guard result.status == 0 else {
                LogStore.shared.write("osascript: \(errors.trimmingCharacters(in: .whitespacesAndNewlines))")
                return completion(.failure(errors.contains("-1743") ? .browserAccessDenied(browser: name) : .noLink(browser: name)))
            }
            let lines = String(decoding: result.output, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
            let title = lines.dropFirst().first.map(String.init) ?? ""
            completion(.success(Tab(url: String(lines.first ?? ""), title: title.isEmpty ? nil : title)))
        }
    }
}

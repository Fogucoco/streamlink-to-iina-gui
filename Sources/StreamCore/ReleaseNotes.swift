import Foundation

/// The list of changes in the notes of a release, as plain text.
public enum ReleaseNotes {
    /// The first points of a Markdown or HTML list. Lines that go on are joined.
    public static func points(_ notes: String?, limit: Int = 4) -> [String] {
        guard let notes else { return [] }
        var points: [String] = []
        if notes.contains("<li") {
            points = notes.matches(of: /(?s)<li[^>]*>(.*?)<\/li>/).map {
                String($0.1).replacing(/<[^>]+>/, with: "")
                    .replacing("&lt;", with: "<").replacing("&gt;", with: ">").replacing("&amp;", with: "&")
            }
        } else {
            var isOpen = false
            for line in notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                if let match = line.wholeMatch(of: /[-*] +(.+)/) {
                    points.append(String(match.1))
                    isOpen = true
                } else if isOpen, line.hasPrefix(" "), !points.isEmpty {
                    points[points.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
                } else {
                    isOpen = false
                }
            }
            points = points.map {
                $0.replacing(/\[([^\]]+)\]\([^)]*\)/) { String($0.1) }.replacing(/\*\*|`/, with: "")
            }
        }
        return Array(points.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(limit))
    }
}

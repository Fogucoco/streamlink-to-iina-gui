import Foundation
import StreamCore

/// The stream that was loading when the app restarted for an update.
struct InterruptedStream {
    let link: StreamLink
    let title: String
    let isTyped: Bool
    /// Picked for this stream only.
    let quality: String?
    private static let key = "interruptedStream"

    func save() {
        var item: [String: Any] = ["link": link.original, "title": title, "isTyped": isTyped, "time": Date()]
        item["quality"] = quality
        UserDefaults.standard.set(item, forKey: Self.key)
    }

    /// Works once. An old one doesn't count: the restart has failed then.
    static func take() -> InterruptedStream? {
        guard let item = UserDefaults.standard.dictionary(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        guard let time = item["time"] as? Date, Date().timeIntervalSince(time) < 300,
              let link = (item["link"] as? String).flatMap(StreamLink.init) else { return nil }
        return InterruptedStream(link: link, title: item["title"] as? String ?? link.fallbackTitle,
                                 isTyped: item["isTyped"] as? Bool ?? true, quality: item["quality"] as? String)
    }
}

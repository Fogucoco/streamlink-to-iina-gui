import Foundation

/// What the user typed: a link or the name of a channel.
public enum ChannelInput: Equatable {
    case link(StreamLink)
    case name(String)

    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = StreamLink(text) {
            self = .link(link)
        } else if text.wholeMatch(of: /@?[A-Za-z0-9_-]{1,64}/) != nil, text.contains(where: { $0.isLetter || $0.isNumber }) {
            self = .name(text.trimmingPrefix("@").lowercased())
        } else if text.firstMatch(of: /^(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}(?::\d+)?(?:[\/?#]|$)/) != nil,
                  let link = StreamLink("https://" + text) {
            self = .link(link)      // "twitch.tv/name"
        } else {
            return nil
        }
    }
}

import Foundation

public struct StreamInfo: Equatable {
    public let qualities: [Quality]
    public let title: String?

    /// Reads the reply of `streamlink --json`. `errors` is its stderr, used when there is no reply.
    public static func parse(_ output: Data, errors: Data = Data()) -> Result<StreamInfo, Failure> {
        guard let reply = try? JSONSerialization.jsonObject(with: output) as? [String: Any] else {
            return .failure(Failure(streamlinkError: String(decoding: errors, as: UTF8.self)))
        }
        if let error = reply["error"] as? String { return .failure(Failure(streamlinkError: error)) }
        let qualities = Qualities.sorted((reply["streams"] as? [String: Any] ?? [:]).keys)
        guard !qualities.isEmpty else { return .failure(.offline) }
        let metadata = reply["metadata"] as? [String: Any] ?? [:]
        let title = ["author", "title"]
            .compactMap { (metadata[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " – ")
            .replacingOccurrences(of: "\n", with: " ")
        return .success(StreamInfo(qualities: qualities, title: title.isEmpty ? nil : title))
    }

    /// Asks streamlink for the qualities. Kill the returned process to cancel; the completion still comes.
    public static func lookup(_ link: StreamLink, streamlink: String,
                              completion: @escaping (Result<StreamInfo, Failure>) -> Void) throws -> ChildProcess {
        try ChildProcess(streamlink, ["--json", "--", link.playbackURL]) { result in
            completion(parse(result.output, errors: result.errors))
        }
    }
}

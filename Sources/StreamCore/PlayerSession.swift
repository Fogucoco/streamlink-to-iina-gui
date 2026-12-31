import Foundation

/// One stream in one IINA window, run by the bundled Python script. Lives on the main queue.
public final class PlayerSession {
    public enum Event: Equatable {
        /// Data arrives and IINA is opening.
        case started
        /// IINA is running.
        case opened(pid: Int32)
        /// Nothing was played.
        case failed(Failure)
        /// A live stream is offline or could not be resumed. The session holds until `resume` or `stop`.
        case ended(Failure)
        /// The script and its processes are gone. Always the last event.
        case finished
    }

    public let files: LogStore.SessionFiles
    private var process: ChildProcess?
    private var reported = false    // started or failed was sent
    private var cancelled = false
    private let onEvent: (Event) -> Void

    public init(link: StreamLink, quality: String, title: String, tools: Tools, script: String,
                files: LogStore.SessionFiles, onEvent: @escaping (Event) -> Void) throws {
        self.files = files
        self.onEvent = onEvent
        var arguments = ["-I", script,
                         "--streamlink=\(tools.streamlink)", "--ffmpeg=\(tools.ffmpeg)", "--iina-cli=\(tools.iinaCLI)",
                         "--mpv-log=\(files.mpv)", "--chat-url=\(link.chatURL)", "--title=\(title)"]
        if let geometry = IINASettings.windowGeometry() { arguments.append("--geometry=\(geometry)") }
        if link.isLive { arguments.append("--live") }
        arguments += [link.playbackURL, quality]
        process = try ChildProcess(tools.python, arguments, errorFile: files.player, hasInput: true,
                                   onLine: { [weak self] in self?.handle($0) },
                                   onExit: { [self] in finish(status: $0.status) })
    }

    /// Stops a session whose IINA window has not opened yet.
    public func cancel() {
        cancelled = true
        process?.terminate()
    }

    /// Starts the stream again in the same IINA window. Only after `.ended`.
    public func resume() { process?.send("resume") }

    /// Lets IINA play what is left. Only after `.ended`.
    public func stop() { process?.send("stop") }

    private func handle(_ line: String) {
        guard !cancelled,
              let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let event = message["event"] as? String else { return }
        let error = message["error"] as? String ?? ""
        switch event {
        case "started":
            reported = true
            onEvent(.started)
        case "opened":
            onEvent(.opened(pid: (message["pid"] as? NSNumber)?.int32Value ?? 0))
        case "failed":
            reported = true
            onEvent(.failed(message["source"] as? String == "iina" ? .iinaDidNotStart : Failure(streamlinkError: error)))
        case "ended":
            onEvent(.ended(Failure(reconnectError: error)))
        default:
            break
        }
    }

    private func finish(status: Int32) {
        process = nil
        if !reported && !cancelled {
            onEvent(.failed(.unexpected(tr("The player script stopped (code \(status)).",
                                           "Скрипт плеера остановился (код \(status))."))))
        }
        onEvent(.finished)
    }
}

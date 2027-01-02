import Foundation

/// A program in its own process group, so that it can be stopped together with its children.
/// When the program exits, whatever is left of its group is killed. Callbacks come on the main queue.
public final class ChildProcess {
    public struct Result {
        public let status: Int32      // exit code, or 128 + signal
        public let output: Data
        public let errors: Data
    }

    private let lock = NSLock()
    private var running = true
    public let pid: pid_t
    private let input: FileHandle?

    /// - errorFile: where stderr goes; without it stderr is collected into `Result.errors`.
    /// - hasInput: gives it a pipe as stdin, for `send`. It is closed when this app exits.
    /// - onLine: gets every line of stdout; without it stdout is collected into `Result.output`.
    public init(_ executable: String, _ arguments: [String], environment: [String: String] = ChildProcess.environment,
                errorFile: String? = nil, hasInput: Bool = false, onLine: ((String) -> Void)? = nil,
                onExit: @escaping (Result) -> Void) throws {
        let out = Pipe(), err = Pipe(), stdin = hasInput ? Pipe() : nil
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if let stdin {
            posix_spawn_file_actions_adddup2(&actions, stdin.fileHandleForReading.fileDescriptor, 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, out.fileHandleForWriting.fileDescriptor, 1)
        if let errorFile {
            posix_spawn_file_actions_addopen(&actions, 2, errorFile, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        } else {
            posix_spawn_file_actions_adddup2(&actions, err.fileHandleForWriting.fileDescriptor, 2)
        }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)

        var argv = ([executable] + arguments).map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var child: pid_t = 0
        let code = posix_spawn(&child, executable, &actions, &attributes, &argv, &envp)
        guard code == 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        pid = child
        input = stdin?.fileHandleForWriting
        try? stdin?.fileHandleForReading.close()
        // Writing to a program that has just exited must not kill this app.
        if let input { _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) }
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()

        var output = Data(), errors = Data()
        let readers = DispatchGroup()
        DispatchQueue.global().async(group: readers) {
            if let onLine {
                var buffer = Data()
                while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(of: 10) {
                        let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
                        buffer.removeSubrange(buffer.startIndex...end)
                        DispatchQueue.main.async { onLine(line) }
                    }
                }
            } else {
                output = out.fileHandleForReading.readDataToEndOfFile()
            }
        }
        DispatchQueue.global().async(group: readers) {
            errors = err.fileHandleForReading.readDataToEndOfFile()
        }
        Thread.detachNewThread { [self] in
            // The unreaped leader keeps the group id from being reused while the group is killed.
            var info = siginfo_t()
            while waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
            var status: Int32 = 0
            lock.withLock {
                killpg(child, SIGKILL)
                while waitpid(child, &status, 0) == -1 && errno == EINTR {}
                running = false
            }
            readers.wait()
            let signal = status & 0x7f
            let result = Result(status: signal == 0 ? (status >> 8) & 0xff : 128 + signal,
                                output: output, errors: errors)
            DispatchQueue.main.async { onExit(result) }
        }
    }

    public func send(_ line: String) {
        try? input?.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Sends a signal to the program itself, not to its children.
    public func signal(_ number: Int32) {
        lock.withLock { if running { _ = Darwin.kill(pid, number) } }
    }

    /// Kills the whole group at once.
    public func kill() {
        lock.withLock { if running { killpg(pid, SIGKILL) } }
    }

    /// Asks the program to stop and clean up; kills the group if it takes too long.
    public func terminate(grace: TimeInterval = 8) {
        lock.withLock { if running { _ = Darwin.kill(pid, SIGTERM) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { self.kill() }
    }

    public static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }()
}

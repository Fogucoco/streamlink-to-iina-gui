import Foundation

/// Finds the programs that the user installs. A GUI app gets a nearly empty PATH.
public struct ToolFinder {
    public var binDirs = ["/opt/homebrew/bin", "/usr/local/bin"]
    public var appDirs = ["/Applications", NSHomeDirectory() + "/Applications"]
    /// Interpreters outside `binDirs`. /usr/bin/python3 is never used: without the Command Line Tools
    /// it is a stub that opens an install dialog.
    public var extraPythons = [
        "/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
        "/Library/Developer/CommandLineTools/usr/bin/python3",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/python3",
    ]

    public init() {
        // Set by scripts/simulate.sh, which brings its own streamlink.
        if let folder = ProcessInfo.processInfo.environment["STREAMLINK_TO_IINA_BIN"] { binDirs = [folder] }
    }

    private func executable(_ path: String) -> String? {
        FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    private func inBin(_ name: String) -> String? {
        binDirs.lazy.compactMap { executable("\($0)/\(name)") }.first
    }

    public func streamlink() -> String? { inBin("streamlink") }
    public func ffmpeg() -> String? { inBin("ffmpeg") }
    public func iinaCLI() -> String? {
        appDirs.lazy.compactMap { executable("\($0)/IINA.app/Contents/MacOS/iina-cli") }.first
    }

    public func python(streamlink: String?) -> String? {
        if let streamlink, let path = shebangPython(of: streamlink) { return path }
        return inBin("python3") ?? extraPythons.lazy.compactMap(executable).first
    }

    /// The interpreter in the first line of the streamlink script.
    func shebangPython(of script: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: script) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1024),
              let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).first,
              line.hasPrefix("#!") else { return nil }
        let words = line.dropFirst(2).split(separator: " ").map(String.init)
        guard let path = words.first, (path as NSString).lastPathComponent.hasPrefix("python"),
              !path.hasPrefix("/usr/bin/") else { return nil }
        return executable(path)
    }

    /// All programs needed for playback, or the first one that is missing.
    public func all() -> Result<Tools, Failure> {
        guard let streamlink = streamlink() else { return .failure(.streamlinkMissing) }
        guard let iina = iinaCLI() else { return .failure(.iinaMissing) }
        guard let ffmpeg = ffmpeg() else { return .failure(.ffmpegMissing) }
        guard let python = python(streamlink: streamlink) else { return .failure(.pythonMissing) }
        return .success(Tools(streamlink: streamlink, ffmpeg: ffmpeg, python: python, iinaCLI: iina))
    }
}

/// A program that the user has to install.
public enum Dependency: String, CaseIterable {
    case iina, streamlink, ffmpeg, python

    public var name: String {
        switch self {
        case .iina: return "IINA"
        case .python: return "Python"
        default: return rawValue
        }
    }

    /// One Homebrew command for everything in `missing`. nil if nothing is.
    public static func installCommand(for missing: Set<Dependency>) -> String? {
        let formulas = allCases.filter { $0 != .iina && missing.contains($0) }.map(\.rawValue)
        var commands: [String] = []
        if !formulas.isEmpty { commands.append("brew install " + formulas.joined(separator: " ")) }
        if missing.contains(.iina) { commands.append("brew install --cask iina") }
        return commands.isEmpty ? nil : commands.joined(separator: " && ")
    }
}

extension ToolFinder {
    public func missing() -> Set<Dependency> {
        let streamlink = streamlink()
        var missing: Set<Dependency> = []
        if iinaCLI() == nil { missing.insert(.iina) }
        if streamlink == nil { missing.insert(.streamlink) }
        if ffmpeg() == nil { missing.insert(.ffmpeg) }
        // Homebrew installs Python together with streamlink, so it isn't worth a word before that.
        if streamlink != nil, python(streamlink: streamlink) == nil { missing.insert(.python) }
        return missing
    }

    public func hasHomebrew() -> Bool { inBin("brew") != nil }
}

public struct Tools: Equatable {
    public let streamlink, ffmpeg, python, iinaCLI: String

    public init(streamlink: String, ffmpeg: String, python: String, iinaCLI: String) {
        self.streamlink = streamlink
        self.ffmpeg = ffmpeg
        self.python = python
        self.iinaCLI = iinaCLI
    }
}

/// Checks whether iina-stream-chat is installed in IINA.
public enum ChatPlugin {
    public static let identifier = "app.iina-stream-chat"
    public static let page = URL(string: "https://github.com/Fogucoco/iina-stream-chat")!
    public static let defaultFolder = NSHomeDirectory()
        + "/Library/Application Support/com.colliderli.iina/plugins"

    public static func isInstalled(in folder: String = defaultFolder) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.contains { name in
            guard name.hasSuffix(".iinaplugin") || name.hasSuffix(".iinaplugin-dev"),
                  let data = FileManager.default.contents(atPath: "\(folder)/\(name)/Info.json"),
                  let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return info["identifier"] as? String == identifier
        }
    }
}

/// What the user has set up in IINA.
public enum IINASettings {
    /// IINA shows a video in physical pixels, so 1080p is small on a Retina display. Asks for a window as
    /// high as 70% of the screen, unless the user has chosen a size in IINA.
    public static func windowGeometry(defaults: UserDefaults? = UserDefaults(suiteName: "com.colliderli.iina")) -> String? {
        let hasOwnGeometry = defaults?.string(forKey: "initialWindowSizePosition")?.isEmpty == false
        let hasOwnSize = (defaults?.object(forKey: "resizeWindowOption") as? Int).map { $0 != 2 } ?? false
        return hasOwnGeometry || hasOwnSize ? nil : "x70%"
    }
}

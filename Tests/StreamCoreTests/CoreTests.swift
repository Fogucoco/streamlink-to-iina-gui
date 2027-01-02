import XCTest
@testable import StreamCore

final class QualityTests: XCTestCase {
    func q(_ names: String...) -> [Quality] { Qualities.sorted(names) }
    func pick(_ last: String?, _ names: String...) -> String? {
        Qualities.preselected(from: Qualities.sorted(names), last: last)?.name
    }

    func testSortsAndFilters() {
        XCTAssertEqual(q("audio_only", "360p", "best", "worst", "1080p60", "720p", "720p60", "720p60_alt", "480p_alt2",
                         "source", "best-unfiltered", "worst-unfiltered", "1440p60").map(\.name),
                       ["1440p60", "1080p60", "720p60", "720p", "360p", "source", "audio_only"])
    }

    func testPreselection() {
        XCTAssertEqual(pick(nil, "720p60", "1080p60", "480p"), "1080p60")
        XCTAssertEqual(pick("480p", "720p60", "1080p60", "480p"), "480p")
        XCTAssertEqual(pick("1080p60", "720p60", "480p", "360p", "audio_only"), "720p60")
        XCTAssertEqual(pick("360p", "1080p60", "720p60", "audio_only"), "720p60")
        XCTAssertEqual(pick("720p60", "1080p60", "480p"), "480p")
        XCTAssertEqual(pick("720p60", "1080p60", "720p", "480p"), "720p")
        XCTAssertEqual(pick("720p", "1080p60", "720p60", "480p"), "720p60")
        XCTAssertEqual(pick("720p", "720p60", "720p30"), "720p60")
        XCTAssertEqual(pick("720p30", "1080p60", "720p60", "720p30"), "720p30", "picked in the list")
        XCTAssertEqual(pick("720p30", "1080p60", "720p60", "480p"), "720p60")
        XCTAssertEqual(pick("720p30", "1080p60", "720p", "480p"), "720p")
    }

    func testMissingQuality() {
        func pick(_ otherwise: MissingQuality, _ names: String...) -> String? {
            Qualities.preselected(from: Qualities.sorted(names), last: "720p60", otherwise: otherwise)?.name
        }
        XCTAssertEqual(pick(.lower, "1080p60", "900p60", "480p", "360p"), "480p")
        XCTAssertEqual(pick(.higher, "1080p60", "900p60", "480p", "360p"), "900p60")
        XCTAssertEqual(pick(.higher, "480p", "360p"), "480p", "all are lower: the highest")
        XCTAssertEqual(pick(.best, "1080p60", "480p"), "1080p60")
        XCTAssertEqual(pick(.best, "1080p60", "720p60"), "720p60")
    }

    func testTwoNamesOfOneQuality() {
        XCTAssertEqual(Qualities.preselected(from: Qualities.sorted(["1080p60", "160p30"]), last: "160p", otherwise: .best)?.name, "160p30")
        XCTAssertEqual(["1080p60", "720p30", "480p", "audio_only", "720p60_hevc"].map { Quality($0).parts.name }, ["1080p", "720p", "480p", "audio_only", "720p60_hevc"])
        XCTAssertEqual(["1080p60", "720p30", "480p", "audio_only"].map { Quality($0).parts.fps }, ["60 fps", nil, nil, nil])
        XCTAssertTrue(Quality("160p").isSame(as: Quality("160p30")))
        XCTAssertTrue(Quality("160p30").isSame(as: Quality("160p")))
        XCTAssertFalse(Quality("720p").isSame(as: Quality("720p60")))
        for name in Preferences.qualities where name.hasSuffix("p") {
            for otherwise in MissingQuality.allCases {
                for fps in ["60", "50", "30", ""] {
                    let available = Qualities.sorted(["4320p60", name + fps, "audio_only"])
                    XCTAssertEqual(Qualities.preselected(from: available, last: name, otherwise: otherwise)?.name, name + fps)
                    XCTAssertTrue(QualityRequest(name, otherwise: otherwise).streams.split(separator: ",").contains("\(name)\(fps)"))
                }
            }
        }
        XCTAssertFalse(Quality("audio_only").isSame(as: Quality("live")))
        XCTAssertEqual(["160p30", "160p", "720p60", "audio_only"].map { Quality($0).shortName }, ["160p", "160p", "720p60", "audio_only"])
    }

    /// Weighs qualities as streamlink does: most plugins add the frame rate to the height, the one for YouTube
    /// puts names with a frame rate into a group of their own.
    private func replacement(_ name: String, _ otherwise: MissingQuality, in streams: [String], isYouTube: Bool) -> String? {
        func weight(_ name: String) -> (Int, String) {
            let match = name.wholeMatch(of: #/(\d+)p(\d+)?/#)!
            let height = Int(match.1)!
            guard let fps = match.2.flatMap({ Int($0) }) else { return (height, "pixels") }
            return isYouTube ? (height + 1, "fps") : (height + fps, "pixels")
        }
        let request = QualityRequest(name, otherwise: otherwise), limits = request.options[1].split(separator: ",")
        let sorted = streams.sorted { weight($0) < weight($1) }
        let left = sorted.filter { stream in
            !limits.contains { limit in
                let (value, group) = weight(String(limit.dropFirst()))
                let (own, ownGroup) = weight(stream)
                return group == ownGroup && (limit.hasPrefix(">") ? own > value : own < value)
            }
        }
        for name in request.streams.split(separator: ",").map(String.init) {
            switch name {
            case "best": if let last = left.last { return last }
            case "worst": if let first = left.first { return first }
            case "best-unfiltered": return sorted.last
            case "worst-unfiltered": return sorted.first
            default: if streams.contains(name) { return name }
            }
        }
        return nil
    }

    func testReplacementsInStreamlink() {
        let odd = ["1080p", "720p", "540p", "360p"]
        XCTAssertEqual(replacement("480p", .lower, in: odd, isYouTube: false), "360p")
        XCTAssertEqual(replacement("480p", .higher, in: odd, isYouTube: false), "540p")
        XCTAssertEqual(replacement("720p", .lower, in: ["1080p60", "480p30", "160p30"], isYouTube: false), "480p30")
        XCTAssertEqual(replacement("720p", .higher, in: ["1440p60", "1080p60", "480p30"], isYouTube: false), "1080p60")
        XCTAssertEqual(replacement("160p", .lower, in: ["1080p60", "480p30"], isYouTube: false), "480p30", "nothing is lower")
        XCTAssertEqual(replacement("2160p", .higher, in: ["1080p60", "480p30"], isYouTube: false), "1080p60", "nothing is higher")
        let slow = ["144p", "240p", "360p", "480p", "720p", "1080p"], fast = ["480p", "720p60", "1080p60", "1440p60"]
        XCTAssertEqual(replacement("160p", .lower, in: slow, isYouTube: true), "144p")
        XCTAssertEqual(replacement("160p", .lower, in: ["144p"] + fast, isYouTube: true), "144p")
        XCTAssertEqual(replacement("2160p", .higher, in: fast, isYouTube: true), "1440p60")
        XCTAssertEqual(replacement("720p", .lower, in: fast, isYouTube: true), "720p60")
        XCTAssertEqual(replacement("360p", .higher, in: ["144p", "720p60", "1080p60"], isYouTube: true), "720p60")
    }

    func testRequests() {
        func check(_ name: String, _ otherwise: MissingQuality, _ streams: String, _ excluded: String? = nil,
                   line: UInt = #line) {
            let request = QualityRequest(name, otherwise: otherwise)
            XCTAssertEqual(request.streams, streams, line: line)
            XCTAssertEqual(request.options, excluded.map { ["--stream-sorting-excludes", $0] } ?? [], line: line)
        }
        let names = "720p60,720p50,720p48,720p,720p30,720p25,720p24"
        check("720p", .lower, names + ",best,worst-unfiltered", ">720p,>720p1")
        check("720p", .higher, names + ",worst,best-unfiltered", "<720p,<720p1")
        check("720p", .best, names + ",best")
        check("720p", .ask, names)
        check("audio_only", .lower, "audio_only,best")
        check("best", .higher, "best")
        XCTAssertEqual(QualityRequest("best", otherwise: .lower), .best)
    }

    func testPreselectionWithoutHeights() {
        XCTAssertEqual(pick("audio_only", "720p", "audio_only"), "audio_only")
        XCTAssertEqual(pick("audio_only", "720p", "480p"), "720p")
        XCTAssertEqual(pick("720p", "live"), "live")
        XCTAssertNil(pick("720p"))
    }
}

final class SettingsTests: XCTestCase {
    private var settings: Preferences!
    private let suite = "s2i-settings-test"

    override func setUp() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        settings = Preferences(UserDefaults(suiteName: suite)!)
    }
    override func tearDown() { UserDefaults.standard.removePersistentDomain(forName: suite) }

    private func pick(_ names: String...) -> String? { settings.preselected(from: Qualities.sorted(names))?.name }

    func testPickedFrameRateIsRemembered() {
        settings.picked("720p", preselected: "1080p60")
        XCTAssertEqual(pick("1080p60", "720p60", "720p", "480p"), "720p")
        XCTAssertEqual(pick("1080p60", "720p60", "720p30", "480p"), "720p30", "the same quality under its other name")
        XCTAssertEqual(pick("1080p60", "720p60", "480p"), "720p60")
        settings.fixedQuality = "720p"
        XCTAssertEqual(pick("1080p60", "720p60", "720p", "480p"), "720p60", "the settings mean any frame rate")
    }

    func testManualRemembersTheLastChoice() {
        XCTAssertNil(settings.fixedQuality)
        XCTAssertEqual(pick("1080p60", "720p60", "480p"), "1080p60")
        settings.picked("480p", preselected: "1080p60")
        XCTAssertEqual(pick("1080p60", "720p60", "480p"), "480p")
        settings.picked("360p", preselected: "360p")
        XCTAssertEqual(pick("1080p60", "480p", "360p"), "480p", "a preselected quality is not a choice")
    }

    func testFixedQuality() {
        settings.picked("480p", preselected: nil)
        settings.fixedQuality = "720p"
        XCTAssertEqual(pick("1080p60", "720p60", "480p"), "720p60")
        XCTAssertEqual(pick("1080p60", "720p", "480p"), "720p")
        XCTAssertEqual(pick("1080p60", "900p"), "900p", "all are higher: the lowest")
        settings.picked("1080p60", preselected: "720p60")
        XCTAssertEqual(pick("1080p60", "720p60", "480p"), "720p60", "another choice counts for one stream only")
        settings.fixedQuality = nil
        XCTAssertEqual(pick("1080p60", "720p60", "480p"), "480p", "the last choice is still there")
    }

    func testFixedBestAndAudio() {
        settings.picked("480p", preselected: nil)
        settings.fixedQuality = "best"
        XCTAssertEqual(pick("1080p60", "480p"), "1080p60")
        settings.fixedQuality = "audio_only"
        XCTAssertEqual(pick("1080p60", "audio_only"), "audio_only")
        XCTAssertEqual(pick("1080p60", "480p"), "1080p60")
    }

    func testRequestFollowsTheSettings() {
        settings.picked("480p", preselected: "1080p60")
        XCTAssertNil(settings.request, "manual: the list comes first")
        settings.fixedQuality = "480p"
        XCTAssertEqual(settings.request, QualityRequest("480p", otherwise: .lower))
        settings.fixedQuality = "1440p"
        settings.missingQuality = .ask
        XCTAssertEqual(settings.request, QualityRequest("1440p", otherwise: .ask))
        XCTAssertEqual(settings.request?.hasReplacement, false)
    }

    func testUnknownStoredQualityIsIgnored() {
        UserDefaults(suiteName: suite)!.set("9000p", forKey: "defaultQuality")
        XCTAssertNil(settings.fixedQuality)
    }

    func testReset() {
        let defaults = UserDefaults(suiteName: suite)!
        var favorites = Favorites(defaults)
        favorites.add(Favorite(channel: Channel(.twitch, "a")!))
        settings.picked("480p", preselected: nil)
        settings.fixedQuality = "720p"
        settings.missingQuality = .best
        settings.showsChatTip = false
        settings.reset()
        XCTAssertNil(settings.fixedQuality)
        XCTAssertNil(settings.lastQuality)
        XCTAssertEqual(settings.missingQuality, .lower)
        XCTAssertTrue(settings.showsChatTip)
        XCTAssertEqual(Favorites(defaults).all.count, 1, "the favorites stay")
    }

    func testChatTip() {
        XCTAssertTrue(settings.showsChatTip)
        settings.showsChatTip = false
        XCTAssertFalse(settings.showsChatTip)
    }
}

final class ReleaseNotesTests: XCTestCase {
    func testPoints() {
        let notes = "### Added\n\n- **Favorites** with [links](https://a.b)\n- Two\n  lines\n* `Three`\n\nText\n- Four\n- Five\n"
        XCTAssertEqual(ReleaseNotes.points(notes), ["Favorites with links", "Two lines", "Three", "Four"])
        XCTAssertEqual(ReleaseNotes.points("<ul><li>One &amp; <b>two</b></li>\n<li>Three</li></ul>"), ["One & two", "Three"])
        XCTAssertEqual(ReleaseNotes.points("No list"), [])
        XCTAssertEqual(ReleaseNotes.points(nil), [])
    }
}

final class LinkTests: XCTestCase {
    func testChannels() {
        let clean = [
            "https://www.twitch.tv/Some_Channel": "https://www.twitch.tv/some_channel",
            "https://twitch.tv/a/?referrer=raid,x#top": "https://www.twitch.tv/a",
            "http://m.twitch.tv/a": "https://www.twitch.tv/a",
            "https://www.twitch.tv/popout/a/chat?popout=": "https://www.twitch.tv/a",
            "https://player.twitch.tv/?channel=a&parent=b": "https://www.twitch.tv/a",
            "https://kick.com/some-one?x=1,2": "https://kick.com/some-one",
            "https://player.kick.com/a": "https://kick.com/a",
        ]
        for (url, expected) in clean {
            let link = StreamLink(url)
            XCTAssertEqual(link?.isLive, true, url)
            XCTAssertEqual(link?.chatURL, expected, url)
            XCTAssertEqual(link?.playbackURL, expected, url)
        }
    }

    func testNotLive() {
        for url in ["https://www.twitch.tv/videos/123", "https://www.twitch.tv/directory", "https://clips.twitch.tv/Abc",
                    "https://www.twitch.tv/a/clip/Abc", "https://www.twitch.tv/", "https://kick.com/a/videos/1-2",
                    "https://kick.com/browse", "https://nottwitch.tv/a", "https://www.youtube.com/watch?v=1"] {
            let link = StreamLink(url)
            XCTAssertEqual(link?.isLive, false, url)
            XCTAssertEqual(link?.playbackURL, url)
        }
        XCTAssertEqual(StreamLink("https://a.b/c?d=1,2")?.chatURL, "https://a.b/c?d=1%2C2")
    }

    func testOnlyWebLinks() {
        XCTAssertNotNil(StreamLink("  HTTPS://a.b/c \n"))
        for text in ["", "twitch.tv/a", "ftp://a.b", "file:///etc/hosts", "javascript:alert(1)", "https://", "https://a b", "--x"] {
            XCTAssertNil(StreamLink(text), text)
        }
    }
}

final class InputTests: XCTestCase {
    func testNames() {
        for (text, name) in ["Some_Name": "some_name", " a \n": "a", "@xqc": "xqc", "some-one": "some-one", "123": "123"] {
            XCTAssertEqual(ChannelInput(text), .name(name), text)
        }
    }

    func testLinks() {
        for (text, url) in ["https://kick.com/a": "https://kick.com/a", "kick.com/a": "https://kick.com/a",
                            "www.twitch.tv/A?x=1": "https://www.twitch.tv/a", "twitch.tv": "https://twitch.tv",
                            "example.com:8080/v": "https://example.com:8080/v"] {
            guard case .link(let link) = ChannelInput(text) else { XCTFail(text); continue }
            XCTAssertEqual(link.playbackURL, url)
        }
    }

    func testNonsense() {
        for text in ["", " ", "a b", "@", "--", "ftp://a.b", "javascript:alert(1)", "file:///etc/hosts", "a/b", "стример",
                     "https://", String(repeating: "a", count: 65)] {
            XCTAssertNil(ChannelInput(text), text)
        }
    }
}

final class FailureTests: XCTestCase {
    func parse(_ json: String, errors: String = "") -> Result<StreamInfo, Failure> {
        StreamInfo.parse(Data(json.utf8), errors: Data(errors.utf8))
    }

    func testStreamlinkErrors() {
        XCTAssertEqual(Failure(streamlinkError: "No plugin can handle URL: https://example.com"), .unsupportedSite)
        XCTAssertEqual(Failure(streamlinkError: "error: This plugin does not support protected videos, try yt-dlp instead"), .protectedVideo)
        XCTAssertEqual(Failure(streamlinkError: "error: No playable streams found on this URL: x"), .offline)
        XCTAssertEqual(Failure(streamlinkError: "error: The specified stream(s) '1p' could not be found.\n"), .qualityGone)
        XCTAssertEqual(Failure(streamlinkError: "Traceback\n[cli][error] Unable to open URL: x\n\n"), .streamlink("Unable to open URL: x"))
        XCTAssertEqual(Failure(reconnectError: "error: No playable streams found on this URL: x"), .streamEnded)
        XCTAssertEqual(Failure(reconnectError: "error: Unable to open URL"), .connectionLost)
    }

    func testLookupReplies() {
        XCTAssertEqual(parse(#"{"error": "No plugin can handle URL: x"}"#), .failure(.unsupportedSite))
        XCTAssertEqual(parse(#"{"streams": {}}"#), .failure(.offline))
        XCTAssertEqual(parse("", errors: "boom"), .failure(.streamlink("boom")))
        XCTAssertEqual(parse(#"{"metadata": {"author": " A ", "title": "B\nC"}, "streams": {"best": {}, "720p": {}, "1080p60": {}}}"#),
                       .success(StreamInfo(qualities: [Quality("1080p60"), Quality("720p")], title: "A – B C")))
        XCTAssertEqual(parse(#"{"metadata": {"author": null}, "streams": {"live": {}}}"#),
                       .success(StreamInfo(qualities: [Quality("live")], title: nil)))
    }

    func testEveryTextHasTwoLanguages() {
        let all: [Failure] = [.offline, .protectedVideo, .unsupportedSite, .qualityGone, .streamlink(""), .streamlinkMissing, .ffmpegMissing,
                              .pythonMissing, .iinaMissing, .iinaDidNotStart, .browserAccessDenied(browser: "Safari"),
                              .unsupportedBrowser(nil), .noLink(browser: "Safari"), .notWebLink, .notChannel, .channelNotFound("a"),
                              .channelNotLive(NameSearch(name: "a", twitch: ChannelInfo(channel: Channel(.twitch, "a")!, status: .offline), kick: nil)),
                              .streamEnded, .connectionLost]
        defer { Language.current = .en }
        for failure in all {
            Language.current = .en
            let en = failure.title + failure.message
            Language.current = .ru
            XCTAssertNotEqual(en, failure.title + failure.message)
        }
    }
}

class FolderTestCase: XCTestCase {
    var folder = ""
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.path + "/s2i-" + UUID().uuidString.prefix(8)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: folder) }

    @discardableResult
    func file(_ path: String, _ text: String, executable: Bool = false) throws -> String {
        let full = "\(folder)/\(path)"
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: full, atomically: true, encoding: .utf8)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: full) }
        return full
    }
}

final class FinderTests: FolderTestCase {
    func testPlugin() throws {
        XCTAssertFalse(ChatPlugin.isInstalled(in: folder + "/missing"))
        try file("a.iinaplugin/Info.json", #"{"identifier": "io.iina.ytdl"}"#)
        try file("b.iinaplugin/Info.json", "broken")
        try file("c.other/Info.json", #"{"identifier": "app.iina-stream-chat"}"#)
        XCTAssertFalse(ChatPlugin.isInstalled(in: folder))
        try FileManager.default.createSymbolicLink(atPath: folder + "/chat.iinaplugin-dev", withDestinationPath: folder + "/c.other")
        XCTAssertTrue(ChatPlugin.isInstalled(in: folder))
        try FileManager.default.removeItem(atPath: folder + "/chat.iinaplugin-dev")
        try file("d.iinaplugin/Info.json", #"{"identifier": "app.iina-stream-chat"}"#)
        XCTAssertTrue(ChatPlugin.isInstalled(in: folder))
    }

    func testInstallCommand() {
        XCTAssertEqual(Dependency.installCommand(for: [.ffmpeg, .iina, .streamlink]),
                       "brew install streamlink ffmpeg && brew install --cask iina")
        XCTAssertEqual(Dependency.installCommand(for: [.iina]), "brew install --cask iina")
        XCTAssertEqual(Dependency.installCommand(for: [.python]), "brew install python")
        XCTAssertNil(Dependency.installCommand(for: []))
    }

    func testTools() throws {
        var finder = ToolFinder()
        finder.binDirs = [folder + "/bin"]
        finder.appDirs = [folder + "/apps"]
        finder.extraPythons = []
        XCTAssertEqual(finder.all(), .failure(.streamlinkMissing))
        XCTAssertEqual(finder.missing(), [.iina, .streamlink, .ffmpeg], "Python comes with streamlink")
        let streamlink = try file("bin/streamlink", "#!/usr/bin/python3\n", executable: true)
        XCTAssertEqual(finder.all(), .failure(.iinaMissing))
        let iina = try file("apps/IINA.app/Contents/MacOS/iina-cli", "", executable: true)
        XCTAssertEqual(finder.all(), .failure(.ffmpegMissing))
        let ffmpeg = try file("bin/ffmpeg", "", executable: true)
        XCTAssertEqual(finder.all(), .failure(.pythonMissing), "the system stub must not be used")
        XCTAssertEqual(finder.missing(), [.python])
        let brew = try file("bin/python3", "", executable: true)
        XCTAssertEqual(finder.all(), .success(Tools(streamlink: streamlink, ffmpeg: ffmpeg, python: brew, iinaCLI: iina)))
        XCTAssertEqual(finder.missing(), [])
        let own = try file("venv/bin/python", "", executable: true)
        try file("bin/streamlink", "#!\(own) -I\nimport x\n", executable: true)
        XCTAssertEqual(finder.python(streamlink: streamlink), own)
        try file("bin/streamlink", "#!/usr/bin/env python3\n", executable: true)
        XCTAssertEqual(finder.python(streamlink: streamlink), brew)
    }
}

final class WaitPlanTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 0)
    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func testAutomaticChecks() {
        var plan = WaitPlan(start: start), now = start, checks = 0
        while plan.checkFinished(.offline, at: now.addingTimeInterval(2)) {
            checks += 1
            XCTAssertGreaterThanOrEqual(plan.nextCheck.timeIntervalSince(now), 15)
            now = plan.nextCheck
        }
        XCTAssertGreaterThanOrEqual(now, at(14 * 60))
        XCTAssertLessThan(checks, 40)
    }

    func testTryNowCannotBeAbused() {
        var plan = WaitPlan(start: start), checks = 0, now = start
        XCTAssertTrue(plan.checkFinished(.offline, at: now))
        XCTAssertFalse(plan.pressTryNow(at: at(4)))
        // Pressing all the time for ten minutes, every check taking one second.
        while now < at(600) {
            now = now.addingTimeInterval(0.5)
            if plan.pressTryNow(at: now) || now >= plan.nextCheck {
                checks += 1
                now = now.addingTimeInterval(1)
                XCTAssertTrue(plan.checkFinished(.offline, at: now))
            }
        }
        XCTAssertLessThan(checks, 50)
    }

    func testRateLimitBlocksTryNow() {
        var plan = WaitPlan(start: start)
        XCTAssertTrue(plan.checkFinished(.rateLimited, at: at(1)))
        XCTAssertFalse(plan.pressTryNow(at: at(100)))
        XCTAssertEqual(plan.nextCheck, at(121))
    }

    func testOutcomes() {
        XCTAssertEqual(WaitPlan.Outcome(.offline), .offline)
        XCTAssertEqual(WaitPlan.Outcome(.streamlink("Unable to open URL: x")), .connectionFailed)
        XCTAssertEqual(WaitPlan.Outcome(.streamlink("429 Client Error: Too Many Requests")), .rateLimited)
        XCTAssertNil(WaitPlan.Outcome(.unsupportedSite))
    }
}

final class HandoverTests: XCTestCase {
    private enum Front { case app, player, other }

    /// Plays a timeline of (from second, who is active, whether IINA has a window) in steps of 50 ms.
    private func run(_ timeline: [(Double, Front, Bool)]) -> (requests: [Double], outcome: HandoverPlan.Outcome?, end: Double) {
        let start = Date(timeIntervalSince1970: 0)
        var plan = HandoverPlan(start: start), requests: [Double] = []
        for tick in 0...200 {
            let now = Double(tick) * 0.05
            let (_, front, window) = timeline.last { $0.0 <= now + 0.001 }!
            let screen = HandoverPlan.Screen(appIsActive: front == .app, playerIsActive: front == .player, playerHasWindow: window)
            switch plan.next(screen, at: start.addingTimeInterval(now)) {
            case .wait: continue
            case .activate: requests.append(now)
            case .finish(let outcome): return (requests, outcome, now)
            }
        }
        return (requests, nil, 10)
    }

    func testWaitsForTheWindow() {
        let result = run([(0, .app, false), (0.6, .app, true), (0.7, .player, true)])
        XCTAssertEqual(result.requests.count, 1)
        XCTAssertEqual(result.requests[0], 0.6, accuracy: 0.01)
        XCTAssertEqual(result.outcome, .inFront)
        XCTAssertEqual(result.end, 1.0, accuracy: 0.06)
    }

    /// The bug: IINA was active without a window, and this app's window closed at once.
    func testAnActivePlayerWithoutWindowIsNotEnough() {
        let result = run([(0, .player, false), (1, .player, true)])
        XCTAssertEqual(result.requests, [])
        XCTAssertEqual(result.outcome, .inFront)
        XCTAssertGreaterThan(result.end, 1.2)
    }

    func testAsksAgainIfIINALosesTheFocus() {
        let result = run([(0, .app, true), (0.1, .player, true), (0.2, .app, true), (0.8, .player, true)])
        XCTAssertEqual(result.requests.count, 2)
        XCTAssertEqual(result.outcome, .inFront)
    }

    func testDoesNotInterruptAnotherApp() {
        let result = run([(0, .app, false), (0.4, .other, false), (0.9, .other, true)])
        XCTAssertEqual(result.requests, [])
        XCTAssertEqual(result.outcome, .userMovedOn)
        XCTAssertLessThan(result.end, 1.1)
    }

    func testAShortGapWhileSwitchingIsNotAnotherApp() {
        XCTAssertEqual(run([(0, .app, true), (0.1, .other, true), (0.3, .player, true)]).outcome, .inFront)
    }

    func testDoesNotWaitForever() {
        let result = run([(0, .app, false)])
        XCTAssertEqual(result.requests.first ?? 0, 3, accuracy: 0.06)
        XCTAssertEqual(result.outcome, .timedOut)
        XCTAssertEqual(result.end, 5, accuracy: 0.06)
    }
}

final class IINASettingsTests: XCTestCase {
    func testOwnWindowSizeWins() throws {
        let name = "s2i-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(IINASettings.windowGeometry(defaults: defaults), "x70%")
        defaults.set("", forKey: "initialWindowSizePosition")
        defaults.set(2, forKey: "resizeWindowOption")
        XCTAssertEqual(IINASettings.windowGeometry(defaults: defaults), "x70%")
        defaults.set(4, forKey: "resizeWindowOption")
        XCTAssertNil(IINASettings.windowGeometry(defaults: defaults))
        defaults.set(2, forKey: "resizeWindowOption")
        defaults.set("50%", forKey: "initialWindowSizePosition")
        XCTAssertNil(IINASettings.windowGeometry(defaults: defaults))
    }
}

final class LogTests: FolderTestCase {
    func testAppLogIsLimited() {
        let logs = LogStore(folder: folder, maxBytes: 1000)
        for _ in 0..<200 { logs.write(String(repeating: "x", count: 80)) }
        for name in ["app.log", "app.log.1"] {
            let size = (try? FileManager.default.attributesOfItem(atPath: "\(folder)/\(name)"))?[.size] as? Int
            XCTAssertLessThan(size ?? .max, 1200)
        }
    }

    func testOldSessionsAreRemovedExceptActive() throws {
        let logs = LogStore(folder: folder, keptSessions: 3)
        var ids: [String] = []
        for n in 0..<6 {
            let files = logs.newSession(active: Set(ids.prefix(1)), date: Date(timeIntervalSince1970: Double(n) * 60))
            ids.append(files.id)
            for path in [files.player, files.mpv] { try "x".write(toFile: path, atomically: true, encoding: .utf8) }
        }
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: folder))
        XCTAssertEqual(left, Set(([ids[0]] + ids.suffix(3)).flatMap { ["player-\($0).log", "mpv-\($0).log"] }))
    }
}

final class ProcessTests: FolderTestCase {
    func isAlive(_ pid: Int32) -> Bool { Darwin.kill(pid, 0) == 0 }

    func testCollectsOutput() throws {
        let done = expectation(description: "exit")
        // More than a pipe holds, on both streams.
        _ = try ChildProcess("/bin/sh", ["-c", "head -c 300000 /dev/zero; head -c 300000 /dev/zero >&2; exit 3"]) {
            XCTAssertEqual($0.status, 3)
            XCTAssertEqual($0.output.count, 300000)
            XCTAssertEqual($0.errors.count, 300000)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testKillStopsChildrenToo() throws {
        let started = expectation(description: "child"), done = expectation(description: "exit")
        var grandchild: Int32 = 0
        let process = try ChildProcess("/bin/sh", ["-c", "sleep 60 & echo $!; wait"], onLine: {
            grandchild = Int32($0) ?? 0
            started.fulfill()
        }, onExit: { _ in done.fulfill() })
        wait(for: [started], timeout: 5)
        XCTAssertTrue(isAlive(grandchild))
        process.kill()
        wait(for: [done], timeout: 5)
        usleep(200_000)
        XCTAssertFalse(isAlive(grandchild))
    }

    func testLeftoversDieWithTheLeader() throws {
        let done = expectation(description: "exit")
        var grandchild: Int32 = 0
        _ = try ChildProcess("/bin/sh", ["-c", "sleep 60 & echo $!"], onLine: { grandchild = Int32($0) ?? 0 },
                             onExit: { _ in done.fulfill() })
        wait(for: [done], timeout: 5)
        usleep(200_000)
        XCTAssertGreaterThan(grandchild, 0)
        XCTAssertFalse(isAlive(grandchild))
    }

    func testSend() throws {
        let done = expectation(description: "exit")
        let process = try ChildProcess("/bin/sh", ["-c", "read x; echo got $x"], hasInput: true) {
            XCTAssertEqual(String(decoding: $0.output, as: UTF8.self), "got resume\n")
            done.fulfill()
        }
        process.send("resume")
        wait(for: [done], timeout: 5)
        process.send("to nobody")   // must not crash
    }

    func testMissingProgram() {
        XCTAssertThrowsError(try ChildProcess("/nonexistent", []) { _ in })
    }

    func testSessionEvents() throws {
        func run(_ body: String) throws -> [PlayerSession.Event] {
            let script = try file("script", body)
            let done = expectation(description: "finished")
            var events: [PlayerSession.Event] = []
            let session = try PlayerSession(
                link: StreamLink("https://kick.com/a")!, quality: QualityRequest("720p60", otherwise: .lower), title: "t",
                tools: Tools(streamlink: "s", ffmpeg: "f", python: "/bin/sh", iinaCLI: "i"), script: script,
                files: LogStore(folder: folder).newSession()) {
                    events.append($0)
                    if $0 == .finished { done.fulfill() }
                }
            wait(for: [done], timeout: 5)
            withExtendedLifetime(session) {}
            return events
        }
        // /bin/sh -I is ignoreeof, so a shell script can stand in for the Python one.
        XCTAssertEqual(try run(#"echo '{"event":"failed","source":"stream","error":"error: No playable streams found on x"}'"#),
                       [.failed(.offline), .finished])
        XCTAssertEqual(try run(#"echo '{"event":"quality","name":"160p30"}'; echo '{"event":"ready"}'; echo '{"event":"started"}'; echo '{"event":"ended","error":""}'; echo '{"event":"closed"}'"#),
                       [.quality("160p30"), .ready, .started, .ended(.connectionLost), .finished])
        XCTAssertEqual(try run(#"echo '{"event":"started"}'; echo '{"event":"opened","pid":42}'"#),
                       [.started, .opened(pid: 42), .finished])
        XCTAssertEqual(try run(#"echo '{"event":"started"}'; echo '{"event":"trouble","phase":"no_data"}'; "#
                               + #"echo '{"event":"trouble","phase":"connecting","attempt":2,"total":8}'; "#
                               + #"echo '{"event":"trouble","phase":"retry","attempt":3,"total":8,"seconds":4.5}'; echo '{"event":"moving"}'"#),
                       [.started, .trouble(.noData), .trouble(.connecting(attempt: 2, total: 8)),
                        .trouble(.retry(attempt: 3, total: 8, seconds: 4.5)), .moving, .finished])
        let crashed = try run("exit 4")
        XCTAssertEqual(crashed.count, 2)
        guard case .failed(.unexpected) = crashed.first else { return XCTFail("\(crashed)") }
    }
}

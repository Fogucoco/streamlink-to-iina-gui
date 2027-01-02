import AppKit
import StreamCore
import SwiftUI

/// Pictures for the build and for checking the interface without opening it.
@MainActor
enum Drawing {
    static func writeIconset(to folder: String) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let suffix = scale == 1 ? "" : "@2x"
                try png(pixels: base * scale, draw: drawIcon).write(to: URL(fileURLWithPath: "\(folder)/icon_\(base)x\(base)\(suffix).png"))
            }
        }
    }

    private static func png(pixels: Int, draw: (CGFloat) -> Void) throws -> Data {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(CGFloat(pixels))
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    /// A play triangle with a stream of three lines, on one solid color.
    private static func drawIcon(_ s: CGFloat) {
        let body = NSRect(x: s * 0.09, y: s * 0.09, width: s * 0.82, height: s * 0.82)
        NSColor(srgbRed: 0x0F / 255, green: 0x8B / 255, blue: 0x8D / 255, alpha: 1).setFill()
        NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225).fill()
        NSColor.white.setFill()
        let triangle = NSBezierPath()
        triangle.move(to: NSPoint(x: s * 0.48, y: s * 0.31))
        triangle.line(to: NSPoint(x: s * 0.48, y: s * 0.69))
        triangle.line(to: NSPoint(x: s * 0.78, y: s * 0.50))
        triangle.close()
        triangle.fill()
        for (y, x) in [(0.62, 0.30), (0.50, 0.22), (0.38, 0.30)] {
            NSBezierPath(roundedRect: NSRect(x: s * x, y: s * (y - 0.03), width: s * (0.42 - x), height: s * 0.06),
                         xRadius: s * 0.03, yRadius: s * 0.03).fill()
        }
    }

    static func writeInterface(to folder: String) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let qualities = ["1080p60", "720p60", "480p", "360p", "160p", "audio_only", "best", "worst"]
        let longTitle = "some_channel – A stream title that is so long that it needs a second line in the window"
        // Its own storage, so that the user's settings stay as they are.
        let suite = "app.streamlink-to-iina.pictures"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        for (language, isDark) in [(Language.en, false), (.ru, false), (.en, true)] {
            Language.current = language
            NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            let suffix = "\(language)" + (isDark ? "-dark" : "")
            UserDefaults.standard.removePersistentDomain(forName: suite)
            let empty = FavoritesModel(favorites: Favorites(UserDefaults(suiteName: suite)!), launches: Launches(UserDefaults(suiteName: suite)!))
            let favorites = FavoritesModel(favorites: Favorites(UserDefaults(suiteName: suite)!), launches: Launches(UserDefaults(suiteName: suite)!))
            favorites.preview(sampleChannels, at: sampleTime)
            for (name, model, field, tip, leaving) in [
                ("input", empty, "", false, false), ("input-tip", empty, "", true, false), ("favorites", favorites, nil, false, false),
                ("favorites-tip", favorites, nil, true, false), ("favorites-field", favorites, "some_channel", true, false),
                ("favorites-leaving", favorites, nil, true, true),
            ] as [(String, FavoritesModel, String?, Bool, Bool)] {
                let stream = StreamModel(typed: true, favorites: model)
                stream.preview(.input, tip: tip, leaving: leaving, field: field)
                try save(StreamView(model: stream, close: {}), to: "\(folder)/\(name)-\(suffix).png")
            }
            for (name, setUp) in [
                ("loading", { $0.preview(.lookingUp, title: "some_channel", tip: true) }),
                ("choosing", { $0.preview(.choosing, title: "some_channel – A long stream title", qualities: qualities, tip: true) }),
                ("choosing-leaving", { $0.preview(.choosing, title: "some_channel", qualities: qualities, tip: true, leaving: true) }),
                ("loading-long", { $0.preview(.lookingUp, title: longTitle) }),
                ("choosing-long", { $0.preview(.choosing, title: longTitle, qualities: qualities) }),
                ("choosing-short", { $0.preview(.choosing, title: "some_channel", qualities: qualities) }),
                ("choosing-favorite", { $0.preview(.choosing, title: longTitle, qualities: qualities, link: "https://www.twitch.tv/north_fox") }),
                ("choosing-channel", { $0.preview(.choosing, title: "other", qualities: qualities, link: "https://kick.com/other") }),
                ("starting", { $0.preview(.starting, title: "some_channel") }),
                ("starting-fixed", { $0.preview(.starting, title: longTitle, link: "https://www.twitch.tv/north_fox", quality: "1080p") }),
                ("starting-found", { $0.preview(.starting, title: "some_channel", quality: "720p", found: "720p60") }),
                ("starting-other", { $0.preview(.starting, title: "some_channel", quality: "160p", found: "1080p60") }),
                ("starting-picked", { $0.preview(.starting, title: "some_channel", quality: "480p30", picked: true) }),
            ] as [(String, (StreamModel) -> Void)] {
                let model = StreamModel(typed: false, favorites: favorites)     // as from the Services menu
                setUp(model)
                try save(StreamView(model: model, close: {}), to: "\(folder)/\(name)-\(suffix).png")
            }
            for (name, quality) in [("settings", nil), ("settings-fixed", "720p")] as [(String, String?)] {
                let settings = Preferences(UserDefaults(suiteName: suite)!)
                settings.fixedQuality = quality
                try save(SettingsView(model: SettingsModel(settings: settings, offersUpdates: true, setUpdates: { _ in }), version: "1.2.3"),
                         to: "\(folder)/\(name)-\(suffix).png")
            }
            for (name, showsSteps) in [("plugin", false), ("plugin-steps", true)] {
                try save(PluginCard(showsSteps: showsSteps), to: "\(folder)/\(name)-\(suffix).png")
            }
            for (name, channel, isReady, progress) in [
                ("update", nil, false, nil), ("update-loading", "north_fox", false, nil), ("update-ready", "north_fox", true, nil),
                ("update-progress", "north_fox", true, 0.4),
            ] as [(String, String?, Bool, Double?)] {
                let model = UpdateModel(version: "1.2.0", current: "1.1.0",
                                        points: ["Favorite channels with their status", "Open a stream by the channel's name"],
                                        canUpdateNow: true)
                model.stream = channel.map { ($0, isReady) }
                model.progress = progress
                try save(UpdateView(model: model), to: "\(folder)/\(name)-\(suffix).png")
            }
            for (name, missing) in [("missing", [.iina, .ffmpeg]), ("missing-all", [.iina, .streamlink, .ffmpeg]),
                                    ("missing-python", [.python]), ("missing-none", [])] as [(String, Set<Dependency>)] {
                let model = DependencyModel(missing: missing, hasHomebrew: name != "missing-all")
                try save(DependencyView(model: model, proceed: {}), to: "\(folder)/\(name)-\(suffix).png")
            }
            for (name, failure) in sampleFailures {
                try save(Dialog.makeAlert(failure), to: "\(folder)/error-\(name)-\(suffix).png")
            }
            for (name, failure) in [("ended", .streamEnded), ("lost", .connectionLost)] as [(String, Failure)] {
                try save(Dialog.makeAlert(failure, context: "some_channel", offersWaiting: true), to: "\(folder)/\(name)-\(suffix).png")
            }
            let twitch = sampleChannels[0], kick = ChannelInfo(channel: sampleChannels[3].channel, name: "north_fox", status: sampleChannels[1].status)
            let silent = ChannelInfo(channel: kick.channel, status: .unknown)
            for (name, choice) in [
                ("favorite", .favorite("north_fox", [twitch, kick])), ("open", .open("north_fox", [twitch, kick])),
                ("favorite-silent", .favoriteBlindly("north_fox", [twitch, silent], silent: [silent])),
                ("open-silent", .openBlindly("north_fox", [twitch, silent], silent: [silent])),
            ] as [(String, ChannelChoice)] {
                try save(choice.makeAlert(), to: "\(folder)/choice-\(name)-\(suffix).png")
            }
            try save(SettingsWindowController.makeResetAlert(), to: "\(folder)/reset-\(suffix).png")
            for (name, trouble) in [
                ("trouble-nodata", .noData), ("trouble-connecting", .connecting(attempt: 3, total: 8)),
                ("trouble-retry", .retry(attempt: 4, total: 8, seconds: 10)),
            ] as [(String, PlayerSession.Trouble)] {
                let model = TroubleModel(title: "some_channel")
                model.update(trouble)
                try save(TroubleView(model: model, close: {}), to: "\(folder)/\(name)-\(suffix).png")
                model.stop()
            }
            for (name, phase, seconds, canTry) in [
                ("wait-checking", .checking, 0, false), ("wait-paused", .paused(.offline), 12, true),
                ("wait-limited", .paused(.rateLimited), 118, false), ("wait-gaveup", .gaveUp, 0, false),
            ] as [(String, WaitModel.Phase, Int, Bool)] {
                let model = WaitModel(link: StreamLink("https://www.twitch.tv/some_channel")!, title: "some_channel")
                model.preview(phase, secondsLeft: seconds, canTryNow: canTry)
                try save(WaitView(model: model, close: {}), to: "\(folder)/\(name)-\(suffix).png")
            }
        }
    }

    private static let sampleFailures: [(String, Failure)] = [
        ("offline", .offline), ("protected", .protectedVideo), ("site", .unsupportedSite), ("quality", .qualityGone),
        ("streamlink", .streamlink("Unable to open URL: https://example.com (Read timed out)")), ("iina", .iinaDidNotStart),
        ("access", .browserAccessDenied(browser: "Safari")), ("browser", .unsupportedBrowser("Firefox")), ("no-link", .noLink(browser: "Safari")),
        ("not-link", .notWebLink), ("not-channel", .notChannel), ("not-found", .channelNotFound("north_fox")),
        ("not-live", .channelNotLive(NameSearch(name: "north_fox", twitch: ChannelInfo(channel: Channel(.twitch, "north_fox")!, status: .offline),
                                                kick: ChannelInfo(channel: Channel(.kick, "north_fox")!, status: .missing)))),
        ("unexpected", .unexpected("The player script stopped (code 1).")),
    ]

    private static let sampleTime = Date(timeIntervalSince1970: 1_800_000_000)
    private static var sampleChannels: [ChannelInfo] {
        func live(_ viewers: Int?, _ minutes: Double, _ game: String, _ title: String) -> ChannelInfo.Status {
            .live(.init(viewers: viewers, start: sampleTime.addingTimeInterval(-minutes * 60), game: game, title: title))
        }
        return ([
            (.twitch, "north_fox", live(12480, 192, "Hollow Knight", "Blind run, day three")),
            (.kick, "lunar-kit", live(3905, 47, "Just Chatting", "A title that is much too long for one line of the list")),
            (.kick, "slow-comet", live(nil, 65, "Escape From Tarkov", "One more raid")),
            (.kick, "north_fox", .offline), (.twitch, "silent_owl", .unknown), (.twitch, "loud_badger", .banned(permanently: false)),
            (.twitch, "old_raven", .banned(permanently: true)), (.kick, "gone_channel", .missing),
        ] as [(Channel.Platform, String, ChannelInfo.Status)]).compactMap { platform, name, status in
            Channel(platform, name).map { ChannelInfo(channel: $0, name: name, status: status) }
        }
    }

    private static func save(_ content: some View, to path: String) throws {
        let view = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.setContentSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try write(view, to: path)
    }

    private static func save(_ alert: NSAlert, to path: String) throws {
        alert.layout()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard let view = alert.window.contentView else { return }
        try write(view, to: path)
    }

    private static func write(_ view: NSView, to path: String) throws {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

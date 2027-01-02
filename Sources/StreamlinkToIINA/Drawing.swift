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
        for language in [Language.en, .ru] {
            Language.current = language
            for (name, setUp) in [
                ("input", { $0.preview(.input) }),
                ("loading", { $0.preview(.lookingUp, title: "some_channel", tip: true) }),
                ("choosing", { $0.preview(.choosing, title: "some_channel – A long stream title", qualities: qualities, tip: true) }),
                ("loading-long", { $0.preview(.lookingUp, title: longTitle) }),
                ("choosing-long", { $0.preview(.choosing, title: longTitle, qualities: qualities) }),
                ("choosing-short", { $0.preview(.choosing, title: "some_channel", qualities: qualities) }),
                ("tip", { $0.preview(.choosing, title: "some_channel", qualities: qualities, tip: true, expanded: true) }),
                ("starting", { $0.preview(.starting, title: "some_channel") }),
            ] as [(String, (StreamModel) -> Void)] {
                let model = StreamModel(typed: true)
                setUp(model)
                try save(StreamView(model: model, close: {}), to: "\(folder)/\(name)-\(language).png")
            }
            for (name, quality) in [("settings", nil), ("settings-fixed", "720p60")] as [(String, String?)] {
                // Its own storage, so that the user's settings stay as they are.
                let suite = "app.streamlink-to-iina.pictures"
                defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
                let settings = Preferences(UserDefaults(suiteName: suite)!)
                settings.fixedQuality = quality
                try save(SettingsView(model: SettingsModel(settings: settings, updatesAutomatically: true, setUpdates: { _ in })),
                         to: "\(folder)/\(name)-\(language).png")
            }
            for (name, trouble) in [
                ("trouble-nodata", .noData), ("trouble-connecting", .connecting(attempt: 3, total: 8)),
                ("trouble-retry", .retry(attempt: 4, total: 8, seconds: 10)),
            ] as [(String, PlayerSession.Trouble)] {
                let model = TroubleModel(title: "some_channel")
                model.update(trouble)
                try save(TroubleView(model: model, close: {}), to: "\(folder)/\(name)-\(language).png")
                model.stop()
            }
            for (name, phase, seconds, canTry) in [
                ("wait-checking", .checking, 0, false), ("wait-paused", .paused(.offline), 12, true),
                ("wait-limited", .paused(.rateLimited), 118, false), ("wait-gaveup", .gaveUp, 0, false),
            ] as [(String, WaitModel.Phase, Int, Bool)] {
                let model = WaitModel(link: StreamLink("https://www.twitch.tv/some_channel")!, title: "some_channel")
                model.preview(phase, secondsLeft: seconds, canTryNow: canTry)
                try save(WaitView(model: model, close: {}), to: "\(folder)/\(name)-\(language).png")
            }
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
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

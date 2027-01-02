import AppKit
import StreamCore
import SwiftUI

/// The pictures in the README: real windows with their title bar, filled with invented channels.
extension Drawing {
    static func writeScreenshots(to folder: String) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let pictures = FileManager.default.temporaryDirectory.appendingPathComponent("streamlink-to-iina-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pictures) }
        // Its own storage, so that the user's settings stay as they are.
        let suite = "app.streamlink-to-iina.screenshots"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        Language.current = .en
        NSApp.appearance = NSAppearance(named: .aqua)

        let now = Date()
        let samples: [(Channel.Platform, String, String, NSColor, ChannelInfo.Live?)] = [
            (.twitch, "north_fox", "🦊", .systemIndigo, .init(viewers: 12480, start: now - 192 * 60, game: "Hollow Knight", title: "Blind run, day three")),
            (.kick, "lunar-kit", "🌙", .systemTeal, .init(viewers: 3905, start: now - 47 * 60, game: "Just Chatting", title: "Coffee and your questions")),
            (.twitch, "slow_comet", "☄️", .systemBrown, .init(viewers: 861, start: now - 65 * 60, game: "Stardew Valley", title: "One more day on the farm")),
            (.twitch, "silent_owl", "🦉", .systemGreen, nil),
            (.kick, "paper-whale", "🐳", .systemOrange, nil),
        ]
        let infos = try samples.compactMap { platform, name, emoji, color, live -> ChannelInfo? in
            let file = pictures.appendingPathComponent("\(name).png")
            let picture = try png(pixels: 160) { size in
                NSGradient(starting: color.blended(withFraction: 0.55, of: .white)!, ending: color)!
                    .draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -60)
                let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: size * 0.56)])
                text.draw(at: NSPoint(x: (size - text.size().width) / 2, y: (size - text.size().height) / 2))
            }
            // Drawing a window into a file leaves out the filter that takes the color from offline channels.
            let gray = NSBitmapImageRep(data: picture)?.converting(to: .genericGray, renderingIntent: .default)?.representation(using: .png, properties: [:])
            try (live == nil ? gray ?? picture : picture).write(to: file)
            return Channel(platform, name).map { ChannelInfo(channel: $0, name: name, avatar: file, status: live.map { .live($0) } ?? .offline) }
        }
        let storage = UserDefaults(suiteName: suite)!
        let favorites = FavoritesModel(favorites: Favorites(storage), launches: Launches(storage))
        favorites.preview(infos, at: now)
        let fox = infos[0].channel.url

        func stream(typed: Bool, _ setUp: (StreamModel) -> Void) -> StreamView {
            let model = StreamModel(typed: typed, favorites: favorites)
            setUp(model)
            return StreamView(model: model, close: {})
        }
        func save(_ view: some View, _ name: String, title: String = appName, style: NSWindow.StyleMask = [.titled, .closable]) throws {
            try screenshot(view, title: title, style: style).write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        try save(stream(typed: true) { $0.preview(.input) }, "favorites")
        try save(stream(typed: false) {
            $0.preview(.choosing, qualities: ["1080p60", "720p60", "480p", "360p", "160p", "audio_only"], link: fox)
        }, "choose-quality")
        try save(stream(typed: false) { $0.preview(.starting, link: fox, quality: "720p", found: "720p60") }, "starting")
        let link = StreamLink(fox)!, caption = favorites.caption(link, title: "")
        let trouble = TroubleModel(caption: caption)
        trouble.update(.retry(attempt: 4, total: 8, seconds: 10))
        try save(TroubleView(model: trouble, close: {}), "reconnecting")
        trouble.stop()
        let wait = WaitModel(link: link, caption: caption, failure: .streamEnded)
        wait.preview(.paused(.offline), secondsLeft: 12, canTryNow: true, since: now - 260)
        try save(WaitView(model: wait, close: {}), "wait-for-stream", style: [.titled, .closable, .miniaturizable])
        let settings = Preferences(storage)
        settings.fixedQuality = "720p"
        try save(SettingsView(model: SettingsModel(settings: settings, offersUpdates: true, setUpdates: { _ in }), version: "1.1.0"),
                 "settings", title: tr("Settings", "Настройки"))
    }

    /// Looks like the active window without being on the screen.
    private final class ActiveWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        // AppKit asks these when it draws the title bar and the controls.
        @objc(hasKeyAppearance) var drawsAsKey: Bool { true }
        @objc(hasMainAppearance) var drawsAsMain: Bool { true }
        override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
    }

    private static func screenshot(_ content: some View, title: String, style: NSWindow.StyleMask) throws -> Data {
        let window = ActiveWindow(contentRect: NSRect(x: -9000, y: -9000, width: 400, height: 300), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
        window.alphaValue = 0
        window.orderFront(nil)
        defer { window.close() }
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: window)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        guard let frame = window.contentView?.superview else { throw CocoaError(.fileWriteUnknown) }
        let size = frame.bounds.size, scale: CGFloat = 2, margin: CGFloat = 28
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { throw CocoaError(.fileWriteUnknown) }
        rep.size = size
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let image = NSImage(size: size)
        image.addRepresentation(rep)

        let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * scale), pixelsHigh: Int(canvas.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { throw CocoaError(.fileWriteUnknown) }
        out.size = canvas
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        let rect = NSRect(x: margin, y: margin, width: size.width, height: size.height)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.32)
        shadow.shadowBlurRadius = 20
        shadow.shadowOffset = NSSize(width: 0, height: -7)
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.18).setStroke()
        shape.lineWidth = 0.5
        shape.stroke()
        guard let data = out.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

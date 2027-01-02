import AppKit
import StreamCore
import SwiftUI

@MainActor
final class UpdateModel: ObservableObject {
    let version, current: String
    let points: [String]
    /// Not while a stream is playing: the restart would leave it without the app.
    let canUpdateNow: Bool
    /// The stream that is loading behind the window.
    @Published var stream: (name: String, isReady: Bool)?
    /// From 0 to 1 after "Update Now".
    @Published var progress: Double?
    var onAnswer: (Updates.Answer) -> Void = { _ in }

    init(version: String, current: String, points: [String], canUpdateNow: Bool) {
        self.version = version
        self.current = current
        self.points = points
        self.canUpdateNow = canUpdateNow
    }

    var page: URL { SettingsView.project.appendingPathComponent("releases/tag/v\(version)") }
}

struct UpdateView: View {
    @ObservedObject var model: UpdateModel

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 34)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Version \(model.version) is available", "Вышла версия \(model.version)")).font(.headline)
                    Text(tr("You have \(model.current)", "У вас \(model.current)")).font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(model.points, id: \.self) { point in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•")
                        Text(point).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Link(tr("All changes", "Все изменения"), destination: model.page)
            }
            .font(.callout)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
            if let stream = model.stream { streamLine(stream.name, isReady: stream.isReady) }
            if let progress = model.progress {
                HStack(spacing: 10) {
                    ProgressView(value: progress)
                    Text(progress < 1 ? tr("Downloading…", "Загружаю…") : tr("Installing…", "Устанавливаю…")).font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(height: 24)
            } else {
                buttons
            }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func streamLine(_ name: String, isReady: Bool) -> some View {
        HStack(spacing: 7) {
            if model.progress != nil {
                Image(systemName: "arrow.clockwise")
                Text(tr("\(name) starts after the update.", "\(name) включится после обновления."))
            } else if isReady {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(tr("\(name) is ready. It starts after you choose.", "\(name): всё готово. Включится после выбора."))
            } else {
                ProgressView().controlSize(.small)
                Text(tr("\(name) is loading in the background.", "\(name) загружается в фоне."))
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(height: 18)
    }

    private var buttons: some View {
        HStack {
            Button(tr("Skip Version", "Пропустить")) { model.onAnswer(.skip) }
                .help(tr("Don’t offer \(model.version) again", "Больше не предлагать \(model.version)"))
            Spacer(minLength: 0)
            Button(tr("Update Now", "Сейчас")) { model.onAnswer(.now) }
                .disabled(!model.canUpdateNow)
                .help(model.canUpdateNow
                      ? tr("The app restarts, and your stream starts again", "Приложение перезапустится, и стрим включится снова")
                      : tr("Not while a stream is playing", "Не во время просмотра"))
            Button(tr("On Quit", "При выходе")) { model.onAnswer(.quit) }
                .keyboardShortcut(.defaultAction)
                .help(tr("Updates when the app quits. The next launch is the new version.",
                         "Обновит, когда приложение закроется. При следующем запуске будет новая версия."))
        }
    }
}

@MainActor
final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    let model: UpdateModel

    /// Closing the window is the answer "later".
    init(model: UpdateModel, onAnswer: @escaping (Updates.Answer) -> Void) {
        self.model = model
        model.onAnswer = onAnswer
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 260),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = tr("Update", "Обновление")
        window.isReleasedWhenClosed = false
        window.level = .modalPanel      // in front of the window of the stream that is loading
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: UpdateView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        if window?.isVisible == false {
            window?.layoutIfNeeded()
            window?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        window?.delegate = nil
        window?.orderOut(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { model.progress == nil }
    func windowWillClose(_ notification: Notification) { model.onAnswer(.later) }
}

import AppKit
import StreamCore
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var updatesAutomatically: Bool { didSet { setUpdates(updatesAutomatically) } }
    @Published var fixedQuality: String? { didSet { settings.fixedQuality = fixedQuality } }
    @Published var missingQuality: MissingQuality { didSet { settings.missingQuality = missingQuality } }
    @Published var showsChatTip: Bool {
        didSet {
            settings.showsChatTip = showsChatTip
            onChatTipChanged()
        }
    }

    var onChatTipChanged: () -> Void = {}
    private let settings: Preferences
    private let setUpdates: (Bool) -> Void

    init(settings: Preferences = Preferences(), updatesAutomatically: Bool, setUpdates: @escaping (Bool) -> Void) {
        self.settings = settings
        self.setUpdates = setUpdates
        self.updatesAutomatically = updatesAutomatically
        fixedQuality = settings.fixedQuality
        missingQuality = settings.missingQuality
        showsChatTip = settings.showsChatTip
    }

    /// The message can also be turned off in the stream window.
    func refresh() {
        if showsChatTip != settings.showsChatTip { showsChatTip = settings.showsChatTip }
    }
}

struct SettingsView: View {
    static let project = URL(string: "https://github.com/Fogucoco/streamlink-to-iina-gui")!
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(tr("Default quality:", "Качество:")).gridColumnAlignment(.trailing)
                    Picker(tr("Default quality", "Качество"), selection: $model.fixedQuality) {
                        Text(tr("Automatic", "Автоматически")).tag(String?.none)
                        Divider()
                        ForEach(Preferences.qualities, id: \.self) { Text(Quality($0).label).tag(String?.some($0)) }
                    }
                    .help(tr("Automatic: the quality you picked last, or the best one",
                             "Автоматически: то, которое вы выбрали в прошлый раз, или лучшее"))
                }
                GridRow {
                    Text(tr("If not available:", "Если его нет:"))
                    Picker(tr("If not available", "Если его нет"), selection: $model.missingQuality) {
                        ForEach(MissingQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .disabled(model.fixedQuality == "best")
                }
            }
            .labelsHidden()
            .fixedSize()
            Divider()
            Toggle(tr("Recommend the chat plugin", "Предлагать плагин чата"), isOn: $model.showsChatTip)
                .help(tr("“Chat beside the video” in the stream window, while iina-stream-chat is not installed",
                         "«Чат рядом с видео» в окне стрима, пока iina-stream-chat не установлен"))
            Toggle(tr("Update automatically", "Обновлять автоматически"), isOn: $model.updatesAutomatically)
                .help(tr("Checks once a day and installs updates when the app quits",
                         "Проверяет раз в день и устанавливает обновления при выходе из приложения"))
            Divider()
            Link("GitHub", destination: Self.project).help(Self.project.absoluteString)
        }
        .padding(20)
        .frame(width: 400, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    let model: SettingsModel
    var onClosed: (() -> Void)?

    init(model: SettingsModel) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 240),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = tr("Settings", "Настройки")
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: SettingsView(model: model))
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

    func windowWillClose(_ notification: Notification) {
        onClosed?()
        onClosed = nil
    }
}

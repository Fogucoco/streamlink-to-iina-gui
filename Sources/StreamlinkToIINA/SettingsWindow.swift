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

    func reset() {
        settings.reset()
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
    var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    var askToReset: () -> Void = {}

    private func footerLink(_ url: URL, @ViewBuilder label: () -> some View) -> some View {
        Link(destination: url) { HStack(spacing: 5, content: label) }.buttonStyle(.plain).help(url.absoluteString)
    }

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
            HStack(spacing: 6) {
                Toggle(tr("Recommend the IINA Stream Chat plugin", "Предлагать плагин IINA Stream Chat"), isOn: $model.showsChatTip)
                    .labelsHidden()
                // Not in the toggle's label, where a click on the link would switch the toggle.
                Text(LocalizedStringKey(tr("Recommend the [IINA Stream Chat](\(ChatPlugin.page)) plugin",
                                           "Предлагать плагин [IINA Stream Chat](\(ChatPlugin.page))")))
                    .accessibilityHidden(true)
            }
            .help(tr("“Chat beside the video”, while the plugin is not installed", "«Чат рядом с видео», пока плагин не установлен"))
            Toggle(tr("Update automatically", "Обновлять автоматически"), isOn: $model.updatesAutomatically)
                .help(tr("Checks once a day and installs updates when the app quits",
                         "Проверяет раз в день и устанавливает обновления при выходе из приложения"))
            Divider()
            Button(action: askToReset) {
                Text(tr("Reset Settings…", "Сбросить настройки…")).frame(maxWidth: .infinity)
            }
            Divider()
            HStack(spacing: 16) {
                footerLink(Self.project) { GitHubMark(); Text("Star") }
                footerLink(Self.project.appendingPathComponent("issues/new/choose")) {
                    Image(systemName: "ladybug")
                    Text(tr("Report a bug", "Сообщить об ошибке"))
                }
                Spacer()
                Text("v" + version).textSelection(.enabled)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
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
    var onResetOrder: () -> Void = {}

    init(model: SettingsModel) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 240),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = tr("Settings", "Настройки")
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: SettingsView(model: model, askToReset: { [weak self] in self?.askToReset() }))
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

    func askToReset() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = Self.makeResetAlert()
        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertFirstButtonReturn else { return }
            LogStore.shared.write("settings: reset")
            model.reset()
            if alert.suppressionButton?.state == .on { onResetOrder() }
        }
    }

    static func makeResetAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = tr("Reset settings?", "Сбросить настройки?")
        alert.informativeText = tr(
            "Quality and the plugin recommendation go back to how they were after installation. Your favorite channels stay.",
            "Качество и рекомендация плагина станут такими, как после установки. Каналы в избранном останутся.")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("Also reset the order of favorites", "Сбросить и порядок каналов в избранном")
        alert.suppressionButton?.state = .on
        let reset = alert.addButton(withTitle: tr("Reset", "Сбросить"))
        reset.hasDestructiveAction = true
        reset.keyEquivalent = ""
        alert.addButton(withTitle: tr("Cancel", "Отмена")).keyEquivalent = "\r"
        return alert
    }

    func windowWillClose(_ notification: Notification) {
        onClosed?()
        onClosed = nil
    }
}

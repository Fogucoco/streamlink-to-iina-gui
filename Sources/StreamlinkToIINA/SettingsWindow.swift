import AppKit
import StreamCore
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var offersUpdates: Bool { didSet { setUpdates(offersUpdates) } }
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

    init(settings: Preferences = Preferences(), offersUpdates: Bool, setUpdates: @escaping (Bool) -> Void) {
        self.settings = settings
        self.setUpdates = setUpdates
        self.offersUpdates = offersUpdates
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

    /// A replacement needs a fixed quality that a stream may not have.
    private var hasReplacement: Bool { model.fixedQuality != nil && model.fixedQuality != "best" }

    private func row(_ label: some View, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            label
            Spacer(minLength: 0)
            control()
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func toggle(_ label: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(label, isOn: isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden()
    }

    var body: some View {
        WindowBody {
            Card {
                row(Text(tr("Default quality", "Качество")).accessibilityHidden(true)) {
                    Picker(tr("Default quality", "Качество"), selection: $model.fixedQuality) {
                        Text(tr("Manual", "Вручную")).tag(String?.none)
                        Divider()
                        ForEach(Preferences.qualities, id: \.self) { Text(Quality($0).label).tag(String?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
                .help(tr("Manual: you pick from the list of qualities for every stream",
                         "Вручную: для каждой трансляции вы выбираете из списка качеств"))
                RowDivider(inset: 12)
                row(Text(tr("If not available", "Если его нет")).accessibilityHidden(true).foregroundStyle(hasReplacement ? .primary : .secondary)) {
                    Picker(tr("If not available", "Если его нет"), selection: $model.missingQuality) {
                        ForEach(MissingQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(!hasReplacement)
                }
            }
            Card {
                // The link is not a part of the switch, where a click on it would change the setting.
                row(Text(LocalizedStringKey(tr("Recommend [IINA Stream Chat](\(ChatPlugin.page))", "Предлагать [IINA Stream Chat](\(ChatPlugin.page))")))) {
                    toggle(tr("Recommend the IINA Stream Chat plugin", "Предлагать плагин IINA Stream Chat"), $model.showsChatTip)
                }
                .help(tr("“Chat beside the video”, while the plugin is not installed", "«Чат рядом с видео», пока плагин не установлен"))
                RowDivider(inset: 12)
                row(Text(tr("Offer updates", "Предлагать обновления")).accessibilityHidden(true)) {
                    Button(tr("Check Now", "Проверить")) { NSApp.sendAction(#selector(AppDelegate.checkForUpdates(_:)), to: nil, from: nil) }
                        .help(tr("Look for a new version", "Проверить, есть ли новая версия"))
                    toggle(tr("Offer updates", "Предлагать обновления"), $model.offersUpdates)
                }
                .help(tr("Looks for a new version once a day and asks before installing it",
                         "Раз в день проверяет, есть ли новая версия, и спрашивает, прежде чем установить её"))
            }
            Button(action: askToReset) {
                Text(tr("Reset Settings…", "Сбросить настройки…")).frame(maxWidth: .infinity)
            }
            HStack(spacing: 16) {
                FooterLink(url: Self.project) { GitHubMark(); Text("Star") }
                FooterLink(url: Self.project.appendingPathComponent("issues/new/choose")) {
                    Image(systemName: "ladybug")
                    Text(tr("Report a bug", "Сообщить об ошибке"))
                }
                Spacer()
                FooterLink(url: Self.project.appendingPathComponent("releases")) { Text("v" + version) }
                    .accessibilityLabel(tr("Version \(version), all releases", "Версия \(version), все выпуски"))
            }
            .font(.callout)
        }
    }
}

/// Gray, so that it doesn't draw attention, but the pointer shows that it is a link.
private struct FooterLink<Label: View>: View {
    let url: URL
    @ViewBuilder let label: Label
    @State private var isHovered = false

    var body: some View {
        Link(destination: url) { HStack(spacing: 5) { label }.padding(.vertical, 4).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .padding(.vertical, -4)     // easier to hit, without taking more room
            .foregroundStyle(isHovered ? .primary : .secondary)
            // On every move: set only once at the edge, the pointing hand got lost when the pointer came in slowly.
            .onContinuousHover { phase in
                if case .active = phase {
                    if !isHovered { isHovered = true }
                    NSCursor.pointingHand.set()
                } else {
                    isHovered = false
                    NSCursor.arrow.set()
                }
            }
            .help(url.absoluteString)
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
        Sheet.present(on: window, { ResetView(answer: $0) }, completion: { [self] (answer: ResetView.Answer) in
            guard case .reset(let order) = answer else { return }
            LogStore.shared.write("settings: reset")
            model.reset()
            if order { onResetOrder() }
        })
    }

    func windowWillClose(_ notification: Notification) {
        onClosed?()
        onClosed = nil
    }
}

import StreamCore
import SwiftUI

/// A quiet recommendation of IINA Stream Chat, shown while the plugin is not installed. A click tells more.
struct PluginTip: View {
    /// Leaves out "Get…" where there is no room for it. All of the strip can be clicked anyway.
    var isNarrow = false
    /// Says that the recommendation is gone for good, before it disappears.
    let isLeaving: Bool
    let hide: () -> Void
    @State private var isOpen = false

    var body: some View {
        HStack(spacing: 7) {
            if isLeaving { farewell } else { recommendation }
        }
        .font(.callout)
        .buttonStyle(.plain)
        .padding(.horizontal, 9)
        .frame(height: isNarrow ? 22 : 28)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { PluginCard() }
    }

    private var farewell: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .medium))
            Text(isNarrow ? tr("Won’t appear again", "Больше не появится")
                 : tr("Won’t appear again. Settings can bring it back.", "Больше не появится. Вернуть – в настройках."))
                .lineLimit(1).minimumScaleFactor(0.9)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .help(tr("You can turn it on again in Settings", "Включить снова можно в настройках"))
        .onAppear {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: tr("Won’t appear again", "Больше не появится"),
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        }
    }

    @ViewBuilder private var recommendation: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 7) {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(tr("Chat beside the video", "Чат рядом с видео")).lineLimit(1)
                Spacer(minLength: 4)
                if !isNarrow { Text(tr("Get…", "Подробнее…")).foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .help(tr("The IINA Stream Chat plugin", "Плагин IINA Stream Chat"))
        Button(action: hide) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 14, height: 14).contentShape(Rectangle())
        }
        .help(tr("Don’t show again", "Больше не показывать"))
        .accessibilityLabel(tr("Don’t show again", "Больше не показывать"))
    }
}

/// The chat in motion beside the facts, then the steps to install the plugin.
struct PluginCard: View {
    @State var showsSteps = false
    private static let size = CGSize(width: 440, height: 241)

    var body: some View {
        HStack(spacing: 0) {
            AnimatedPicture(name: "chat", width: 195)
                .frame(width: 195, height: Self.size.height, alignment: .top)
                .clipped()
                .accessibilityLabel(tr("Twitch chat with emotes", "Чат Twitch с эмоутами"))
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("IINA Stream Chat").font(.headline)
                    Text(tr("By the developer of this app", "От автора этого приложения")).font(.caption).foregroundStyle(.secondary)
                }
                if showsSteps { steps } else { facts }
                Spacer(minLength: 0)
                HStack {
                    Button("GitHub") { NSWorkspace.shared.open(ChatPlugin.page) }
                    Spacer(minLength: 4)
                    if showsSteps {
                        Button(tr("Open IINA", "Открыть IINA"), action: openIINA).keyboardShortcut(.defaultAction)
                    } else {
                        Button(tr("Get the Plugin", "Установить…")) { showsSteps = true }.keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(14)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    @ViewBuilder private var facts: some View {
        fact("chevron.left.forwardslash.chevron.right", tr("Free and open source", "Бесплатный, open source"))
        fact("rectangle.righthalf.inset.filled", tr("Never covers the video", "Не закрывает видео"))
        fact("face.smiling", tr("7TV, BTTV, FFZ emotes", "Эмоуты 7TV, BTTV, FFZ"))
        fact("person.crop.circle.badge.checkmark", tr("No login to read", "Читать можно без входа"))
    }

    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 20)
            Text(text).font(.callout)
        }
    }

    /// The names are as in IINA, which has no Russian texts for its plugins.
    @ViewBuilder private var steps: some View {
        step(1, tr("In IINA, open **Settings > Plugins > Get Plugins…**", "В настройках IINA откройте **Plugins > Get Plugins…**"))
        step(2, tr("Choose **Stream Chat** under **Community Plugins** and click **Install**",
                   "Выберите **Stream Chat** в **Community Plugins** и нажмите **Install**"))
        step(3, tr("Enable it and turn off **Edge-to-Edge Video**", "Включите его и выключите **Edge-to-Edge Video**"))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(number).").foregroundStyle(.secondary).monospacedDigit()
            Text(LocalizedStringKey(text)).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }

    private func openIINA() {
        guard let cli = ToolFinder().iinaCLI() else { return }
        let app = URL(fileURLWithPath: cli).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

/// A GIF from the app's resources. It stands still if the user wants less motion.
private struct AnimatedPicture: NSViewRepresentable {
    let name: String
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.image = Bundle.main.url(forResource: name, withExtension: "gif").flatMap(NSImage.init(contentsOf:))
        view.imageScaling = .scaleProportionallyUpOrDown
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            view.setContentCompressionResistancePriority(.defaultLow, for: axis)
        }
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) { view.animates = !reduceMotion }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        guard let size = nsView.image?.size, size.width > 0 else { return CGSize(width: width, height: width) }
        return CGSize(width: width, height: width * size.height / size.width)
    }
}

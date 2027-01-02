import AppKit
import StreamCore
import SwiftUI

/// A question or an error on top of a window. It doesn't block other windows.
@MainActor
enum Sheet {
    static func present<Answer>(on parent: NSWindow, _ content: (@escaping @MainActor (Answer) -> Void) -> some View,
                                completion: @escaping @MainActor (Answer) -> Void) {
        var answer: Answer?
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = content { [weak parent, weak window] in
            guard let parent, let window, answer == nil else { return }
            answer = $0
            parent.endSheet(window)
        }
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
        window.layoutIfNeeded()
        parent.beginSheet(window) { _ in
            if let answer { completion(answer) }
        }
    }
}

// MARK: Errors

struct ErrorView: View {
    let failure: Failure
    /// The stream it is about, if no window shows it.
    var context: String?
    let close: @MainActor () -> Void

    private var icon: String {
        switch failure {
        case .browserAccessDenied: return "hand.raised.fill"
        case .protectedVideo: return "lock.fill"
        case .offline, .streamEnded: return "moon.zzz.fill"
        default: return "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        WindowBody {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.system(size: 28)).foregroundStyle(.orange).frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(failure.title).font(.headline)
                    if let context { Text(context).font(.callout).lineLimit(2) }
                    Text(failure.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if case .browserAccessDenied = failure {
                    Button(tr("Open Settings", "Открыть настройки")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                        close()
                    }
                }
                Button("OK", action: close).keyboardShortcut(.defaultAction)
                    // Escape too: a button can have only one key.
                    .background(Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))
            }
        }
    }
}

/// An error without a window to belong to.
@MainActor
final class Dialog: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private var onClosed: ((Dialog) -> Void)?

    init(_ failure: Failure, context: String?, onClosed: @escaping (Dialog) -> Void) {
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        self.onClosed = onClosed
        super.init()
        window.title = appName
        window.isReleasedWhenClosed = false
        window.level = .modalPanel
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        let hosting = NSHostingController(rootView: ErrorView(failure: failure, context: context, close: { [weak window] in window?.close() }))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
    }

    func show() {
        window.layoutIfNeeded()
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClosed?(self)
        onClosed = nil
    }
}

// MARK: Twitch or Kick

/// A question about a name that was found on both sites, or that one of them said nothing about.
struct ChannelChoice {
    enum Purpose { case favorite, open }
    let purpose: Purpose
    let name: String
    let channels: [ChannelInfo]
    /// Sites without an answer.
    var silent: [ChannelInfo] = []
}

struct ChoiceView: View {
    let choice: ChannelChoice
    /// An empty answer means "cancel".
    let answer: @MainActor ([ChannelInfo]) -> Void
    @State private var chosen: Set<Channel>

    init(choice: ChannelChoice, answer: @escaping @MainActor ([ChannelInfo]) -> Void) {
        self.choice = choice
        self.answer = answer
        let certain = choice.channels.filter { info in !choice.silent.contains { $0.channel == info.channel } }
        _chosen = State(initialValue: Set(certain.map(\.channel)))
    }

    private var title: String {
        if !choice.silent.isEmpty {
            let sites = choice.silent.map(\.channel.platform.name).joined(separator: tr(" and ", " и "))
            return tr("No answer from \(sites)", "Нет ответа от \(sites)")
        }
        return choice.purpose == .favorite ? tr("“\(choice.name)” is on Twitch and Kick", "«\(choice.name)» есть и на Twitch, и на Kick")
            : tr("“\(choice.name)” is live on Twitch and Kick", "«\(choice.name)» в эфире и на Twitch, и на Kick")
    }

    private var text: String {
        switch (choice.purpose, choice.silent.isEmpty) {
        case (.favorite, true): return tr("They may be different people. Which should become a favorite?", "Это могут быть разные люди. Кого добавить в избранное?")
        case (.favorite, false): return tr("It is not clear where the channel is. Which should be added?", "Непонятно, где находится канал. Какой добавить?")
        case (.open, true): return tr("Which one do you want to watch?", "Что будете смотреть?")
        case (.open, false): return tr("It is not clear where the channel is live. Which site should be opened?", "Непонятно, где идёт эфир. Какую площадку открыть?")
        }
    }

    var body: some View {
        WindowBody {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Card {
                ForEach(choice.channels, id: \.channel) { info in
                    if info.channel != choice.channels.first?.channel { RowDivider(inset: choice.purpose == .favorite ? 95 : 65) }
                    ChoiceRow(info: info, isChosen: choice.purpose == .favorite ? chosen.contains(info.channel) : nil) {
                        if choice.purpose == .open { return answer([info]) }
                        if chosen.remove(info.channel) == nil { chosen.insert(info.channel) }
                    }
                }
            }
            HStack {
                Spacer()
                Button(tr("Cancel", "Отмена")) { answer([]) }.keyboardShortcut(.cancelAction)
                if choice.purpose == .favorite {
                    Button(chosen.count > 1 ? tr("Add Both", "Добавить оба") : tr("Add", "Добавить")) {
                        answer(choice.channels.filter { chosen.contains($0.channel) })
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
                }
            }
        }
    }
}

private struct ChoiceRow: View {
    let info: ChannelInfo
    /// nil: a click takes this channel at once.
    let isChosen: Bool?
    let action: () -> Void
    @State private var isHovered = false

    private var live: ChannelInfo.Live? {
        if case .live(let live) = info.status { return live }
        return nil
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                if let isChosen {
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                        .foregroundStyle(isChosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                }
                Avatar(url: info.avatar).opacity(live == nil ? 0.55 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(info.name ?? info.channel.name).fontWeight(.semibold)
                        SiteName(platform: info.channel.platform, isLive: live != nil)
                    }
                    if let game = live?.game { Text(game).font(.callout) }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                StatusText(status: info.status, now: Date()).layoutPriority(1)
                if isChosen == nil { Image(systemName: "play.fill").foregroundStyle(Color.accentColor) }
            }
            .padding(.horizontal, 12)
            .frame(height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isHovered ? Color.primary.opacity(0.06) : .clear)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isChosen == true ? .isSelected : [])
    }
}

// MARK: Reset

struct ResetView: View {
    enum Answer { case cancel, reset(order: Bool) }
    let answer: @MainActor (Answer) -> Void
    @State private var resetsOrder = true

    var body: some View {
        WindowBody {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Reset settings?", "Сбросить настройки?")).font(.headline)
                Text(tr("Quality and the plugin recommendation go back to how they were after installation. Your favorite channels stay.",
                        "Качество и рекомендация плагина станут такими, как после установки. Каналы в избранном останутся."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Toggle(tr("Also reset the order of favorites", "Сбросить и порядок каналов в избранном"), isOn: $resetsOrder)
            HStack {
                Spacer()
                Button(tr("Reset", "Сбросить"), role: .destructive) { answer(.reset(order: resetsOrder)) }
                Button(tr("Cancel", "Отмена")) { answer(.cancel) }.keyboardShortcut(.defaultAction)
                    .background(Button("", action: { answer(.cancel) }).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))
            }
        }
    }
}

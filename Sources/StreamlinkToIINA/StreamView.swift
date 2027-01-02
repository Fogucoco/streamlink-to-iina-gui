import StreamCore
import SwiftUI

struct StreamView: View {
    @ObservedObject var model: StreamModel
    @ObservedObject var favorites: FavoritesModel
    let close: () -> Void
    @FocusState private var fieldFocused: Bool

    init(model: StreamModel, close: @escaping () -> Void) {
        self.model = model
        favorites = model.favorites
        self.close = close
    }

    var body: some View {
        Group {
            if model.phase == .input { start } else { stream }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.easeInOut(duration: 0.25), value: model.isChatTipLeaving)
    }

    // MARK: Favorites and the field

    private var start: some View {
        VStack(alignment: .leading, spacing: 12) {
            FavoritesView(model: favorites, play: model.play)
            if model.isFieldOpen || favorites.isEmpty {
                TextField(tr("Link, or a name on Twitch or Kick", "Ссылка или ник на Twitch или Kick"), text: $model.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onAppear { fieldFocused = true }
                HStack {
                    Button(action: model.submit) { Label(tr("Play", "Смотреть"), systemImage: "play.fill") }
                        .keyboardShortcut(model.canAdd ? nil : .defaultAction)
                        .disabled(model.text.isEmpty || model.isSearching)
                    if model.isSearching { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(tr("Cancel", "Отмена"), action: favorites.isEmpty ? close : model.closeField)
                        .keyboardShortcut(.cancelAction)
                    // Return adds: a favorite added by mistake is easier to undo than a stream started by mistake.
                    Button(action: model.addFavorite) { Label(tr("Add to Favorites", "В избранное"), systemImage: "star") }
                        .keyboardShortcut(model.canAdd ? .defaultAction : nil)
                        .disabled(!model.canAdd || model.isSearching)
                }
            } else {
                HStack {
                    PlusButton(action: model.openField)
                        // Escape closes the window, as it did with the field.
                        .background(Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))
                    tipAndSettings
                }
            }
            // Without favorites the field is always there, so these get a line of their own.
            if favorites.isEmpty { HStack { tipAndSettings } }
        }
    }

    @ViewBuilder private var tipAndSettings: some View {
        if model.showsChatTip {
            PluginTip(isLeaving: model.isChatTipLeaving, hide: model.hideChatTip)
        } else {
            Spacer(minLength: 0)
        }
        SettingsButton()
    }

    // MARK: One stream

    private var stream: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
            HStack {
                if model.phase == .lookingUp || (model.phase == .starting && !model.isPicked && model.request != .best) {
                    Button(tr("Play Best Now", "Сразу в лучшем"), action: model.playBest)
                        .help(tr("Play the best quality", "Включить лучшее качество"))
                        .disabled(model.isOpening)
                }
                if model.phase == .starting && !model.isPicked && !model.isManual {
                    Button(tr("Choose Quality…", "Выбрать качество…"), action: model.chooseQuality)
                        .disabled(model.isOpening)
                }
                if model.phase == .choosing && !model.isTyped && model.showsChatTip {
                    PluginTip(isNarrow: true, isLeaving: model.isChatTipLeaving, hide: model.hideChatTip)
                } else {
                    Spacer(minLength: 0)
                }
                Button(tr("Cancel", "Отмена")) { if !model.returnToFavorites() { close() } }.keyboardShortcut(.cancelAction)
                if model.phase == .choosing {
                    Button(tr("Play", "Смотреть"), action: model.playSelection)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.selection == nil)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        HStack(alignment: .top) {
            // Always two lines high: the title changes when the qualities arrive, and the buttons must not move.
            Text(model.title).font(.headline).lineLimit(2, reservesSpace: true).truncationMode(.tail)
            Spacer()
            if let channel = model.link?.channel {
                HStack(spacing: 8) {
                    SiteName(platform: channel.platform, isLive: true)
                    StarButton(isOn: favorites.contains(channel)) { favorites.toggle(channel) }
                }
            }
        }
        if model.phase == .choosing {
            qualityList
        } else {
            loading
        }
    }

    private var qualityList: some View {
        List(model.qualities, id: \.name, selection: $model.selection) { quality in
            Text(quality.label)
        }
        // The primary action is a double-click.
        .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { names in
            guard let name = names.first else { return }
            model.selection = name
            model.playSelection()
        }
        .listStyle(.bordered(alternatesRowBackgrounds: false))
        .frame(height: 180)
        .accessibilityLabel(tr("Quality", "Качество"))
    }

    private var loading: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(loadingText).foregroundStyle(.secondary)
            if model.phase == .starting, model.link?.channel?.platform == .twitch {
                Text(tr("If Twitch starts with ads, this can take up to half a minute.",
                        "Если Twitch начинает с рекламы, это может занять до полуминуты."))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
    }

    /// Names a quality only when it is certain: the stream may not have the wanted one.
    private var startingText: String {
        let wanted = Quality(model.request.name)
        guard let found = model.found else {
            if model.request == .best { return tr("Starting in the best quality…", "Запускаю в лучшем качестве…") }
            if !model.request.hasReplacement { return Self.starting(wanted) }
            return wanted.isAudio ? tr("Looking for the sound without video…", "Ищу звук без видео…")
                : tr("Looking for \(wanted.label)…", "Ищу \(wanted.label)…")
        }
        if model.request == .best || found.satisfies(wanted) { return Self.starting(found) }
        return wanted.isAudio ? tr("No audio only here, starting in \(found.label)…", "Отдельного звука нет, запускаю в \(found.label)…")
            : tr("No \(wanted.label) here, starting in \(found.label)…", "\(wanted.label) нет, запускаю в \(found.label)…")
    }

    private static func starting(_ quality: Quality) -> String {
        quality.isAudio ? tr("Starting without video…", "Запускаю без видео…")
            : tr("Starting in \(quality.label)…", "Запускаю в \(quality.label)…")
    }

    private var loadingText: String {
        switch model.phase {
        case .readingTab: return tr("Reading the link from the browser…", "Беру ссылку из браузера…")
        case .starting:
            return startingText
        default: return tr("Getting the qualities…", "Получаю список качеств…")
        }
    }
}

extension MissingQuality {
    var label: String {
        switch self {
        case .lower: return tr("Next lower quality", "Ближайшее ниже")
        case .higher: return tr("Next higher quality", "Ближайшее выше")
        case .best: return tr("Best quality", "Лучшее")
        case .ask: return tr("Show the list", "Показать список")
        }
    }
}

extension Quality {
    var label: String {
        switch name {
        case "audio_only": return tr("Audio only", "Только звук")
        case "best": return tr("Best", "Лучшее")
        default: return shortName
        }
    }

    var isAudio: Bool { name.hasPrefix("audio") }
}

private struct StarButton: View {
    let isOn: Bool
    let action: () -> Void

    private var label: String {
        isOn ? tr("Remove from Favorites", "Убрать из избранного") : tr("Add to Favorites", "Добавить в избранное")
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "star.fill" : "star").font(.title3)
                .foregroundStyle(isOn ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SettingsButton: View {
    @State private var isHovered = false

    var body: some View {
        Button { NSApp.sendAction(#selector(AppDelegate.openSettings(_:)), to: nil, from: nil) } label: {
            Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(isHovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tr("Settings (⌘,)", "Настройки (⌘,)"))
        .accessibilityLabel(tr("Settings", "Настройки"))
    }
}

private struct PlusButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("l")
        .help(tr("Add or open a channel (⌘L)", "Добавить или открыть канал (⌘L)"))
        .accessibilityLabel(tr("Add or open a channel", "Добавить или открыть канал"))
    }
}

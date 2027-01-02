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
                    Button(action: model.addFavorite) { Label(tr("Add to Favorites", "В избранное"), systemImage: "star") }
                        .disabled(model.text.isEmpty || model.isSearching)
                    if model.isSearching { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(tr("Cancel", "Отмена"), action: favorites.isEmpty ? close : model.closeField)
                        .keyboardShortcut(.cancelAction)
                    Button(tr("Continue", "Продолжить"), action: model.submit)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.text.isEmpty || model.isSearching)
                }
            } else {
                PlusButton(action: model.openField)
                    // Escape closes the window, as it did with the field.
                    .background(Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))
            }
        }
    }

    // MARK: One stream

    private var stream: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
            if model.showsChatTip { ChatTip(isExpanded: $model.chatTipExpanded, hide: model.hideChatTip) }
            HStack {
                if model.phase == .lookingUp || (model.phase == .starting && model.request != .best) {
                    Button(tr("Play Best Now", "Сразу в лучшем"), action: model.playBest)
                        .help(tr("Play the best quality", "Включить лучшее качество"))
                        .disabled(model.isOpening)
                }
                if model.phase == .starting {
                    Button(tr("Choose Quality…", "Выбрать качество…"), action: model.chooseQuality)
                        .disabled(model.isOpening)
                }
                Spacer(minLength: 0)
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

    private var loadingText: String {
        switch model.phase {
        case .readingTab: return tr("Reading the link from the browser…", "Беру ссылку из браузера…")
        case .starting:
            return model.request == .best ? tr("Starting in the best quality…", "Запускаю в лучшем качестве…")
                : tr("Starting in \(model.request.label)…", "Запускаю в \(model.request.label)…")
        default: return tr("Getting the qualities…", "Получаю список качеств…")
        }
    }
}

extension QualityRequest {
    /// For "Starting in …".
    var label: String { name == "audio_only" ? tr("audio only", "режиме «только звук»") : name }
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
        default: return name
        }
    }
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

/// A quiet recommendation of iina-stream-chat, shown while the plugin is not installed.
private struct ChatTip: View {
    @Binding var isExpanded: Bool
    let hide: () -> Void

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("The iina-stream-chat plugin shows Twitch and Kick chat in IINA’s sidebar, beside the video.",
                        "Плагин iina-stream-chat показывает чат Twitch и Kick в боковой панели IINA, рядом с видео."))
                Text(tr("Double-click the downloaded file to install it. Then enable the plugin in IINA’s Settings > Plugins and turn off Edge-to-Edge Video. It needs IINA 1.5.0 or later.",
                        "Дважды щёлкните скачанный файл, чтобы установить его. Затем включите плагин в настройках IINA, в разделе «Плагины», и выключите Edge-to-Edge Video. Нужна IINA 1.5.0 или новее."))
                    .foregroundStyle(.secondary)
                HStack {
                    Button(tr("Download", "Скачать")) { NSWorkspace.shared.open(ChatPlugin.download) }
                    Button(tr("Open on GitHub", "Открыть на GitHub")) { NSWorkspace.shared.open(ChatPlugin.page) }
                    Spacer()
                    Button(tr("Don’t Show Again", "Не показывать"), action: hide)
                        .help(tr("You can turn it on again in Settings", "Включить снова можно в настройках"))
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            Text(tr("Chat beside the video", "Чат рядом с видео")).foregroundStyle(.secondary)
        }
    }
}

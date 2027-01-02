import StreamCore
import SwiftUI

struct StreamView: View {
    @ObservedObject var model: StreamModel
    @ObservedObject var favorites: FavoritesModel
    let close: () -> Void
    @FocusState private var fieldFocused: Bool
    @FocusState private var listFocused: Bool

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
                if let hint = model.hint {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(hint).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.callout)
                    .padding(.top, -4)
                }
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
        VStack(alignment: .leading, spacing: 12) {
            content
            HStack {
                if model.phase == .lookingUp || (canChange && model.request != .best) {
                    Button(tr("Play Best Now", "Сразу в лучшем"), action: model.playBest)
                        .help(tr("Play the best quality", "Включить лучшее качество"))
                }
                if canChange && !model.isManual {
                    Button(tr("Choose Quality…", "Выбрать качество…"), action: model.chooseQuality)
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
            .frame(height: 22)      // with or without the recommendation
        }
    }

    /// Whether another quality can still be offered: none was picked from the list, and IINA is not opening yet.
    private var canChange: Bool { model.phase == .starting && !model.isPicked && !model.isOpening }

    /// The list and the steps are equally high, so that the buttons don't move.
    private static let cardHeight: CGFloat = 184

    @ViewBuilder private var content: some View {
        CaptionView(caption: model.caption) {
            if let channel = model.link?.channel {
                StarButton(isOn: favorites.contains(channel)) { favorites.toggle(channel) }
            }
        }
        Card {
            if model.phase == .choosing {
                qualityList
            } else {
                qualityStep
                RowDivider()
                loadingStep
                RowDivider()
                StepRow(state: model.isOpening ? .busy : .next, text: tr("Opening IINA", "Запуск IINA"))
            }
        }
        .frame(height: Self.cardHeight)
    }

    private var qualityList: some View {
        List(model.qualities, id: \.name, selection: $model.selection) { quality in
            HStack(spacing: 8) {
                Text(quality.isAudio ? quality.label : quality.parts.name)
                if let fps = quality.parts.fps { Text(fps).font(.callout).opacity(0.65) }
            }
            .accessibilityElement(children: .combine)
        }
        // The primary action is a double-click.
        .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { names in
            guard let name = names.first else { return }
            model.selection = name
            model.playSelection()
        }
        .listStyle(.inset)
        .environment(\.defaultMinListRowHeight, 28)
        .focused($listFocused)
        .onAppear { listFocused = true }
        .accessibilityLabel(tr("Quality", "Качество"))
    }

    /// Names a quality only when it is certain: the stream may not have the wanted one.
    private var qualityStep: StepRow {
        switch model.phase {
        case .readingTab: return StepRow(state: .busy, text: tr("Reading the link from the browser", "Беру ссылку из браузера"))
        case .starting: break
        default: return StepRow(state: .busy, text: tr("Getting the qualities", "Получаю список качеств"))
        }
        let wanted = Quality(model.request.name)
        if let found = model.found {
            let isOther = model.request != .best && !found.satisfies(wanted)
            return StepRow(state: .done, text: found.label, detail: !isOther ? nil : wanted.isAudio
                ? tr("This stream has no separate sound", "У этого стрима нет отдельного звука")
                : tr("This stream has no \(wanted.label)", "У этого стрима нет \(wanted.label)"))
        }
        if model.isPicked { return StepRow(state: .done, text: wanted.label) }
        if model.request == .best { return StepRow(state: .busy, text: tr("Looking for the best quality", "Ищу лучшее качество")) }
        return StepRow(state: .busy, text: wanted.isAudio ? tr("Looking for the sound without video", "Ищу звук без видео")
            : tr("Looking for \(wanted.label)", "Ищу \(wanted.label)"))
    }

    private var loadingStep: StepRow {
        if model.isLoaded || model.isOpening { return StepRow(state: .done, text: tr("The stream is loaded", "Стрим загружен")) }
        guard model.phase == .starting, model.found != nil || model.isPicked else {
            return StepRow(state: .next, text: tr("Loading the stream", "Загрузка стрима"))
        }
        return StepRow(state: .busy, text: tr("Loading the stream", "Загрузка стрима"), detail: model.link?.channel?.platform != .twitch ? nil
            : tr("Ads on Twitch can take up to half a minute", "Реклама на Twitch может занять до полуминуты"))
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

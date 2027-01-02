import StreamCore
import SwiftUI

struct StreamView: View {
    @ObservedObject var model: StreamModel
    let close: () -> Void
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
            if model.showsChatTip { ChatTip(isExpanded: $model.chatTipExpanded, hide: model.hideChatTip) }
            HStack {
                if model.phase == .lookingUp {
                    Button(tr("Play Best Now", "Сразу в лучшем"), action: model.skip)
                        .help(tr("Don’t wait for the list, play the best quality", "Не ждать список, включить лучшее качество"))
                }
                Spacer()
                Button(tr("Cancel", "Отмена"), action: close).keyboardShortcut(.cancelAction)
                if model.phase == .input {
                    Button(tr("Continue", "Продолжить"), action: model.submit)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.text.isEmpty)
                } else {
                    Button(tr("Play", "Смотреть"), action: model.playSelection)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.phase != .choosing || model.selection == nil)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var content: some View {
        if model.phase == .input {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Link to the stream or video", "Ссылка на стрим или видео")).font(.headline)
                TextField("https://", text: $model.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onAppear { fieldFocused = true }
            }
        } else {
            // Always two lines high: the title changes when the qualities arrive, and the buttons must not move.
            Text(model.title).font(.headline).lineLimit(2, reservesSpace: true).truncationMode(.tail)
            if model.phase == .choosing {
                qualityList
            } else {
                loading
            }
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
        case .starting: return tr("Starting the stream…", "Запускаю стрим…")
        default: return tr("Getting the qualities…", "Получаю список качеств…")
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

import Foundation

/// The two languages of the app. The system picks one through CFBundleLocalizations.
public enum Language {
    case en, ru

    public static var current: Language =
        Bundle.main.preferredLocalizations.first?.hasPrefix("ru") == true ? .ru : .en
}

public func tr(_ en: String, _ ru: String) -> String { Language.current == .ru ? ru : en }

/// Everything that can go wrong, with a text for people.
public enum Failure: Error, Equatable {
    case offline
    /// streamlink plays live streams from YouTube, but hardly any videos.
    case protectedVideo
    case unsupportedSite
    case qualityGone
    case streamlink(String)
    case streamlinkMissing, ffmpegMissing, pythonMissing, iinaMissing
    case iinaDidNotStart
    case browserAccessDenied(browser: String)
    case unsupportedBrowser(String?)
    case noLink(browser: String)
    case notWebLink
    case notChannel
    case channelNotFound(String)
    case channelNotLive(NameSearch)
    case streamEnded
    case connectionLost
    case unexpected(String)

    /// Turns an error text of streamlink into a failure.
    public init(streamlinkError text: String) {
        let text = Self.clean(text)
        if text.contains("No plugin can handle URL") {
            self = .unsupportedSite
        } else if text.contains("No playable streams found") {
            self = .offline
        } else if text.contains("does not support protected videos") {
            self = .protectedVideo
        } else if text.contains("The specified stream(s)") && text.contains("could not be found") {
            self = .qualityGone
        } else {
            self = .streamlink(text)
        }
    }

    /// Why a live stream could not be resumed after all attempts.
    public init(reconnectError text: String) {
        self = Failure(streamlinkError: text) == .offline ? .streamEnded : .connectionLost
    }

    /// The last line that says something, without streamlink's "error:" prefixes.
    static func clean(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? ""
        return String(line.trimmingPrefix(/(?:\[[^\]]*\])*\s*(?:error:\s*)?/).prefix(400))
    }

    public var title: String {
        switch self {
        case .offline: return tr("The stream is offline", "Стрим сейчас не идёт")
        case .protectedVideo: return tr("This video can’t be played", "Это видео не открыть")
        case .unsupportedSite: return tr("This site is not supported", "Этот сайт не поддерживается")
        case .qualityGone: return tr("This quality is not available", "Это качество недоступно")
        case .streamlink: return tr("streamlink reported an error", "streamlink сообщил об ошибке")
        case .streamlinkMissing: return tr("streamlink was not found", "streamlink не найден")
        case .ffmpegMissing: return tr("ffmpeg was not found", "ffmpeg не найден")
        case .pythonMissing: return tr("Python was not found", "Python не найден")
        case .iinaMissing: return tr("IINA was not found", "IINA не найдена")
        case .iinaDidNotStart: return tr("IINA did not start", "IINA не запустилась")
        case .browserAccessDenied(let browser):
            return tr("No access to \(browser)", "Нет доступа к \(browser)")
        case .unsupportedBrowser: return tr("Can’t read the link from this app", "Не удаётся взять ссылку из этого приложения")
        case .noLink: return tr("There is no link in the tab", "Во вкладке нет ссылки")
        case .notWebLink: return tr("This is not a link or a channel name", "Это не ссылка и не ник")
        case .channelNotLive(let search): return tr("“\(search.name)” is not live", "«\(search.name)» сейчас не в эфире")
        case .notChannel: return tr("This is not a channel", "Это не канал")
        case .channelNotFound(let name): return tr("There is no channel “\(name)”", "Канала «\(name)» нет")
        case .streamEnded: return tr("The stream has ended", "Стрим закончился")
        case .connectionLost: return tr("The connection was lost", "Соединение потеряно")
        case .unexpected: return tr("Something went wrong", "Что-то пошло не так")
        }
    }

    public var message: String {
        switch self {
        case .offline:
            return tr("There is nothing to play on this page right now.", "На этой странице сейчас нечего воспроизводить.")
        case .protectedVideo:
            return tr("streamlink can play live streams from this site, but not protected videos.",
                      "streamlink умеет открывать с этого сайта прямые эфиры, но не защищённые видео.")
        case .unsupportedSite:
            return tr("streamlink can’t play videos from this page.", "streamlink не умеет открывать видео с этой страницы.")
        case .qualityGone:
            return tr("The stream no longer has it. Open the link again and choose another one.",
                      "У стрима его больше нет. Откройте ссылку ещё раз и выберите другое.")
        case .streamlink(let text):
            return text.isEmpty ? tr("It gave no details. See the log in ~/Library/Logs/Streamlink to IINA.",
                                     "Подробностей нет. Посмотрите журнал в ~/Library/Logs/Streamlink to IINA.") : text
        case .streamlinkMissing: return Self.install("brew install streamlink")
        case .ffmpegMissing: return Self.install("brew install ffmpeg")
        case .pythonMissing: return Self.install("brew install python")
        case .iinaMissing: return Self.install("brew install --cask iina")
        case .iinaDidNotStart:
            return tr("Try to open IINA by hand, then start the stream again.",
                      "Попробуйте открыть IINA вручную, а потом запустите стрим ещё раз.")
        case .browserAccessDenied(let browser):
            return tr("Turn on \(browser) for Streamlink to IINA in System Settings > Privacy & Security > Automation, then try again.",
                      "Включите \(browser) для Streamlink to IINA в «Системных настройках» > «Конфиденциальность и безопасность» > «Автоматизация» и попробуйте ещё раз.")
        case .unsupportedBrowser(let name):
            let app = name ?? tr("This app", "Это приложение")
            return tr("\(app) is not supported. Paste the link by hand.",
                      "\(app) не поддерживается. Вставьте ссылку вручную.")
        case .noLink(let browser):
            return tr("The front tab in \(browser) has no web page. Paste the link by hand.",
                      "В активной вкладке \(browser) нет веб-страницы. Вставьте ссылку вручную.")
        case .notWebLink:
            return tr("Paste a link, or type the name of a Twitch or Kick channel.", "Вставьте ссылку или введите ник на Twitch или Kick.")
        case .channelNotLive(let search): return search.summary
        case .notChannel:
            return tr("Only Twitch and Kick channels can be favorites.", "В избранное можно добавить только каналы Twitch и Kick.")
        case .channelNotFound:
            return tr("It was not found on Twitch or Kick. Check the spelling.", "Его нет ни на Twitch, ни на Kick. Проверьте, нет ли опечатки.")
        case .streamEnded:
            return tr("The channel is no longer live. If the streamer has a technical problem, you can wait until the stream is back.",
                      "Канал больше не ведёт эфир. Если у стримера сбой, можно подождать, пока стрим вернётся.")
        case .connectionLost:
            return tr("All attempts to reconnect to the stream failed. You can wait until it is available again.",
                      "Все попытки переподключиться к стриму не удались. Можно подождать, пока он снова станет доступен.")
        case .unexpected(let text): return text
        }
    }

    /// One line under the field, for what the user can correct there. nil: it needs a dialog.
    public var hint: String? {
        switch self {
        case .channelNotFound(let name): return tr("There is no “\(name)” on Twitch or Kick", "Канала «\(name)» нет ни на Twitch, ни на Kick")
        case .channelNotLive, .notWebLink, .notChannel: return title
        default: return nil
        }
    }

    private static func install(_ command: String) -> String {
        tr("Install it with Homebrew. Run this in Terminal:\n\n\(command)",
           "Установите через Homebrew. Выполните в Терминале:\n\n\(command)")
    }
}

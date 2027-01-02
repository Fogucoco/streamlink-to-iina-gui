import StreamCore
import SwiftUI

/// The list of favorite channels.
struct FavoritesView: View {
    @ObservedObject var model: FavoritesModel
    let play: (Channel) -> Void

    private static let maxHeight: CGFloat = 480

    var body: some View {
        Group {
            if model.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "star").font(.title2)
                    Text(tr("Favorite channels appear here.\nAdd one by name, or with the star in the stream window.",
                            "Здесь будут любимые каналы.\nДобавьте их по нику или звёздочкой\nв окне стрима."))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 120)
            } else if height > Self.maxHeight {
                ScrollView { rows }.frame(height: Self.maxHeight)
            } else {
                rows
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.13)))
        .onHover { model.isPointerInside = $0 }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(model.order, id: \.self) { channel in
                if let favorite = model.favorite(channel) {
                    if channel != model.order.first { Divider().padding(.leading, 65) }
                    FavoriteRow(favorite: favorite, status: model.infos[channel]?.status, now: model.checkedAt,
                                play: { play(channel) }, remove: { model.remove(channel) })
                }
            }
        }
    }

    private var height: CGFloat {
        model.order.reduce(0) { $0 + FavoriteRow.height(model.infos[$1]?.status) + 1 }
    }
}

struct FavoriteRow: View {
    let favorite: Favorite
    /// nil: not checked yet.
    let status: ChannelInfo.Status?
    let now: Date
    let play: () -> Void
    let remove: () -> Void
    @State private var isHovered = false

    static func height(_ status: ChannelInfo.Status?) -> CGFloat {
        if case .live = status { return 66 }
        return 52
    }

    private var live: ChannelInfo.Live? {
        if case .live(let live) = status { return live }
        return nil
    }
    /// Without an answer from the site, the stream may still be on.
    private var canPlay: Bool { live != nil || status == nil || status == .unknown }

    var body: some View {
        Button(action: play) { content }
            .buttonStyle(.plain)
            .allowsHitTesting(canPlay)
            .overlay(alignment: .trailing) { if isHovered { star } }
            .background(isHovered ? Color.primary.opacity(0.06) : .clear)
            .onHover { isHovered = $0 }
            .contextMenu {
                if canPlay { Button(tr("Play", "Смотреть"), action: play) }
                Button(tr("Open in Browser", "Открыть в браузере")) {
                    if let url = URL(string: favorite.channel.url) { NSWorkspace.shared.open(url) }
                }
                Divider()
                Button(tr("Remove from Favorites", "Убрать из избранного"), action: remove)
            }
    }

    private var content: some View {
        HStack(spacing: 13) {
            Avatar(url: favorite.avatar).saturation(live == nil ? 0 : 1).opacity(live == nil ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(favorite.name).fontWeight(live == nil ? .regular : .semibold)
                        .foregroundStyle(live == nil ? .secondary : .primary)
                    SiteName(platform: favorite.channel.platform, isLive: live != nil)
                }
                if let live {
                    if let game = live.game { Text(game).font(.callout) }
                    if let title = live.title { Text(title).font(.caption).foregroundStyle(.secondary).help(title) }
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Group {
                if isHovered && canPlay {
                    Image(systemName: "play.fill").foregroundStyle(Color.accentColor)
                } else if !isHovered {
                    StatusText(status: status, now: now)
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height(status))
        .contentShape(Rectangle())
    }

    private var star: some View {
        Button(action: remove) {
            Image(systemName: "star.fill").foregroundStyle(.yellow).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tr("Remove from Favorites", "Убрать из избранного"))
        .padding(.trailing, canPlay ? 32 : 6)
    }
}

/// The name of the site. It has a quiet color only while the channel is live.
struct SiteName: View {
    let platform: Channel.Platform
    let isLive: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(platform.name).font(.caption).foregroundStyle(isLive ? color : .secondary)
    }

    private var color: Color {
        switch (platform, scheme) {
        case (.twitch, .dark): return Color(red: 0.616, green: 0.565, blue: 0.729)
        case (.twitch, _): return Color(red: 0.475, green: 0.412, blue: 0.612)
        case (.kick, .dark): return Color(red: 0.529, green: 0.643, blue: 0.525)
        case (.kick, _): return Color(red: 0.361, green: 0.498, blue: 0.361)
        }
    }
}

private struct StatusText: View {
    let status: ChannelInfo.Status?
    let now: Date
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch status {
        case .live(let live):
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 5) {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    if let viewers = live.viewersText {
                        Text(viewers).monospacedDigit()
                    } else {
                        Image(systemName: "eye.slash").foregroundStyle(.secondary)
                            .help(tr("The streamer hides the number of viewers", "Стример скрывает число зрителей"))
                            .accessibilityLabel(tr("Viewers hidden", "Число зрителей скрыто"))
                    }
                }
                if let duration = live.duration(at: now) { Text(duration).font(.caption).foregroundStyle(.secondary) }
            }
        case .offline: quiet(tr("Offline", "Офлайн"))
        case .banned(let permanently):
            Text(permanently ? tr("Banned permanently", "В бане навсегда") : tr("Banned", "В бане"))
                .font(.callout).foregroundStyle(red.opacity(0.75))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(red.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
        case .missing: quiet(tr("Doesn’t exist", "Не существует"))
        case .unavailable: quiet(tr("Not available", "Недоступен"))
        case .unknown: Label(tr("No answer", "Нет ответа"), systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
        case nil: ProgressView().controlSize(.small)
        }
    }

    private func quiet(_ text: String) -> some View { Text(text).foregroundStyle(.secondary) }

    private var red: Color {
        scheme == .dark ? Color(red: 0.839, green: 0.439, blue: 0.416) : Color(red: 0.722, green: 0.259, blue: 0.235)
    }
}

private struct Avatar: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.fill").font(.system(size: 18)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.gray)
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

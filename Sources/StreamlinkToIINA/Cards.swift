import StreamCore
import SwiftUI

// The parts that all windows are made of.

/// A white box with a thin border.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.13)))
    }
}

/// The margins and the width of a window.
struct WindowBody<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(20)
            .frame(width: 400)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What a window says about its stream: a channel as in the favorites, or the title of a page.
struct Caption: Equatable {
    var name: String
    var detail: String?
    var channel: Channel?
    var avatar: URL?
    /// Instead of the picture of a channel.
    var icon = "play.rectangle"
}

/// Always equally high, because the title arrives later and the buttons must not move.
struct CaptionView<Trailing: View>: View {
    let caption: Caption
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if caption.channel != nil {
                Avatar(url: caption.avatar)
            } else {
                Image(systemName: caption.icon).font(.system(size: 18)).foregroundStyle(.secondary)
                    .frame(width: 40, height: 40).background(Color.primary.opacity(0.07), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(caption.name).fontWeight(.semibold).lineLimit(caption.channel == nil ? 2 : 1).help(caption.name)
                    if let channel = caption.channel { SiteName(platform: channel.platform, isLive: true).fixedSize() }
                }
                if let detail = caption.detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(detail)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(height: 42)
    }
}

extension CaptionView where Trailing == EmptyView {
    init(caption: Caption) { self.init(caption: caption) { EmptyView() } }
}

/// One line of a card: what is happening, or what has to happen.
struct StepRow: View {
    enum State { case done, busy, next, warning, over }
    let state: State
    let text: String
    var detail: String?

    var body: some View {
        HStack(spacing: 11) {
            icon.font(.system(size: 19)).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(text).fontWeight(state == .next ? .regular : .medium).foregroundStyle(state == .next ? .secondary : .primary)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
            }
            .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .done ? tr("Done", "Готово") : "")
    }

    @ViewBuilder private var icon: some View {
        switch state {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .busy: ProgressView().controlSize(.small)
        case .next: Image(systemName: "circle.dashed").foregroundStyle(.tertiary)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .over: Image(systemName: "moon.zzz.fill").foregroundStyle(.secondary)
        }
    }
}

/// Between the rows of a card. It begins where their texts do.
struct RowDivider: View {
    var inset: CGFloat = 47
    var body: some View { Divider().padding(.leading, inset) }
}

/// The bar at the bottom of a card.
struct CardBar: View {
    /// From 0 to 1 for each part.
    let parts: [Double]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(parts.indices, id: \.self) { index in
                GeometryReader { space in
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(Color.accentColor).frame(width: space.size.width * min(1, max(0, parts[index])))
                }
            }
        }
        .frame(height: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .accessibilityHidden(true)      // the text above has the same numbers
    }
}

struct Avatar: View {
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

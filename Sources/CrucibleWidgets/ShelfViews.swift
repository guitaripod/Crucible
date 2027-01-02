#if os(iOS)
import CrucibleShelf
import ImageIO
import SwiftUI
import WidgetKit

/// The widget in every size. The Home Screen sizes are made of the titles' own pictures edge to edge; the Lock Screen has words
/// and a bar.
struct ShelfView: View {
    let content: WidgetShelf.Content
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch content {
        case .titles(let titles): shelf(titles)
        case .unopened: NoticeView(symbol: "play.tv", text: "Open Crucible to see what you are watching here.", link: nil)
        case .nothing: NoticeView(symbol: "play.tv", text: "Nothing under way. What you start in Crucible shows up here.", link: nil)
        case .locked: NoticeView(symbol: "lock.fill", text: "This widget is part of Crucible Pro.", link: OutsideLinks.widgets)
        }
    }

    @ViewBuilder
    private func shelf(_ titles: [WidgetShelf.Title]) -> some View {
        if let first = titles.first {
            switch family {
            case .accessoryInline: inline(first)
            case .accessoryCircular: RingView(title: first)
            case .accessoryRectangular: LineView(title: first)
            case .systemMedium: MediumShelf(titles: titles)
            case .systemLarge: TallShelf(titles: titles, rows: 3)
            case .systemExtraLarge: WideShelf(titles: titles)
            case .systemSmall: TitleCard(title: first, style: .hero).widgetURL(first.link).containerBackground(for: .widget) { Color.black }
            default: TallShelf(titles: titles, rows: 5)
            }
        }
    }

    private func inline(_ title: WidgetShelf.Title) -> some View {
        Label([title.name, title.time].compactMap { $0 }.joined(separator: " · "), systemImage: "play.fill")
            .widgetURL(title.link)
            .containerBackground(for: .widget) { Color.clear }
    }
}

/// One title large and the next two beside it; alone, a title takes the whole widget.
private struct MediumShelf: View {
    let titles: [WidgetShelf.Title]

    var body: some View {
        GeometryReader { space in
            HStack(spacing: Measure.seam) {
                LinkedCard(title: titles[0], style: .hero)
                    .frame(width: titles.count > 1 ? space.size.width * 0.6 : space.size.width)
                if titles.count > 1 {
                    VStack(spacing: Measure.seam) {
                        ForEach(titles.dropFirst().prefix(2)) { LinkedCard(title: $0, style: .small) }
                    }
                }
            }
        }
        .containerBackground(for: .widget) { Color.black }
    }
}

/// One title large and up to `rows` more below it.
private struct TallShelf: View {
    let titles: [WidgetShelf.Title]
    let rows: Int

    var body: some View {
        VStack(spacing: 0) {
            LinkedCard(title: titles[0], style: .wide)
            if titles.count > 1 { TitleRows(titles: Array(titles.dropFirst().prefix(rows))) }
        }
        .containerBackground(for: .widget) { Measure.canvas }
    }
}

private struct WideShelf: View {
    let titles: [WidgetShelf.Title]

    var body: some View {
        GeometryReader { space in
            HStack(spacing: 0) {
                LinkedCard(title: titles[0], style: .wide)
                    .frame(width: titles.count > 1 ? space.size.width * 0.55 : space.size.width)
                if titles.count > 1 { TitleRows(titles: Array(titles.dropFirst().prefix(5))) }
            }
        }
        .containerBackground(for: .widget) { Measure.canvas }
    }
}

/// Which episode it is, or the film's year, and how much is left. A long episode name gives way to the time; a short line has the
/// time alone.
private struct DetailLine: View {
    let title: WidgetShelf.Title
    var isShort = false

    var body: some View {
        HStack(spacing: 0) {
            if let detail = title.detail, !isShort || title.time == nil { Text(detail) }
            if let time = title.time { Text(isShort || title.detail == nil ? time : " · \(time)").layoutPriority(1) }
        }
        .lineLimit(1)
    }
}

private struct TitleRows: View {
    let titles: [WidgetShelf.Title]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(titles) { title in
                Link(destination: title.link) { row(title) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func row(_ title: WidgetShelf.Title) -> some View {
        HStack(spacing: 12) {
            Picture(title: title, width: 300)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                DetailLine(title: title).font(.caption).foregroundStyle(.white.opacity(0.65))
                if let progress = title.progress { ProgressLine(progress: progress).padding(.top, 2) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LinkedCard: View {
    let title: WidgetShelf.Title
    let style: TitleCard.Style

    var body: some View {
        Link(destination: title.link) { TitleCard(title: title, style: style) }
    }
}

/// A title's picture with its name on it.
private struct TitleCard: View {
    enum Style {
        /// A hero with room for the episode beside the time left.
        case wide
        case hero
        case small
    }

    let title: WidgetShelf.Title
    let style: Style

    var body: some View {
        Color.clear
            .overlay { Picture(title: title, width: style == .small ? 400 : 800) }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) { words.padding(style == .small ? 10 : 14) }
            .clipped()
            .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: style == .small ? 2 : 3) {
            Text(title.name)
                .font(style == .small ? .caption.weight(.semibold) : .headline)
                .lineLimit(style == .small ? 1 : 2)
                .foregroundStyle(.white)
            if style != .small {
                DetailLine(title: title, isShort: style == .hero).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.8))
            }
            if let progress = title.progress { ProgressLine(progress: progress).padding(.top, 2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProgressLine: View {
    let progress: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(.white.opacity(0.3))
                .overlay(alignment: .leading) {
                    Capsule().fill(Measure.accent).frame(width: max(space.size.height, space.size.width * progress)).widgetAccentable()
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// The picture the app left for a title, read no larger than it is drawn, or a dusk of the app's own colours where there is none.
private struct Picture: View {
    let title: WidgetShelf.Title
    let width: Int

    var body: some View {
        if let picture = loaded {
            fullColour(Image(decorative: picture, scale: 1).resizable()).scaledToFill()
        } else {
            Measure.dusk
        }
    }

    private var loaded: CGImage? {
        guard let url = title.picture.flatMap(WidgetShelfStore.shared.picture(named:)), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: width, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// A tinted or clear Home Screen paints pictures in one colour unless they ask to stay as they are.
    @ViewBuilder
    private func fullColour(_ image: Image) -> some View {
        if #available(iOS 18.0, *) { image.widgetAccentedRenderingMode(.fullColor) } else { image }
    }
}

private struct RingView: View {
    let title: WidgetShelf.Title

    var body: some View {
        Gauge(value: title.progress ?? 0) { Image(systemName: "play.fill") } currentValueLabel: { Image(systemName: "play.fill") }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetURL(title.link)
            .accessibilityLabel(title.name)
            .containerBackground(for: .widget) { Color.clear }
    }
}

private struct LineView: View {
    let title: WidgetShelf.Title

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.name).font(.headline).widgetAccentable()
            Text(title.time ?? title.detail ?? title.eyebrow).font(.subheadline).foregroundStyle(.secondary)
            if let progress = title.progress { ProgressView(value: progress).tint(.primary) }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(title.link)
        .containerBackground(for: .widget) { Color.clear }
    }
}

/// What the widget says when it has no titles to show.
private struct NoticeView: View {
    let symbol: String
    let text: LocalizedStringKey
    let link: URL?
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryInline, .accessoryCircular: Image(systemName: symbol)
            case .accessoryRectangular: Text(text).font(.caption)
            default: notice
            }
        }
        .widgetURL(link)
        .containerBackground(for: .widget) { Measure.dusk }
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Measure.accent).widgetAccentable()
            Spacer(minLength: 0)
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.9)).minimumScaleFactor(0.8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private enum Measure {
    static let seam: CGFloat = 2
    static let accent = Color(red: 1.0, green: 0.62, blue: 0.04)
    static let canvas = Color(red: 0.094, green: 0.094, blue: 0.094)
    static let dusk = LinearGradient(colors: [Color(red: 0.55, green: 0.24, blue: 0.06), Color(red: 0.11, green: 0.10, blue: 0.13)], startPoint: .topTrailing, endPoint: .bottomLeading)
}
#endif

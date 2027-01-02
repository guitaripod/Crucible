#if os(iOS)
import CrucibleShelf
import SwiftUI
import WidgetKit

/// What the viewer is in the middle of, on the Home Screen, the Lock Screen, in StandBy and on the desktop. A tap on a title plays
/// it. Everything here was written by the app (`WidgetShelf`): the widget asks no server and wakes no radio.
struct ContinueWatchingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShelf.widgetKind, provider: ShelfProvider()) { entry in
            ShelfView(content: entry.content)
        }
        .configurationDisplayName("Continue Watching")
        .description("What you are watching, one tap away.")
        .supportedFamilies(Self.sizes)
        .contentMarginsDisabled()
    }

    private static var sizes: [WidgetFamily] {
        var sizes: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline]
        if #available(iOS 27.0, *) { sizes.append(.systemExtraLargePortrait) }
        return sizes
    }
}

struct ShelfEntry: TimelineEntry {
    let date: Date
    let content: WidgetShelf.Content
}

struct ShelfProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShelfEntry {
        ShelfEntry(date: .now, content: .titles(WidgetShelf.samples))
    }

    /// The gallery shows the viewer's own titles when there are any, and made-up ones otherwise.
    func getSnapshot(in context: Context, completion: @escaping (ShelfEntry) -> Void) {
        let content = WidgetShelf.content(of: WidgetShelfStore.shared.load(), at: .now)
        if case .titles = content { return completion(ShelfEntry(date: .now, content: content)) }
        completion(ShelfEntry(date: .now, content: context.isPreview ? .titles(WidgetShelf.samples) : content))
    }

    /// The app says when something changed, so the only moment to plan for is the end of a Pro Week.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShelfEntry>) -> Void) {
        let shelf = WidgetShelfStore.shared.load(), now = Date.now
        let moments = [now] + [shelf?.end].compactMap { $0 }.filter { $0 > now }
        completion(Timeline(entries: moments.map { ShelfEntry(date: $0, content: WidgetShelf.content(of: shelf, at: $0)) }, policy: .never))
    }
}

extension WidgetShelf {
    static var samples: [Title] {
        let names = ["The Lighthouse", "Ember Docks", "Glass Harbour", "Night Ferry"]
        return zip(names, [0.35, 0.7, 0.15, 0.5]).map { name, progress in
            Title(id: name, link: OutsideLinks.resume, eyebrow: "", name: name, detail: nil, time: nil, progress: progress, picture: nil)
        }
    }
}
#endif

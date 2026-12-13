import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The cards web video draws: a video with its length in the corner and how far the viewer is in it, a playlist, and a
/// channel as its round picture.
@MainActor
enum WebCards {
    static let prefix = "web."

    /// The card of `entry`, with the viewer's progress in it from their library. `showsChannel` leaves the channel off
    /// the second line on a channel's own page; a shelf's card carries its views and age over the picture, a grid's
    /// (`inGrid`), which draws nothing there, on the second line. `upright` shows a Short's own upright picture. A
    /// download in flight takes the card over: its ring, its phase in place of the duration, and its speed and time left.
    /// `togglesWatched` offers the hover check in the artwork's corner, for the rows whose videos can be marked watched
    /// there.
    static func card(_ entry: WebEntry, showsChannel: Bool = true, inGrid: Bool = false, upright: Bool = false,
                     togglesWatched: Bool = false) -> CardItem {
        let watch = WebService.shared.library.watch(of: entry.id)
        let facts = WebFormatting.facts(entry)
        let second = inGrid ? (showsChannel ? WebFormatting.byline(entry) : facts) : (showsChannel ? entry.channel : facts)
        let artwork = upright ? WebArtwork.url(entry.shortThumbnailCandidates(sharp: false)).map(ArtworkSource.url) : WebArtwork.source(for: entry)
        var card = CardItem(id: prefix + entry.id, artwork: artwork, title: entry.title,
                            subtitle: second, detail: inGrid || !showsChannel ? nil : facts,
                            progress: watch.flatMap { $0.isFinished ? nil : $0.progress }, isWatched: watch?.isFinished ?? false,
                            placeholderSymbol: entry.kind == .channel ? "person.crop.circle" : "play.rectangle")
        switch entry.kind {
        case .video:
            if entry.isLive {
                card.badgeText = String(localized: "LIVE", comment: "Badge on a web video that is being broadcast now")
            } else if let duration = entry.duration, duration > 0 {
                card.badgeText = Formatters.timestamp(duration)
            }
        case .playlist:
            card.badgeText = String(localized: "Playlist", comment: "Badge on a card that opens a web playlist")
            card.primarySymbol = "list.bullet"
        case .channel:
            card.primarySymbol = "person.crop.circle"
        }
        if let running = WebDownloads.shared.progress(of: entry.id) {
            card.download = download(running)
            card.badgeText = nil
        }
        card.canToggleWatched = togglesWatched && entry.kind == .video
        return card
    }

    /// A running download as a card shows it: its phase, its share, and the line under it.
    private static func download(_ progress: DownloadProgress) -> CardItem.Download {
        let phase: CardItem.Download.Phase
        switch progress.phase {
        case .downloading: phase = .downloading
        case .finishing: phase = .finishing
        case .converting: phase = .converting
        }
        return CardItem.Download(phase: phase, fraction: progress.fraction, detail: detail(speed: progress.speed, eta: progress.eta))
    }

    /// "12.4 MiB/s · 00:42 left", or whichever half the download has told us so far.
    private static func detail(speed: String?, eta: String?) -> String? {
        let left = eta.map { String(localized: "\($0) left", comment: "A web video's download: how long is left, as in \"00:42 left\"") }
        let parts = [speed, left].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The card of a Short on a shelf: upright, nine by sixteen, a third wider than a poster, its title on two lines.
    static var shortStyle: CardStyle {
        var style = CardStyle.poster
        style.itemWidth = (style.itemWidth * 1.3).rounded()
        style.artworkSize = Size(width: style.itemWidth, height: (style.itemWidth * 16 / 9).rounded())
        style.titleLines = 2
        style.scrimsArtwork = true
        return style
    }

    /// The YouTube page's lead rows: thumbnails 2.6 times an episode's width, so about five fill a 4K screen and each
    /// sells itself, with why it was picked above a headline-sized title.
    static var spotlightStyle: CardStyle {
        var style = scaled(.episode, by: 2.6)
        style.showsEyebrow = true
        style.captionScale = 1.5
        return style
    }

    /// The YouTube page's other video rows: thumbnails 1.6 times an episode's width, a fifth larger caption on two lines, no eyebrow.
    static var videoStyle: CardStyle {
        var style = scaled(.episode, by: 1.6)
        style.showsEyebrow = false
        style.captionScale = 1.2
        return style
    }

    /// `base` with its artwork and width grown by `factor`.
    private static func scaled(_ base: CardStyle, by factor: Float) -> CardStyle {
        var style = base
        style.itemWidth = (base.itemWidth * factor).rounded()
        style.artworkSize = Size(width: style.itemWidth, height: (base.artworkSize.height * factor).rounded())
        return style
    }

    /// A followed channel as a round card.
    static func card(_ channel: WebChannel) -> CardItem {
        var card = CardItem(id: prefix + "channel." + channel.id, artwork: WebArtwork.source(channel.avatar), title: channel.title, placeholderSymbol: "person.crop.circle")
        let gradient = CastAvatar.gradient(for: channel.title)
        card.monogram = CardItem.Monogram(initials: DetailFormat.initials(channel.title), top: Color(hex: gradient.start), bottom: Color(hex: gradient.end))
        card.canToggleWatched = false
        return card
    }
}

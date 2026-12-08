import CrucibleUI
import Foundation
import Kiln

/// The Downloads page with fixture content: two videos arriving, one at 42 per cent and one converting, over six videos
/// already saved to this computer. Every picture is one of the gallery's own backdrops, which the capture preloads.
@MainActor
final class GalleryDownloads: View {
    let page: DownloadsPage

    override init(frame: Rect = .zero) {
        page = DownloadsPage(model: Self.model)
        super.init(frame: frame)
        addSubview(page)
    }

    override var preferredFocusView: View? { page.preferredFocusView }

    override func layoutSubviews() {
        page.frame = bounds
    }

    /// The fixture model: a settled summary, the two steps a download passes through that have something to say, and the
    /// landscape cards of what is already on the computer.
    static var model: DownloadsPageModel {
        DownloadsPageModel(
            title: "Downloads",
            summary: "2 arriving · 8.6 GB on this computer",
            activeTitle: "Arriving",
            active: [
                .init(id: "arriving-salt-flats", artwork: .url(GalleryArt.url("backdrop", "salt-flats")), title: "Salt Flats",
                      subtitle: "Channel Four Documentaries", phase: .downloading, fraction: 0.42, detail: "12.4 MiB/s · 00:42 left"),
                .init(id: "arriving-neon", artwork: .url(GalleryArt.url("backdrop", "neon")), title: "Neon Tides",
                      subtitle: "Harbour District", phase: .converting, detail: "Re-encoding to MP4"),
            ],
            completedTitle: "On This Computer",
            completed: [
                CardItem(id: "saved-lighthouse", artwork: .url(GalleryArt.url("backdrop", "the-last-lighthouse")),
                         title: "The Last Lighthouse", subtitle: "1.8 GB · Yesterday"),
                CardItem(id: "saved-orchard", artwork: .url(GalleryArt.url("backdrop", "winter-orchard")),
                         title: "Winter Orchard", subtitle: "1.2 GB · Tuesday"),
                CardItem(id: "saved-tides", artwork: .url(GalleryArt.url("backdrop", "neon-tides")),
                         title: "Neon Tides: The Long Night", subtitle: "2.1 GB · Monday"),
                CardItem(id: "saved-ember", artwork: .url(GalleryArt.url("backdrop", "ember-run")),
                         title: "Ember Run", subtitle: "1.6 GB · Last Week"),
                CardItem(id: "saved-keeper", artwork: .url(GalleryArt.url("backdrop", "lighthouse")),
                         title: "The Keeper's Winter", subtitle: "890 MB · Last Week"),
                CardItem(id: "saved-dusk", artwork: .url(GalleryArt.url("backdrop", "ember")),
                         title: "Embers at Dusk", subtitle: "1.1 GB · 2 Weeks Ago"),
            ],
            emptyTitle: "No Downloads Yet",
            emptyMessage: "Videos you save from the web show up here, ready to play offline."
        )
    }
}

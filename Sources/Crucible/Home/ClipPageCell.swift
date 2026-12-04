import AVFoundation
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import UIKit

/// A view whose layer is an `AVPlayerLayer`, so the picture follows the view's size.
final class ClipVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }
}

/// One page of Clips: the scene over its title's artwork, what it is and where it comes from, and the way to play the whole
/// title from the moment on screen. A tall page stacks the words under the picture; a wide one lays them over its foot.
final class ClipPageCell: UICollectionViewCell {
    struct Actions {
        var play: () -> Void
        var details: () -> Void
    }

    private static let maxVideoWidth: CGFloat = 1100
    private static let maxInfoWidth: CGFloat = 640
    private let artView = UIImageView()
    private let shade = UIView()
    private let videoView = ClipVideoView()
    private let scrim = ScrimView()
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let playButton = ThemeButton.primary(title: ClipsCopy.playFromHere, symbol: "play.fill")
    private let detailsButton = ThemeButton.icon(symbol: "info", label: String(localized: "Details"))
    private let infoStack = UIStackView()
    private var imageTask: Task<Void, Never>?
    private var artPath: String?
    private var actions: Actions?
    private(set) var clipID: String?
    /// The room the controller's own chrome and the screen's edges take, which the page keeps its words out of.
    var chrome: UIEdgeInsets = .zero {
        didSet { if chrome != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        contentView.clipsToBounds = true
        artView.contentMode = .scaleAspectFill
        artView.clipsToBounds = true
        shade.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        videoView.playerLayer.videoGravity = .resizeAspect
        videoView.clipsToBounds = true
        videoView.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        progressView.progressTintColor = Theme.Color.accent
        progressView.trackTintColor = UIColor.white.withAlphaComponent(0.18)
        progressView.isAccessibilityElement = false
        buildInfo()
        [artView, shade, videoView, scrim, progressView, infoStack].forEach(contentView.addSubview)
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        videoView.playerLayer.player = nil
        progressView.progress = 0
    }

    private func buildInfo() {
        eyebrowLabel.font = Theme.Font.scaled(.footnote, 13, .bold, maximum: 20)
        eyebrowLabel.textColor = Theme.Color.accent
        titleLabel.font = Theme.Font.scaled(.title1, 28, .bold, maximum: 40)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        metaLabel.font = Theme.Font.scaled(.subheadline, 15, .regular, maximum: 24)
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        metaLabel.numberOfLines = 2
        [eyebrowLabel, titleLabel, metaLabel].forEach { $0.adjustsFontForContentSizeCategory = true }
        playButton.accessibilityIdentifier = "clips.play"
        detailsButton.accessibilityIdentifier = "clips.details"
        playButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        playButton.titleLabel?.adjustsFontSizeToFitWidth = true
        playButton.titleLabel?.minimumScaleFactor = 0.7
        playButton.addAction(UIAction { [weak self] _ in self?.actions?.play() }, for: .primaryActionTriggered)
        detailsButton.addAction(UIAction { [weak self] _ in self?.actions?.details() }, for: .primaryActionTriggered)
        let buttons = UIStackView(arrangedSubviews: [playButton, detailsButton])
        buttons.spacing = Theme.Space.s
        buttons.alignment = .center
        infoStack.axis = .vertical
        infoStack.alignment = .fill
        infoStack.spacing = Theme.Space.xs
        [eyebrowLabel, titleLabel, metaLabel, buttons].forEach(infoStack.addArrangedSubview)
        infoStack.setCustomSpacing(Theme.Space.m, after: metaLabel)
    }

    func configure(_ clip: LibraryClip, actions: Actions) {
        clipID = clip.id
        self.actions = actions
        accessibilityIdentifier = "clips.page.\(clip.id)"
        let model = HomeCardModel(item: clip.item, bucket: Self.bucket(for: clip.origin), layout: .landscape)
        eyebrowLabel.text = ClipsCopy.origin(clip.origin).localizedUppercase
        eyebrowLabel.accessibilityLabel = ClipsCopy.origin(clip.origin)
        titleLabel.text = model.title
        metaLabel.text = [model.subtitle, model.trailingText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        loadArt(clip.item.art ?? clip.item.grandparentArt ?? model.imagePath)
        setNeedsLayout()
    }

    /// Puts `player` on this page. Its progress reaches the page only while the page still shows its clip.
    func attach(_ player: ClipPlayer?) {
        guard let player, player.clip.id == clipID else {
            videoView.playerLayer.player = nil
            return
        }
        if videoView.playerLayer.player !== player.player { videoView.playerLayer.player = player.player }
        let id = player.clip.id
        player.onProgress = { [weak self] fraction in
            guard let self, self.clipID == id else { return }
            self.progressView.setProgress(Float(fraction), animated: false)
        }
    }

    /// The row of Home whose card wording fits where the clip comes from.
    private static func bucket(for origin: LibraryClip.Origin) -> HomeBucket {
        switch origin {
        case .leftOff: .continueWatching
        case .nextEpisode: .upNext
        case .unwatched: .recentlyAdded
        }
    }

    private func loadArt(_ path: String?) {
        guard path != artPath else { return }
        artPath = path
        imageTask?.cancel()
        artView.image = nil
        guard let path else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadBackdrop(path: path, width: 1280)
            guard !Task.isCancelled, let self, self.artPath == path else { return }
            self.artView.image = image
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        artView.frame = bounds
        shade.frame = bounds
        let area = bounds.inset(by: chrome)
        let margin = Theme.Space.m
        let crease = FoldRegion.division(in: contentView)
        let infoWidth = Self.infoWidth(in: area, margin: margin, crease: crease)
        let infoHeight = infoStack.systemLayoutSizeFitting(
            CGSize(width: infoWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        let videoWidth = min(area.width, Self.maxVideoWidth)
        let videoHeight = (videoWidth * 9 / 16).rounded()
        let gap = Theme.Space.l
        if let crease, FoldRegion.isHorizontal(crease) {
            layOutAround(crease, in: area, info: CGSize(width: infoWidth, height: infoHeight), gap: gap)
        } else if area.height >= videoHeight + gap + infoHeight {
            layOutStacked(in: area, video: CGSize(width: videoWidth, height: videoHeight), info: CGSize(width: infoWidth, height: infoHeight), gap: gap)
        } else {
            layOutOverlaid(in: area, bounds: bounds, info: CGSize(width: infoWidth, height: infoHeight))
        }
        progressView.frame = CGRect(x: videoView.frame.minX, y: videoView.frame.maxY - 3, width: videoView.frame.width, height: 3)
    }

    /// How wide the words may run: the page less its margins, never wider than reads well, and in the book pose never
    /// across the crease, which is a gap in the display rather than a margin.
    private static func infoWidth(in area: CGRect, margin: CGFloat, crease: CGRect?) -> CGFloat {
        let width = min(area.width - margin * 2, maxInfoWidth)
        guard let crease, !FoldRegion.isHorizontal(crease), crease.minX > area.minX + margin else { return width }
        return min(width, crease.minX - area.minX - margin * 2)
    }

    /// The picture over the crease and the words under it, for a device folded like a laptop: the picture keeps to the
    /// half that faces the viewer and the controls to the half that rests on the table, the crease between them.
    private func layOutAround(_ crease: CGRect, in area: CGRect, info: CGSize, gap: CGFloat) {
        let above = CGRect(x: area.minX, y: area.minY, width: area.width, height: max(crease.minY - gap - area.minY, 0))
        let fitted = AVMakeRect(aspectRatio: CGSize(width: 16, height: 9), insideRect: above).integral
        videoView.frame = fitted.offsetBy(dx: 0, dy: above.maxY - fitted.maxY)
        videoView.layer.cornerRadius = fitted.width < area.width - 1 ? Theme.cornerRadiusLarge : 0
        let top = min(crease.maxY + gap, area.maxY - info.height)
        infoStack.frame = CGRect(x: area.minX + Theme.Space.m, y: top, width: info.width, height: info.height)
        scrim.isHidden = true
    }

    /// The picture across the page with the words under it: the picture centred on the page where there is room, which
    /// brings the words down towards the thumb, and the pair raised as one where there is not.
    private func layOutStacked(in area: CGRect, video: CGSize, info: CGSize, gap: CGFloat) {
        let total = video.height + gap + info.height
        let centred = contentView.bounds.midY - video.height / 2
        let top = min(max(centred, area.minY), area.maxY - total)
        videoView.frame = CGRect(x: area.midX - video.width / 2, y: top, width: video.width, height: video.height)
        videoView.layer.cornerRadius = video.width < area.width - 1 ? Theme.cornerRadiusLarge : 0
        infoStack.frame = CGRect(x: videoView.frame.minX + (video.width < area.width ? 0 : Theme.Space.m), y: videoView.frame.maxY + gap, width: info.width, height: info.height)
        scrim.isHidden = true
    }

    /// The picture as large as the page allows, with the words over its foot behind a scrim, for a page too short to stack.
    private func layOutOverlaid(in area: CGRect, bounds: CGRect, info: CGSize) {
        videoView.frame = AVMakeRect(aspectRatio: CGSize(width: 16, height: 9), insideRect: bounds).integral
        videoView.layer.cornerRadius = 0
        scrim.isHidden = false
        scrim.frame = CGRect(x: 0, y: bounds.height * 0.35, width: bounds.width, height: bounds.height * 0.65)
        infoStack.frame = CGRect(x: area.minX + Theme.Space.m, y: area.maxY - info.height - Theme.Space.m, width: info.width, height: info.height)
    }
}

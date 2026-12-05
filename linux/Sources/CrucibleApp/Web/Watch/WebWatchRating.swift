import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The signed-in account's rating of the video playing, and its likes and dislikes. A press shows at once and is sent
/// after; presses made while one is on its way go when it lands, and a send that fails puts back what the site last took.
/// The counts shown are the ones read, moved by how the viewer's rating differs from the one the site had when they were.
@MainActor
final class WebWatchRating {
    private(set) var videoID: String?
    /// The account's rating, or nil while it is read or when no account is signed in.
    private(set) var rating: WebRating?
    private(set) var isSignedOut = false

    var onChange: (() -> Void)?
    var onMessage: ((String) -> Void)?

    /// The rating the site had when the counts were read, and the last one it took.
    private var initial: WebRating?
    private var confirmed: WebRating?
    private var reportedLikes: Int?
    private var archived = WebVotes(likes: nil, dislikes: nil)
    private var loadTask: Task<Void, Never>?
    private var votesTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?

    isolated deinit {
        loadTask?.cancel()
        votesTask?.cancel()
    }

    var votes: WebVotes {
        let read = WebVotes(likes: reportedLikes ?? archived.likes, dislikes: archived.dislikes)
        guard let initial, let rating else { return read }
        return read.rerated(from: initial, to: rating)
    }

    /// Follows the video playing: a new one reads its rating and counts afresh, the same one only takes the likes yt-dlp
    /// read, which are exact where the archive's are not.
    func show(_ entry: WebEntry, likes: Int?) {
        let id = entry.isLive ? nil : WebLink.youTubeVideoID(in: entry.url)
        if id == videoID {
            if let likes, likes != reportedLikes {
                reportedLikes = likes
                onChange?()
            }
            return
        }
        loadTask?.cancel()
        votesTask?.cancel()
        videoID = id
        rating = nil
        initial = nil
        confirmed = nil
        isSignedOut = false
        reportedLikes = likes
        archived = WebVotes(likes: nil, dislikes: nil)
        onChange?()
        guard let id else { return }
        loadTask = Task { [weak self] in
            let outcome: Result<WebRating, any Error>
            do {
                outcome = .success(try await WebService.shared.rating(of: id))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled, self.videoID == id else { return }
            switch outcome {
            case .success(let rating):
                self.rating = rating
                self.initial = rating
                self.confirmed = rating
            case .failure(let error):
                self.isSignedOut = Self.meansSignedOut(error)
                MidgarLog.notice("The rating of \(id) could not be read: \(error)", category: .networking)
            }
            self.onChange?()
        }
        votesTask = Task { [weak self] in
            let read = try? await ReturnYouTubeDislike.votes(of: id)
            guard let self, !Task.isCancelled, self.videoID == id, let read else { return }
            self.archived = read
            self.onChange?()
        }
    }

    /// The viewer pressed Like or Dislike: the same press again takes the rating back.
    func press(_ pressed: WebRating) {
        guard videoID != nil else { return }
        guard let current = rating else {
            onMessage?(isSignedOut ? WebWatchCopy.signInToRate : WebWatchCopy.ratingLoading)
            return
        }
        rating = current.pressing(pressed)
        onChange?()
        send()
    }

    private func send() {
        guard sendTask == nil, let id = videoID, let wanted = rating, wanted != confirmed else { return }
        sendTask = Task { [weak self] in
            let outcome: Result<Void, any Error>
            do {
                try await WebService.shared.rate(id, wanted)
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            guard let self else { return }
            self.sendTask = nil
            guard self.videoID == id else { return }
            switch outcome {
            case .success:
                self.confirmed = wanted
                self.send()
            case .failure(let error):
                MidgarLog.notice("Rating \(id) \(wanted.rawValue) failed: \(error)", category: .networking)
                self.isSignedOut = Self.meansSignedOut(error)
                self.rating = self.isSignedOut ? nil : self.confirmed
                self.onChange?()
                self.onMessage?(self.isSignedOut ? WebWatchCopy.signInToRate : WebWatchCopy.ratingFailed)
            }
        }
    }

    private static func meansSignedOut(_ error: any Error) -> Bool {
        if case YouTubeError.signedOut = error { return true }
        if case YtDlpError.cookiesUnreadable = error { return true }
        return false
    }
}

extension WebService {
    /// The signed-in account's rating of a YouTube video, reading the browser's cookies afresh once when they no longer sign in.
    func rating(of videoID: String) async throws -> WebRating {
        do {
            return try await YouTubeRatings(cookies: accountCookieJar(fresh: false)).rating(of: videoID)
        } catch YouTubeError.signedOut {
            return try await YouTubeRatings(cookies: accountCookieJar(fresh: true)).rating(of: videoID)
        }
    }

    func rate(_ videoID: String, _ rating: WebRating) async throws {
        try await YouTubeRatings(cookies: accountCookieJar(fresh: false)).rate(videoID, rating)
    }
}

/// Like and Dislike on the watch bar: one pill, each half with its thumb and count, the account's own rating lit.
@MainActor
final class WebWatchRatingView: View {
    var onPress: ((WebRating) -> Void)?

    private let like = WebWatchVoteButton(rating: .like)
    private let dislike = WebWatchVoteButton(rating: .dislike)

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        like.onPress = { [weak self] in self?.onPress?(.like) }
        dislike.onPress = { [weak self] in self?.onPress?(.dislike) }
        [like, dislike].forEach(addSubview)
    }

    override var accessibilityRole: AccessibilityRole { .group }

    func show(rating: WebRating?, votes: WebVotes) {
        like.isOn = rating == .like
        dislike.isOn = rating == .dislike
        like.count = votes.likes
        dislike.count = votes.dislikes
        setNeedsLayout()
        setNeedsDisplay()
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let height = Theme.current.metrics.tv(66)
        let width = like.sizeThatFits(size).width + dislike.sizeThatFits(size).width
        return Size(width: width, height: height)
    }

    override func layoutSubviews() {
        let likeWidth = like.sizeThatFits(bounds.size).width
        like.frame = Rect(x: 0, y: 0, width: likeWidth, height: bounds.height)
        dislike.frame = Rect(x: likeWidth, y: 0, width: max(bounds.width - likeWidth, 1), height: bounds.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let rect = bounds
        context.fill(rect, radius: rect.height / 2, color: Color.black.withAlpha(0.42))
        context.stroke(rect, radius: rect.height / 2, width: max(1, 1.5 / scale), color: Color.white.withAlpha(0.18))
        let rule = Theme.current.metrics.tv(26)
        context.fill(Rect(x: like.frame.maxX - 0.5, y: (rect.height - rule) / 2, width: 1, height: rule), color: Color.white.withAlpha(0.22))
    }
}

/// One half of the rating pill: a thumb and its count, lit while it is the account's rating.
@MainActor
final class WebWatchVoteButton: View {
    let rating: WebRating
    var count: Int? { didSet { if count != oldValue { superview?.setNeedsLayout(); setNeedsDisplay() } } }
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
    var onPress: (() -> Void)?

    private var hover = Animated(0)
    private var focus = Animated(0)
    private var press = Animated(0)

    init(rating: WebRating) {
        self.rating = rating
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityIsSelected: Bool? { isOn }
    override var accessibilityLabel: String? { name }
    override var accessibilityValue: String? { countText }
    override func tooltip(at point: Point) -> String? {
        rating == .dislike ? "\(name) · \(WebWatchCopy.dislikesSource)" : name
    }

    private var name: String { rating == .like ? WebWatchCopy.like : WebWatchCopy.dislike }

    private var symbol: Symbol {
        switch rating {
        case .like: isOn ? "hand.thumbsup.fill" : "hand.thumbsup"
        default: isOn ? "hand.thumbsdown.fill" : "hand.thumbsdown"
        }
    }

    private var countText: String? { count.map(Formatters.compactCount) }

    private var symbolSide: Float { Theme.current.metrics.tv(32) }
    private var inset: Float { Theme.current.metrics.tv(20) }
    private var spacing: Float { Theme.current.metrics.tv(10) }

    private func layout(_ scale: Float) -> TextLayout? {
        countText.map { TextLayout($0, font: Theme.current.type.control, maxLines: 1, scale: scale) }
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let text = layout(window?.scale ?? 1).map { $0.size.width + spacing } ?? 0
        return Size(width: (inset * 2 + symbolSide + text).rounded(.up), height: Theme.current.metrics.tv(66))
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let radius = bounds.height / 2
        let plate = bounds.insetBy(Theme.current.metrics.tv(4), Theme.current.metrics.tv(4))
        if isOn {
            context.fill(plate, radius: radius, color: theme.palette.accent.withAlpha(0.28 + 0.1 * hover.value))
        } else if hover.value > 0.01 {
            context.fill(plate, radius: radius, color: Color.white.withAlpha(0.12 * hover.value))
        }
        if focus.value > 0.01 {
            context.stroke(plate, radius: radius, width: max(2, 3 / scale), color: theme.palette.focusFill.withAlpha(focus.value))
        }
        let text = layout(scale)
        let contentWidth = symbolSide + (text.map { $0.size.width + spacing } ?? 0)
        var x = (bounds.width - contentWidth) / 2
        let lift = press.value * Theme.current.metrics.tv(2)
        context.symbol(symbol, in: Rect(x: x, y: (bounds.height - symbolSide) / 2 + lift, width: symbolSide, height: symbolSide),
                       color: isOn ? theme.palette.accentText : Color.white.withAlpha(0.92))
        x += symbolSide + spacing
        if let text {
            context.text(text, at: Point(x: x, y: (bounds.height - text.size.height) / 2), color: Color.white.withAlpha(0.92))
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt), press.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        press.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        press.set(1, animation: .press)
        startAnimating()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        press.set(0, animation: .press)
        startAnimating()
        if inside { onPress?() }
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .return || event.key == .keypadEnter || event.key == .space else { return false }
        onPress?()
        return true
    }
}

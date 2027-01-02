import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The offer over the results to have the viewer's own model work out what the words describe: what is sent, and the button.
@MainActor
final class SceneOfferRow: View {
    var onPress: (() -> Void)? {
        didSet { button.onPress = onPress }
    }

    private static let air: Float = 24
    private static let lineGap: Float = 6
    private static let buttonGap: Float = 56

    private let button = ButtonView(style: .glass, title: nil)
    private var message = ""

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        addSubview(button)
    }

    override var preferredFocusView: View? { button }

    func show(_ offer: SceneOffer) {
        message = SearchCopy.offerMessage(offer)
        button.title = offer.trouble == nil ? SearchCopy.offerAction : SearchCopy.retry
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func text(width: Float) -> (title: TextLayout, message: TextLayout) {
        let theme = Theme.current
        let scale = window?.scale ?? 1
        let room = max(1, width - theme.metrics.sideMargin * 2 - button.sizeThatFits(Size(width: width, height: .greatestFiniteMagnitude)).width - theme.metrics.tv(Self.buttonGap))
        return (TextLayout(SearchCopy.offerTitle, font: theme.type.screenSummary, maxWidth: room, maxLines: 1, scale: scale),
                TextLayout(message, font: theme.type.screenDetail, maxWidth: room, maxLines: 3, scale: scale))
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let text = text(width: size.width)
        return Size(width: size.width, height: height(of: text) + Theme.current.metrics.tv(Self.air) * 2)
    }

    private func height(of text: (title: TextLayout, message: TextLayout)) -> Float {
        text.title.size.height + Theme.current.metrics.tv(Self.lineGap) + text.message.size.height
    }

    /// The button follows the words rather than the far edge of a wide window.
    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let text = text(width: bounds.width)
        let size = button.sizeThatFits(bounds.size)
        button.frame = Rect(x: metrics.sideMargin + max(text.title.size.width, text.message.size.width) + metrics.tv(Self.buttonGap),
                            y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let text = text(width: bounds.width)
        let top = (bounds.height - height(of: text)) / 2
        context.text(text.title, at: Point(x: theme.metrics.sideMargin, y: top), color: theme.palette.label)
        context.text(text.message, at: Point(x: theme.metrics.sideMargin, y: top + text.title.size.height + theme.metrics.tv(Self.lineGap)), color: theme.palette.labelSecondary)
    }
}

/// The status line over the results while what the words mean is worked out, on the page's margin.
@MainActor
final class LookingRow: View {
    private let line = StatusLineView()

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        addSubview(line)
    }

    func show(_ text: String) {
        line.show(text, busy: true)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.tv(60))
    }

    override func layoutSubviews() {
        let margin = Theme.current.metrics.sideMargin
        line.frame = Rect(x: margin, y: 0, width: bounds.width - margin * 2, height: bounds.height)
    }
}

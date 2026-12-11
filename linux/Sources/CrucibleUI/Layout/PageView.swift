import Foundation
import Kiln

/// A screen's vertical page: sections stacked top to bottom (hero, shelves, grids), scrolling under the wheel and the
/// touchpad and to whatever takes focus, keeping a focused row clear of the tab bar.
@MainActor
public final class PageView: ScrollView {
    public private(set) var sections: [View] = []
    /// Room above the first section (the tab bar's clearance on pushed screens, less under a hero).
    public var topInset: Float = 0 { didSet { setNeedsLayout() } }
    public var bottomInset: Float = 0 { didSet { setNeedsLayout() } }
    /// The margin the sections keep at either side (`pageSideMargin`): nil keeps the screen's, a column of a title page's
    /// board sets its own.
    public var sideMargin: Float? { didSet { if sideMargin != oldValue { sections.forEach { $0.setNeedsLayout(); $0.setNeedsDisplay() }; setNeedsLayout() } } }

    /// Whether a layout pass measures only the sections near the viewport, reusing every other section's height from the
    /// last pass. Turn it on for a live resize (dragging a chat's divider): the rows on screen reflow while the hundreds
    /// below keep the heights they had. Turned off, the next layout measures every visible section, so a release corrects
    /// every off-screen height at once. Off by default; normal browsing is unchanged.
    public var measuresVisibleSectionsOnly = false {
        didSet {
            if !measuresVisibleSectionsOnly { measuredHeights.removeAll() }
            setNeedsLayout()
        }
    }

    /// The height each section took when it was last measured, keyed by its identity, so a live resize can place the
    /// sections it skips without asking them to size themselves.
    private var measuredHeights: [ObjectIdentifier: Float] = [:]

    private var appearance = Animated(1)

    public init() {
        super.init(axis: .vertical)
    }

    public override var stacksFocusRows: Bool { true }

    /// Fades the page in where it takes over from a loading or empty state while the screen is up (`TVScreenViewController`'s
    /// 0.25 s dissolve); at once under Reduce Motion or before the page is in a window. It starts just above invisible, so
    /// focus can land in it at once.
    public func fadeIn() {
        guard window != nil else { return }
        appearance.reset(0.02)
        appearance.set(1, animation: .fade)
        alpha = appearance.value
        startAnimating()
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let scrolling = super.advanceAnimations(dt)
        let fading = appearance.advance(dt)
        alpha = appearance.value
        return scrolling || fading
    }

    public func setSections(_ views: [View]) {
        for section in sections where section.superview === self && !views.contains(where: { $0 === section }) { section.removeFromSuperview() }
        sections = views
        for view in views where view.superview !== self { addSubview(view) }
        let identifiers = Set(views.map { ObjectIdentifier($0) })
        measuredHeights = measuredHeights.filter { identifiers.contains($0.key) }
        setNeedsLayout()
    }

    public override func layoutSubviews() {
        let metrics = Theme.current.metrics
        revealInsets = EdgeInsets(top: max(topInset, metrics.tabBarClearance), bottom: metrics.tv(60))
        wheelStep = metrics.tv(200)
        let band: (top: Float, bottom: Float)? = measuresVisibleSectionsOnly ? measurementBand : nil
        var y = topInset
        for section in sections where !section.isHidden {
            let sectionHeight = measuredHeight(of: section, at: y, in: band)
            section.frame = Rect(x: 0, y: y, width: frame.width, height: sectionHeight)
            y += sectionHeight
        }
        contentLength = y + bottomInset
        super.layoutSubviews()
    }

    /// The stretch of the page a live resize keeps measured: half a viewport above the screen and half a viewport below
    /// it, so a row that is about to scroll in already has its height.
    private var measurementBand: (top: Float, bottom: Float) {
        (offset - frame.height * 0.5, offset + frame.height * 1.5)
    }

    /// How tall `section` is at `y` at the page's width: measured now when the whole page is measured, when the section
    /// has no height yet, or when its extent overlaps `band`; otherwise the height it took last time, so a live resize
    /// leaves the sections outside the band alone.
    private func measuredHeight(of section: View, at y: Float, in band: (top: Float, bottom: Float)?) -> Float {
        let identifier = ObjectIdentifier(section)
        guard let band, let cached = measuredHeights[identifier] else { return measure(section) }
        let extent = Rect(x: 0, y: y, width: frame.width, height: cached)
        return extent.maxY > band.top && extent.minY < band.bottom ? measure(section) : cached
    }

    /// Sizes `section` at the page's width and keeps the height for the passes that skip it.
    private func measure(_ section: View) -> Float {
        let height = section.sizeThatFits(Size(width: frame.width, height: frame.height)).height
        measuredHeights[ObjectIdentifier(section)] = height
        return height
    }
}

/// A view whose sections keep their own margin at either side (`pageSideMargin`) instead of the screen's: a page, or a column
/// that stands beside others.
@MainActor
public protocol SideMarginProviding: AnyObject {
    var contentSideMargin: Float? { get }
}

extension PageView: SideMarginProviding {
    public var contentSideMargin: Float? { sideMargin }
}

/// A fixed-height block in a page (the hero's room, a spacer).
@MainActor
public final class SpacerView: View {
    public var height: Float

    public init(height: Float) {
        self.height = height
        super.init()
    }

    public override func sizeThatFits(_ size: Size) -> Size { Size(width: size.width, height: height) }
}

public extension View {
    /// The margin a section keeps at either side: the nearest page's own when it sets one (a column of a title page's board),
    /// else the screen's.
    var pageSideMargin: Float {
        var ancestor = superview
        while let view = ancestor {
            if let provider = view as? SideMarginProviding, let margin = provider.contentSideMargin { return margin }
            ancestor = view.superview
        }
        return Theme.current.metrics.sideMargin
    }
}

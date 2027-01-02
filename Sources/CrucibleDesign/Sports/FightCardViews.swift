import CrucibleCore
import UIKit

/// The corners' colours, as every promotion paints them, and the sizes a fight card is drawn at on a phone and on a TV.
package enum FightCardStyle {
    package static let red = UIColor(hex: 0xD3202A)
    package static let blue = UIColor(hex: 0x2A6FDB)

    /// A title fight's words and the champion's C: gold on a dark page, and a gold dark enough to read on a light one.
    package static let gold = UIColor { trait in
        UIColor(hex: trait.userInterfaceStyle == .dark ? 0xE8B64C : 0x7D5800)
    }

    #if os(tvOS)
    static let scale: CGFloat = 2
    #else
    static let scale: CGFloat = 1
    #endif

    static func photoHeight(headline: Bool) -> CGFloat { (headline ? 148 : 92) * scale }
    static let photoShape: CGFloat = 0.8
    static let flagSize = CGSize(width: 20 * scale, height: 13 * scale)

    #if os(tvOS)
    static let tapeRowPad: CGFloat = 14
    static let tapePhotoSize = CGSize(width: 368, height: 460)
    static let tapeMeasuresWidth: CGFloat = 640
    #else
    static let tapeRowPad = Theme.Space.s
    #endif
}

/// A fighter's standing shot, cut to the head and shoulders: the picture fills the width and hangs from the top, so a
/// tall cutout shows the fighter and not their knees. Until it loads, or when there is none, a silhouette in the
/// corner's colour stands in.
package final class FighterPhotoView: UIView {
    private let imageView = UIImageView()
    private let silhouette = UIImageView(image: UIImage(systemName: "figure.boxing"))
    private var shown: URL?
    private var task: Task<Void, Never>?

    package override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isAccessibilityElement = false
        silhouette.contentMode = .scaleAspectFit
        silhouette.preferredSymbolConfiguration = UIImage.SymbolConfiguration(weight: .regular)
        addSubview(silhouette)
        imageView.contentMode = .scaleAspectFill
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    package override func layoutSubviews() {
        super.layoutSubviews()
        silhouette.frame = bounds.insetBy(dx: bounds.width * 0.14, dy: bounds.height * 0.1).offsetBy(dx: 0, dy: bounds.height * 0.08)
        placePicture()
    }

    /// Shows the fighter at `url`, facing the other way when `mirrored`, tinted for their corner until the picture is in.
    package func show(_ url: URL?, tint: UIColor, mirrored: Bool) {
        silhouette.tintColor = tint.withAlphaComponent(0.55)
        imageView.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        silhouette.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        guard url != shown else { return }
        shown = url
        task?.cancel()
        imageView.image = nil
        silhouette.isHidden = false
        guard let url else { return }
        task = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image, shown == url else { return }
            imageView.image = image
            imageView.alpha = 0
            placePicture()
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25) {
                self.imageView.alpha = 1
                self.silhouette.alpha = 0
            } completion: { _ in
                self.silhouette.isHidden = true
                self.silhouette.alpha = 1
            }
        }
    }

    /// The picture as wide as the view and as tall as its own shape makes it, hung from the top.
    private func placePicture() {
        guard let size = imageView.image?.size, size.width > 0, bounds.width > 0 else {
            imageView.bounds = CGRect(origin: .zero, size: bounds.size)
            imageView.center = CGPoint(x: bounds.midX, y: bounds.midY)
            return
        }
        let height = max(bounds.height, bounds.width * size.height / size.width)
        imageView.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        imageView.center = CGPoint(x: bounds.midX, y: height / 2)
    }
}

/// One corner of a bout in words: rank and flag, the first name over the last, the nickname on a headline bout, and the
/// record going in. The red corner reads from the leading side, the blue from the trailing.
final class FightCornerColumn: UIStackView {
    private let rankLabel = UILabel()
    private let flagView = UIImageView()
    private let firstLabel = UILabel()
    private let lastLabel = UILabel()
    private let nickLabel = UILabel()
    private let recordLabel = UILabel()
    private let top = UIStackView()
    private var flagTask: Task<Void, Never>?
    private var shownFlag: URL?

    init(trailing: Bool) {
        super.init(frame: .zero)
        axis = .vertical
        alignment = trailing ? .trailing : .leading
        spacing = 1 * FightCardStyle.scale
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = false

        rankLabel.font = Theme.Font.caption2
        flagView.contentMode = .scaleAspectFill
        flagView.clipsToBounds = true
        flagView.layer.cornerRadius = 2 * FightCardStyle.scale
        flagView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            flagView.widthAnchor.constraint(equalToConstant: FightCardStyle.flagSize.width),
            flagView.heightAnchor.constraint(equalToConstant: FightCardStyle.flagSize.height),
        ])
        top.axis = .horizontal
        top.spacing = 6 * FightCardStyle.scale
        top.alignment = .center
        for view in trailing ? [flagView, rankLabel] : [rankLabel, flagView] { top.addArrangedSubview(view) }

        firstLabel.font = Theme.Font.caption1Regular
        firstLabel.textColor = Theme.Color.labelSecondary
        lastLabel.adjustsFontSizeToFitWidth = true
        lastLabel.minimumScaleFactor = 0.55
        lastLabel.textColor = Theme.Color.label
        nickLabel.font = Theme.Font.caption2Regular
        nickLabel.textColor = Theme.Color.labelTertiary
        nickLabel.numberOfLines = 2
        recordLabel.font = UIFont.monospacedDigitSystemFont(ofSize: Theme.Font.footnoteSemibold.pointSize, weight: .semibold)
        recordLabel.textColor = Theme.Color.labelSecondary
        for label in [firstLabel, lastLabel, nickLabel, recordLabel, rankLabel] {
            label.textAlignment = trailing ? .right : .left
            label.adjustsFontForContentSizeCategory = true
            label.lineBreakMode = .byTruncatingTail
        }
        for view in [top, firstLabel, lastLabel, nickLabel, recordLabel] { addArrangedSubview(view) }
        setCustomSpacing(4 * FightCardStyle.scale, after: top)
        setCustomSpacing(3 * FightCardStyle.scale, after: nickLabel)
        setCustomSpacing(3 * FightCardStyle.scale, after: lastLabel)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ corner: FightCardSheet.Corner, headline: Bool) {
        rankLabel.text = corner.rank
        rankLabel.textColor = corner.isChampion ? FightCardStyle.gold : Theme.Color.labelSecondary
        rankLabel.isHidden = corner.rank == nil
        firstLabel.text = corner.firstName
        firstLabel.isHidden = corner.firstName.isEmpty
        lastLabel.text = corner.lastName.uppercased(with: .current)
        lastLabel.font = headline ? Theme.Font.title3 : Theme.Font.headline
        nickLabel.text = corner.nickname.map { "“\($0)”" }
        nickLabel.isHidden = corner.nickname == nil || !headline
        recordLabel.text = corner.record
        recordLabel.isHidden = corner.record == nil
        showFlag(corner.flag)
        top.isHidden = rankLabel.isHidden && flagView.isHidden
    }

    private func showFlag(_ url: URL?) {
        guard url != shownFlag else { return }
        shownFlag = url
        flagTask?.cancel()
        flagView.image = nil
        flagView.isHidden = url == nil
        guard let url else { return }
        flagTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, shownFlag == url else { return }
            flagView.image = image
            flagView.isHidden = image == nil
            top.isHidden = rankLabel.isHidden && flagView.isHidden
        }
    }
}

/// One bout as a card: the red corner's fighter on the leading side facing the blue corner's on the trailing, each
/// corner's colour glowing behind its fighter, rank, flag, name and record beside them, and the billing, weight class
/// and rounds across the top. The bout that tops the card is drawn larger, with nicknames. It reads to VoiceOver as one
/// button, since a tap opens the tale of the tape.
package final class FightBoutView: UIView {
    private let glow = CAGradientLayer()
    private let billingLabel = UILabel()
    private let lineLabel = UILabel()
    private let redPhoto = FighterPhotoView()
    private let bluePhoto = FighterPhotoView()
    private let redColumn = FightCornerColumn(trailing: false)
    private let blueColumn = FightCornerColumn(trailing: true)
    private let versusLabel = UILabel()
    private var photoHeights: [NSLayoutConstraint] = []
    private var isHeadline = false

    package override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.Color.surface
        layer.cornerRadius = Theme.Radius.m
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .button

        glow.startPoint = CGPoint(x: 0, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 0.5)
        glow.locations = [0, 0.4, 0.6, 1]
        layer.addSublayer(glow)

        billingLabel.font = Theme.Font.caption2
        lineLabel.font = Theme.Font.caption1Regular
        lineLabel.textColor = Theme.Color.labelSecondary
        for label in [billingLabel, lineLabel] {
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 2
        }
        let caption = UIStackView(arrangedSubviews: [billingLabel, lineLabel])
        caption.axis = .vertical
        caption.alignment = .center
        caption.spacing = 2 * FightCardStyle.scale

        versusLabel.font = Theme.Font.caption2
        versusLabel.textColor = Theme.Color.labelTertiary
        versusLabel.text = SportsCardFormat.versus
        versusLabel.setContentHuggingPriority(.required, for: .horizontal)
        versusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        for view in [caption, redPhoto, bluePhoto, redColumn, blueColumn, versusLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let pad = Theme.Space.s
        let gap = 8 * FightCardStyle.scale
        photoHeights = [redPhoto.heightAnchor.constraint(equalToConstant: 0), bluePhoto.heightAnchor.constraint(equalToConstant: 0)]
        for height in photoHeights { height.priority = .defaultLow - 1 }
        NSLayoutConstraint.activate(photoHeights + [
            caption.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            caption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),

            redPhoto.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2 * FightCardStyle.scale),
            redPhoto.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: Theme.Space.xs),
            redPhoto.bottomAnchor.constraint(equalTo: bottomAnchor),
            redPhoto.widthAnchor.constraint(equalTo: redPhoto.heightAnchor, multiplier: FightCardStyle.photoShape),
            bluePhoto.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2 * FightCardStyle.scale),
            bluePhoto.topAnchor.constraint(equalTo: redPhoto.topAnchor),
            bluePhoto.bottomAnchor.constraint(equalTo: bottomAnchor),
            bluePhoto.widthAnchor.constraint(equalTo: bluePhoto.heightAnchor, multiplier: FightCardStyle.photoShape),

            versusLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            versusLabel.centerYAnchor.constraint(equalTo: redPhoto.centerYAnchor),
            redColumn.leadingAnchor.constraint(equalTo: redPhoto.trailingAnchor, constant: gap),
            redColumn.trailingAnchor.constraint(lessThanOrEqualTo: versusLabel.leadingAnchor, constant: -gap),
            redColumn.centerYAnchor.constraint(equalTo: redPhoto.centerYAnchor),
            blueColumn.trailingAnchor.constraint(equalTo: bluePhoto.leadingAnchor, constant: -gap),
            blueColumn.leadingAnchor.constraint(greaterThanOrEqualTo: versusLabel.trailingAnchor, constant: gap),
            blueColumn.centerYAnchor.constraint(equalTo: redPhoto.centerYAnchor),
            redColumn.topAnchor.constraint(greaterThanOrEqualTo: redPhoto.topAnchor),
            blueColumn.topAnchor.constraint(greaterThanOrEqualTo: redPhoto.topAnchor),
            redColumn.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -pad / 2),
            blueColumn.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -pad / 2),
        ])
        paintGlow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    package override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = bounds
        CATransaction.commit()
    }

    package override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        paintGlow()
    }

    package func show(_ bout: FightCardSheet.Bout) {
        isHeadline = bout.isHeadline
        billingLabel.text = bout.billing?.uppercased(with: .current)
        billingLabel.isHidden = bout.billing == nil
        billingLabel.textColor = bout.isTitle ? FightCardStyle.gold : Theme.Color.accentText
        lineLabel.text = bout.line
        lineLabel.isHidden = bout.line.isEmpty
        lineLabel.textColor = bout.isTitle && bout.billing == nil ? FightCardStyle.gold : Theme.Color.labelSecondary
        for height in photoHeights { height.constant = FightCardStyle.photoHeight(headline: bout.isHeadline) }
        redPhoto.show(bout.red.photo, tint: FightCardStyle.red, mirrored: false)
        bluePhoto.show(bout.blue.photo, tint: FightCardStyle.blue, mirrored: false)
        redColumn.show(bout.red, headline: bout.isHeadline)
        blueColumn.show(bout.blue, headline: bout.isHeadline)
        accessibilityLabel = bout.spoken
        accessibilityHint = SportsCardFormat.taleOfTheTape
        paintGlow()
    }

    /// Each corner's colour behind its fighter, stronger on the bout that tops the card, fading out before the middle.
    private func paintGlow() {
        let strength: CGFloat = isHeadline ? 0.34 : 0.2
        glow.colors = [
            FightCardStyle.red.withAlphaComponent(strength).cgColor,
            FightCardStyle.red.withAlphaComponent(0).cgColor,
            FightCardStyle.blue.withAlphaComponent(0).cgColor,
            FightCardStyle.blue.withAlphaComponent(strength).cgColor,
        ]
    }
}

/// The heading of one part of a fight card: its name, when and where it airs, and a badge on the part the open video
/// holds.
package final class FightSegmentHeaderView: UIView {
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let badge = UILabel()
    private let badgeWell = UIView()

    package override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = Theme.Font.subheadlineSemibold
        titleLabel.textColor = Theme.Color.label
        detailLabel.font = Theme.Font.caption1Regular
        detailLabel.textColor = Theme.Color.labelSecondary
        detailLabel.numberOfLines = 2
        badge.font = Theme.Font.badge
        badge.textColor = Theme.Color.onAccent
        badge.translatesAutoresizingMaskIntoConstraints = false
        badgeWell.backgroundColor = Theme.Color.accent
        badgeWell.layer.cornerRadius = Theme.Radius.xs
        badgeWell.layer.cornerCurve = .continuous
        badgeWell.addSubview(badge)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [titleLabel, detailLabel, badge] { label.adjustsFontForContentSizeCategory = true }

        let words = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        words.axis = .vertical
        words.spacing = 1 * FightCardStyle.scale
        let row = UIStackView(arrangedSubviews: [words, badgeWell])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.xs
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: badgeWell.topAnchor, constant: 3 * FightCardStyle.scale),
            badge.bottomAnchor.constraint(equalTo: badgeWell.bottomAnchor, constant: -3 * FightCardStyle.scale),
            badge.leadingAnchor.constraint(equalTo: badgeWell.leadingAnchor, constant: 8 * FightCardStyle.scale),
            badge.trailingAnchor.constraint(equalTo: badgeWell.trailingAnchor, constant: -8 * FightCardStyle.scale),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    package func show(title: String, detail: String?, badge text: String?) {
        titleLabel.text = title
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
        badge.text = text?.uppercased(with: .current)
        badgeWell.isHidden = text == nil
        accessibilityLabel = [title, text, detail].compactMap { $0 }.joined(separator: ", ")
    }
}

/// A bout's tale of the tape. On a phone or tablet both fighters face each other at the top over their names, then each
/// measure with the red corner's value on the leading side, its name in the middle and the blue corner's value on the
/// trailing side. On a TV it is laid out the way a broadcast shows it: a fighter at each side, the measures between them.
package final class TaleOfTheTapeView: UIView {
    package init(bout: FightCardSheet.Bout, note: String?) {
        super.init(frame: .zero)
        backgroundColor = Theme.Color.canvas
        #if os(tvOS)
        buildBroadcast(bout, note: note)
        #else
        buildColumn(bout, note: note)
        #endif
    }

    #if os(tvOS)
    /// Red corner, measures, blue corner, side by side and as large as the three need.
    private func buildBroadcast(_ bout: FightCardSheet.Bout, note: String?) {
        let measures = UIStackView()
        measures.axis = .vertical
        let caption = Self.caption(bout)
        measures.addArrangedSubview(caption)
        measures.setCustomSpacing(Theme.Space.s, after: caption)
        Self.addMeasures(of: bout, note: note, to: measures)
        let row = UIStackView(arrangedSubviews: [
            Self.corner(bout.red, tint: FightCardStyle.red, trailing: false), measures, Self.corner(bout.blue, tint: FightCardStyle.blue, trailing: true),
        ])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.l
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            measures.widthAnchor.constraint(equalToConstant: FightCardStyle.tapeMeasuresWidth),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    /// One fighter over a wash of their corner's colour, named underneath, read aloud as one line.
    private static func corner(_ corner: FightCardSheet.Corner, tint: UIColor, trailing: Bool) -> UIView {
        let well = TapeCornerWell(tint: tint, trailing: trailing)
        let photo = FighterPhotoView()
        photo.show(corner.photo, tint: tint, mirrored: false)
        photo.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(photo)
        let column = FightCornerColumn(trailing: trailing)
        column.show(corner, headline: true)
        let side = UIStackView(arrangedSubviews: [well, column])
        side.axis = .vertical
        side.alignment = trailing ? .trailing : .leading
        side.spacing = Theme.Space.s
        side.isAccessibilityElement = true
        side.accessibilityLabel = corner.spoken
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: FightCardStyle.tapePhotoSize.width),
            well.heightAnchor.constraint(equalToConstant: FightCardStyle.tapePhotoSize.height),
            photo.topAnchor.constraint(equalTo: well.topAnchor, constant: Theme.Space.xs),
            photo.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            photo.leadingAnchor.constraint(equalTo: well.leadingAnchor),
            photo.trailingAnchor.constraint(equalTo: well.trailingAnchor),
            side.widthAnchor.constraint(equalTo: well.widthAnchor),
        ])
        return side
    }
    #else
    /// The face-off, the bout's billing and the measures in one scrolling column, no wider than reads well.
    private func buildColumn(_ bout: FightCardSheet.Bout, note: String?) {
        let scroll = UIScrollView()
        let stack = UIStackView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let side = Theme.Space.m
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Theme.Space.xs),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Theme.Space.l),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -side * 2),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
        ])
        let fill = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -side * 2)
        fill.priority = .defaultHigh
        fill.isActive = true

        let face = Self.faceOff(bout)
        stack.addArrangedSubview(face)
        stack.setCustomSpacing(Theme.Space.s, after: face)
        let caption = Self.caption(bout)
        stack.addArrangedSubview(caption)
        stack.setCustomSpacing(Theme.Space.m, after: caption)
        Self.addMeasures(of: bout, note: note, to: stack)
    }

    /// Both fighters over a wash of their corners' colours, each named under their picture.
    private static func faceOff(_ bout: FightCardSheet.Bout) -> UIView {
        let well = TapeFaceOffView()
        well.show(bout)
        return well
    }
    #endif

    /// The bout's measures under each other with a hairline between them, then the note about records.
    private static func addMeasures(of bout: FightCardSheet.Bout, note: String?, to stack: UIStackView) {
        for (index, row) in bout.tape.enumerated() {
            if index > 0 { stack.addArrangedSubview(hairline()) }
            stack.addArrangedSubview(measure(row))
        }
        guard let note else { return }
        let label = UILabel()
        label.font = Theme.Font.caption1Regular
        label.textColor = Theme.Color.labelTertiary
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = note
        label.adjustsFontForContentSizeCategory = true
        if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(Theme.Space.m, after: last) }
        stack.addArrangedSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private static func caption(_ bout: FightCardSheet.Bout) -> UIView {
        let label = UILabel()
        label.font = Theme.Font.footnoteSemibold
        label.textColor = bout.isTitle ? FightCardStyle.gold : Theme.Color.labelSecondary
        label.textAlignment = .center
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.text = [bout.billing, bout.line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return label
    }

    private static func hairline() -> UIView {
        let line = UIView()
        line.backgroundColor = Theme.Color.separator
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return line
    }

    /// One measure: the red corner's value, what is measured, the blue corner's value, read aloud as one line.
    private static func measure(_ row: FightCardSheet.Row) -> UIView {
        let red = UILabel(), name = UILabel(), blue = UILabel()
        for (label, text, alignment) in [(red, row.red, NSTextAlignment.left), (blue, row.blue, .right)] {
            label.font = Theme.Font.subheadlineSemibold
            label.textColor = Theme.Color.label
            label.text = text
            label.textAlignment = alignment
            label.numberOfLines = 2
            label.adjustsFontForContentSizeCategory = true
        }
        name.font = Theme.Font.caption2
        name.textColor = Theme.Color.labelTertiary
        name.text = row.label.uppercased(with: .current)
        name.textAlignment = .center
        name.adjustsFontForContentSizeCategory = true
        name.setContentHuggingPriority(.required, for: .horizontal)
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [red, name, blue])
        line.axis = .horizontal
        line.alignment = .center
        line.spacing = Theme.Space.xs
        line.isLayoutMarginsRelativeArrangement = true
        line.directionalLayoutMargins = NSDirectionalEdgeInsets(top: FightCardStyle.tapeRowPad, leading: 0, bottom: FightCardStyle.tapeRowPad, trailing: 0)
        red.widthAnchor.constraint(equalTo: blue.widthAnchor).isActive = true
        line.isAccessibilityElement = true
        line.accessibilityLabel = "\(row.label): \(row.red), \(row.blue)"
        return line
    }
}

#if os(tvOS)
/// What a fighter stands in on a TV's tale of the tape: their corner's colour, strongest at the outer top corner.
final class TapeCornerWell: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    init(tint: UIColor, trailing: Bool) {
        super.init(frame: .zero)
        backgroundColor = Theme.Color.surface
        layer.cornerRadius = Theme.Radius.l
        layer.cornerCurve = .continuous
        clipsToBounds = true
        guard let wash = layer as? CAGradientLayer else { return }
        wash.colors = [tint.withAlphaComponent(0.5).cgColor, tint.withAlphaComponent(0.06).cgColor]
        wash.startPoint = CGPoint(x: trailing ? 1 : 0, y: 0)
        wash.endPoint = CGPoint(x: trailing ? 0 : 1, y: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
#else
/// The top of a tale of the tape: the two fighters facing each other over their corners' colours, a name under each.
final class TapeFaceOffView: UIView {
    private let glow = CAGradientLayer()
    private let redPhoto = FighterPhotoView()
    private let bluePhoto = FighterPhotoView()
    private let redColumn = FightCornerColumn(trailing: false)
    private let blueColumn = FightCornerColumn(trailing: true)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.Color.surface
        layer.cornerRadius = Theme.Radius.l
        layer.cornerCurve = .continuous
        clipsToBounds = true
        glow.startPoint = CGPoint(x: 0, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 0.5)
        glow.locations = [0, 0.46, 0.54, 1]
        glow.colors = [
            FightCardStyle.red.withAlphaComponent(0.42).cgColor, FightCardStyle.red.withAlphaComponent(0.04).cgColor,
            FightCardStyle.blue.withAlphaComponent(0.04).cgColor, FightCardStyle.blue.withAlphaComponent(0.42).cgColor,
        ]
        layer.addSublayer(glow)
        for view in [redPhoto, bluePhoto, redColumn, blueColumn] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let pad = Theme.Space.s
        let height = 190 * FightCardStyle.scale
        NSLayoutConstraint.activate([
            redPhoto.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            redPhoto.leadingAnchor.constraint(equalTo: leadingAnchor),
            redPhoto.trailingAnchor.constraint(equalTo: centerXAnchor, constant: -2),
            redPhoto.heightAnchor.constraint(equalToConstant: height),
            bluePhoto.topAnchor.constraint(equalTo: redPhoto.topAnchor),
            bluePhoto.trailingAnchor.constraint(equalTo: trailingAnchor),
            bluePhoto.leadingAnchor.constraint(equalTo: centerXAnchor, constant: 2),
            bluePhoto.heightAnchor.constraint(equalToConstant: height),
            redColumn.topAnchor.constraint(equalTo: redPhoto.bottomAnchor, constant: pad),
            redColumn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            redColumn.trailingAnchor.constraint(lessThanOrEqualTo: centerXAnchor, constant: -pad / 2),
            redColumn.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -pad),
            blueColumn.topAnchor.constraint(equalTo: redColumn.topAnchor),
            blueColumn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            blueColumn.leadingAnchor.constraint(greaterThanOrEqualTo: centerXAnchor, constant: pad / 2),
            blueColumn.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -pad),
        ])
        let floor = redColumn.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad)
        floor.priority = .defaultLow
        floor.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = bounds
        CATransaction.commit()
    }

    func show(_ bout: FightCardSheet.Bout) {
        redPhoto.show(bout.red.photo, tint: FightCardStyle.red, mirrored: false)
        bluePhoto.show(bout.blue.photo, tint: FightCardStyle.blue, mirrored: false)
        redColumn.show(bout.red, headline: true)
        blueColumn.show(bout.blue, headline: true)
        isAccessibilityElement = true
        accessibilityLabel = bout.spoken
    }
}
#endif

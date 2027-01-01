import CrucibleCore
import CrucibleDesign
import UIKit

/// The player's info panel in the player's info area: what the title is and how its stream reaches the screen, one
/// label and value per line under each section's heading, scrolling when the title has a great deal to say.
final class TVStreamInfoViewController: UIViewController {
    private let sections: [TitleInfoSection]
    private let stack = UIStackView()

    init(sections: [TitleInfoSection]) {
        self.sections = sections
        super.init(nibName: nil, bundle: nil)
        title = TitleInfo.title
        stack.axis = .vertical
        stack.spacing = 14
        var height = 0
        for section in sections {
            stack.addArrangedSubview(Self.heading(section.name))
            height += 44
            for line in section.lines {
                stack.addArrangedSubview(Self.row(line))
                height += line.wraps ? 130 : 50
            }
        }
        preferredContentSize = CGSize(width: 1_400, height: min(CGFloat(height) + 80, 980))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let scroll = RemoteScrollView()
        scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 40),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 60),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -60),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -40),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -120),
        ])
        view.accessibilityIdentifier = "player.titleInfo"
    }

    private static func heading(_ name: String) -> UIView {
        let label = UILabel()
        label.font = Theme.Font.caption1
        label.textColor = Theme.Color.labelSecondary
        label.text = name
        label.accessibilityTraits = .header
        return label
    }

    private static func row(_ line: StreamInfoLine) -> UIView {
        let label = UILabel()
        label.font = Theme.Font.callout
        label.textColor = Theme.Color.labelSecondary
        label.text = line.label
        label.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let value = UILabel()
        value.font = Theme.Font.callout
        value.textColor = Theme.Color.label
        value.text = line.value
        value.numberOfLines = line.wraps ? 0 : 2
        let row = UIStackView(arrangedSubviews: [label, value])
        row.axis = .horizontal
        row.spacing = 24
        row.alignment = .firstBaseline
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(line.label), \(line.value)"
        return row
    }
}

/// Takes the focus while there is more than fits, so a swipe on the remote moves the text.
private final class RemoteScrollView: UIScrollView {
    override var canBecomeFocused: Bool { contentSize.height > bounds.height }
}

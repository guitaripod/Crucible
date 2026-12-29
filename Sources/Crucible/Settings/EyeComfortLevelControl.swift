import CrucibleCore
import CrucibleDesign
import UIKit

/// Eye Comfort's switch: Off, Evening and Bedtime side by side, as symbols beside a row's title or by name across a page.
/// It follows the light wherever it was changed from.
final class EyeComfortLevelControl: UISegmentedControl {
    private static let symbolWidth: CGFloat = 46
    private var watch: EyeComfortWatch?

    init(named: Bool) {
        super.init(frame: .zero)
        for (index, level) in EyeComfort.Level.allCases.enumerated() {
            let action = UIAction(title: level.title) { _ in
                Haptics.selection()
                EyeComfort.set(level)
            }
            if !named {
                let image = UIImage(systemName: level.symbol)
                image?.accessibilityLabel = level.title
                action.image = image
                action.title = ""
            }
            insertSegment(action: action, at: index, animated: false)
            if !named { setWidth(Self.symbolWidth, forSegmentAt: index) }
        }
        if !named { sizeToFit() }
        accessibilityIdentifier = "eyeComfort.level"
        accessibilityLabel = EyeComfortCopy.title
        selectedSegmentIndex = Preferences.eyeComfort.rawValue
        watch = EyeComfortWatch { [weak self] in self?.selectedSegmentIndex = Preferences.eyeComfort.rawValue }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

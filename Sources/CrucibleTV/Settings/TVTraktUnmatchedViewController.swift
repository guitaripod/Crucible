import CrucibleCore
import CrucibleDesign
import UIKit

/// The titles Crucible could not find on Trakt, on Apple TV: each title, and why nothing about it is sent.
final class TVTraktUnmatchedViewController: TVSettingsScaffold {
    private let heading = TVSettingsHeading(title: TraktCopy.unmatched, body: TraktCopy.unmatchedDetail)

    override init() {
        super.init()
        title = TraktCopy.unmatched
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? { "trakt.unmatched.0" }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        render()
    }

    private func render() {
        let titles = Array(Set(TraktResolver.shared.unmatchedTitles)).sorted()
        guard !titles.isEmpty else {
            presentState(.empty(
                title: String(localized: "No Results"),
                message: TraktCopy.unmatchedDetail,
                symbol: "questionmark.circle",
                action: nil
            ))
            return
        }
        presentState(nil)
        setRows(titles.enumerated().map { index, title in
            TVRowItem(
                id: "trakt.unmatched.\(index)",
                title: title,
                symbol: "questionmark.circle",
                isStatic: true
            )
        })
    }
}

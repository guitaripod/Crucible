import CrucibleCore
import UIKit

/// The sheet that explains one library's For You order: what it is learned from, how it is worked out, the weights it
/// follows and how long it has been up. iOS and tvOS both present it from the Sort menu.
@MainActor
package final class ForYouReportSheet: UIViewController {
    private let report: ForYouReport

    package init(report: ForYouReport) {
        self.report = report
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    package override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas

        let stack = UIStackView(arrangedSubviews: bodyRows())
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Space.m
        stack.setCustomSpacing(Theme.Space.l, after: stack.arrangedSubviews[0])
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.m),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.l),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: Theme.Space.l),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -Theme.Space.l),
            stack.topAnchor.constraint(equalTo: scroll.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor, constant: -Theme.Space.l * 2),
        ])

        let done = UIButton(configuration: .borderedProminent(), primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        done.configuration?.title = String(localized: "Done")
        done.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(done)
        NSLayoutConstraint.activate([
            done.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.l),
            done.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.s),
        ])
    }

    private func heading() -> UILabel {
        let label = UILabel()
        label.font = Theme.Font.title2
        label.numberOfLines = 0
        label.text = stateText()
        return label
    }

    private func bodyRows() -> [UIView] {
        var rows: [UIView] = [heading(), section(String(localized: "What it learns from"), [
            String(localized: "Your watch history in this library, as far as the server keeps it: the latest \(ForYouListing.historyRows) plays, folded into the \(ForYouLearner.memory) latest that were a choice."),
        ] + (report.learning.map { [String(localized: "This order was learned from \($0.picks) picks.")] } ?? [])), section(String(localized: "How it is worked out"), [
            String(localized: "The library's titles are read, your watch history is read, then the weights are fitted and every title scored against them."),
            String(localized: "A new order is worked out behind the one on screen; the order on screen holds still until you reopen the library."),
        ])]
        if let weights = weightRows() {
            rows.append(section(String(localized: "The weights it follows"), weights))
        }
        var kept = [String(localized: "Last ordered \(relative(report.rankedAt)).")]
        kept.append(String(localized: "The order opens at once for the next \(Int(ForYouListing.freshFor / 3600)) hours; after \(Int(ForYouListing.settledFor / 60)) minutes, reopening the library takes up the next one."))
        if report.passedOver > 0 {
            kept.append(String(localized: "\(report.passedOver) titles have led this library and been passed over; each starts fresh \(ForYouRecord.forgiven) days after."))
        }
        rows.append(section(String(localized: "Kept"), kept))
        return rows
    }

    /// One line per weight that strays from the usual one, or the usual ones themselves; nil when no weights are kept.
    private func weightRows() -> [String]? {
        guard report.weights.count == report.usual.count, !report.weights.isEmpty else { return nil }
        let kind = report.usual == ForYouVector.usualFilms.values ? String(localized: "films") : String(localized: "shows")
        let strays = ForYouSignal.allCases.compactMap { signal -> String? in
            let weight = report.weights[signal.rawValue], usual = report.usual[signal.rawValue]
            guard abs(weight - usual) > 0.005 else { return nil }
            return String(localized: "\(signal.reportTitle) — \(formatted(weight)), usual \(formatted(usual))")
        }
        return strays.isEmpty ? [String(localized: "The weights are the usual ones for a library of \(kind).")] : strays
    }

    private func stateText() -> String {
        guard report.ordered else { return String(localized: "This library has no order yet. Open it and one is worked out.") }
        guard let learning = report.learning else {
            return String(localized: "This order was kept before the learner described itself; the next new reading describes it.")
        }
        guard let loss = learning.loss, let usualLoss = learning.usualLoss else {
            return String(localized: "The usual order is in use: your latest \(learning.picks) picks are too few (\(ForYouLearner.fewest) needed) to learn your own.")
        }
        if learning.own {
            return String(localized: "Learning from your latest \(learning.picks) picks: they are less surprising under your weights (\(formatted(loss))) than under the usual ones (\(formatted(usualLoss))).")
        }
        return String(localized: "The usual weights stay: your latest \(learning.picks) picks are no less surprising under them (\(formatted(usualLoss))) than under the best fit (\(formatted(loss))).")
    }

    private func section(_ title: String, _ rows: [String]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [row(title, font: Self.bold(Theme.Font.callout), color: Theme.Color.label)]
            + rows.map { row($0, font: Theme.Font.body, color: Theme.Color.labelSecondary) })
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Space.s
        return stack
    }

    private func row(_ text: String, font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.font = font
        label.textColor = color
        label.numberOfLines = 0
        label.text = text
        return label
    }

    /// The same letters, bold: tvOS carries no `UIFont.weight`, so the descriptor holds the trait.
    private static func bold(_ font: UIFont) -> UIFont {
        font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
    }

    private func formatted(_ value: Double) -> String { String(format: "%.2f", value) }

    private func relative(_ date: Date) -> String {
        date == .distantPast ? String(localized: "never") : RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }
}

extension ForYouSignal {
    var reportTitle: String {
        switch self {
        case .genre: return String(localized: "Genres you watch")
        case .mood: return String(localized: "Genres lately")
        case .person: return String(localized: "People")
        case .collection: return String(localized: "Collections")
        case .studio: return String(localized: "Studios")
        case .era: return String(localized: "Decades")
        case .acclaim: return String(localized: "Ratings")
        case .stars: return String(localized: "Your stars")
        case .fresh: return String(localized: "Added days ago")
        case .arrival: return String(localized: "Added weeks ago")
        case .release: return String(localized: "New releases")
        case .underway: return String(localized: "In progress")
        case .current: return String(localized: "Watched days ago")
        case .lately: return String(localized: "Watched weeks ago")
        case .seen: return String(localized: "Watched before")
        }
    }
}
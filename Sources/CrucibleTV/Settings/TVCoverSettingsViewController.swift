import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Settings' Spoilers & Scores on Apple TV: the ready-made mixes, a rule for each thing that can be blurred, how many shows and
/// movies have an answer of their own, and whether the person's other devices follow.
final class TVCoverSettingsViewController: TVSettingsScaffold {
    private enum RowID {
        static let preset = "covers.preset."
        static let topic = "covers.topic."
        static let exceptions = "covers.exceptions"
        static let forget = "covers.forget"
        static let devices = "covers.devices"
    }

    private let heading = TVSettingsHeading(title: CoverCopy.title, body: CoverCopy.explanation)
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var syncObserver: (any NSObjectProtocol)?

    override init() {
        super.init()
        title = CoverCopy.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let syncObserver { NotificationCenter.default.removeObserver(syncObserver) }
    }

    override var preferredFocusRowID: String? {
        CoverBook.shared.preset.map { RowID.preset + $0.rawValue }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        syncObserver = NotificationCenter.default.addObserver(forName: .choiceSyncChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshRows() }
        }
        refreshRows()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("settings")
    }

    override func coversChanged() {
        refreshRows()
    }

    private func refreshRows() {
        let book = CoverBook.shared
        let current = book.preset
        var rows = CoverPreset.allCases.map { preset in
            TVRowItem(id: RowID.preset + preset.rawValue, title: CoverCopy.title(preset), symbol: CoverCopy.symbol(preset), accessory: preset == current ? .checkmark : .none)
        }
        rows += CoverTopic.allCases.map { topic in
            TVRowItem(id: RowID.topic + topic.rawValue, title: CoverCopy.title(topic), value: CoverCopy.title(book.rule(for: topic)), symbol: CoverCopy.symbol(topic), accessory: .chevron)
        }
        let exceptions = book.exceptionCount
        rows.append(TVRowItem(id: RowID.exceptions, title: CoverCopy.exceptions, value: TitleRulesCopy.listValue(exceptions), symbol: "film", isStatic: true))
        if exceptions > 0 {
            rows.append(TVRowItem(id: RowID.forget, title: CoverCopy.forgetExceptions, symbol: "arrow.counterclockwise", isDestructive: true))
        }
        rows.append(TVRowItem(id: RowID.devices, title: CoverCopy.devices, subtitle: CoverCopy.syncNote(), symbol: "arrow.triangle.2.circlepath", isStatic: true))
        setRows(rows)
    }

    private static func preset(_ id: String?) -> CoverPreset? {
        CoverPreset.allCases.first { RowID.preset + $0.rawValue == id }
    }

    private static func topic(_ id: String?) -> CoverTopic? {
        CoverTopic.allCases.first { RowID.topic + $0.rawValue == id }
    }

    override func rowDidFocus(_ id: String?) {
        if let preset = Self.preset(id) {
            heading.setBody(CoverCopy.explanation(preset))
        } else if let topic = Self.topic(id) {
            heading.setBody(CoverCopy.explanation(topic))
        } else {
            heading.setBody(id == RowID.exceptions || id == RowID.forget || id == RowID.devices ? CoverCopy.howTo : CoverCopy.explanation)
        }
    }

    override func rowDidSelect(_ id: String) {
        if let preset = Self.preset(id) {
            CoverBook.shared.apply(preset)
        } else if let topic = Self.topic(id) {
            TVNavigation.push(TVCoverRuleViewController(topic: topic), from: self)
        } else if id == RowID.forget {
            presentConfirmation(title: CoverCopy.forgetExceptions + "?", message: CoverCopy.forgetExceptionsMessage, confirmTitle: CoverCopy.followSettings) {
                CoverBook.shared.forgetExceptions()
            }
        }
    }
}

/// When one thing is blurred: a row per rule with a checkmark on the current one. Selecting applies it immediately; Back returns.
final class TVCoverRuleViewController: TVSettingsScaffold {
    private let topic: CoverTopic

    init(topic: CoverTopic) {
        self.topic = topic
        super.init()
        title = CoverCopy.title(topic)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? { Self.rowID(CoverBook.shared.rule(for: topic)) }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(TVSettingsHeading(title: CoverCopy.title(topic), body: CoverCopy.explanation(topic)))
        refreshRows()
    }

    override func coversChanged() {
        refreshRows()
    }

    override func rowDidSelect(_ id: String) {
        guard let rule = topic.rules.first(where: { Self.rowID($0) == id }) else { return }
        CoverBook.shared.set(rule, for: topic)
    }

    private func refreshRows() {
        let current = CoverBook.shared.rule(for: topic)
        setRows(topic.rules.map { TVRowItem(id: Self.rowID($0), title: CoverCopy.title($0), accessory: $0 == current ? .checkmark : .none) })
    }

    private static func rowID(_ rule: CoverRule) -> String { "covers.rule.\(rule.rawValue)" }
}

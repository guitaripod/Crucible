import CrucibleCore
import CrucibleDesign
import UIKit

/// Settings › Playback › Shows & Movies on the Apple TV: every show and movie that skips or plays on its own way, the last
/// changed first, each summing up what it does. Select opens the title's Playback Settings. Titles kept without a name
/// get theirs from the server.
final class TVTitleRulesListViewController: TVSettingsScaffold {
    private let api: APIClient
    private lazy var namingSlot = makeTaskSlot()
    private var entries: [TitleRulesStore.Entry] = []
    /// Set once on the main actor and removed in deinit, which runs off it; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    init(api: APIClient) {
        self.api = api
        super.init()
        title = TitleRulesCopy.listTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(TVSettingsHeading(title: TitleRulesCopy.listTitle, body: TitleRulesCopy.listExplanation))
        observer = NotificationCenter.default.addObserver(forName: TitleRulesStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        render()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        render()
        guard entries.contains(where: { $0.rules.name == nil }) else { return }
        namingSlot.run { [weak self, api] in
            await TitleRulesStore.nameUnnamed(api: api)
            guard !Task.isCancelled else { return }
            self?.render()
        }
    }

    override var preferredFocusRowID: String? { entries.first?.key }

    override func rowDidSelect(_ id: String) {
        if id == Self.sortRowID {
            openSort(.titleRules, named: TitleRulesCopy.listTitle, items: { TitleRulesStore.all() }) { [weak self] in self?.render() }
            return
        }
        guard let entry = entries.first(where: { $0.key == id }), let ratingKey = entry.ratingKey else { return }
        TVNavigation.push(TVTitleRulesViewController(ratingKey: ratingKey, name: entry.rules.name ?? "…", isShow: entry.rules.isShow ?? true), from: self)
    }

    private func render() {
        entries = SortableList.titleRules.sorted(TitleRulesStore.all())
        guard !entries.isEmpty else {
            presentState(.empty(title: TitleRulesCopy.listTitle, message: TitleRulesCopy.noneYet, symbol: "slider.horizontal.3", action: nil))
            return
        }
        presentState(nil)
        setRows([sortRow(.titleRules, items: entries)].compactMap { $0 } + entries.map { entry in
            TVRowItem(
                id: entry.key,
                title: entry.rules.name ?? "…",
                subtitle: TitleRulesCopy.summaryParts(of: entry.rules).joined(separator: " · "),
                symbol: entry.rules.isShow == false ? "film" : "tv",
                accessory: .chevron
            )
        })
    }
}

/// One show's or movie's Playback Settings on the Apple TV: how it skips each kind of stretch and, for a show, whether the
/// next episode plays on its own and how long Up Next counts down. Select opens a rule's choices; the context column
/// explains the rule in focus. Use Settings for Everything ends the list once the title keeps anything of its own.
final class TVTitleRulesViewController: TVSettingsScaffold {
    private static let resetID = "titleRules.reset"

    private let key: String
    private let name: String
    private let isShow: Bool
    private let heading: TVSettingsHeading
    private var rules: [TitleRule] = []
    /// Set once on the main actor and removed in deinit, which runs off it; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    init(ratingKey: String, name: String, isShow: Bool) {
        key = TitleRulesStore.key(ratingKey: ratingKey)
        self.name = name
        self.isShow = isShow
        heading = TVSettingsHeading(title: name, body: TitleRulesCopy.pageTitle)
        super.init()
        title = name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        observer = NotificationCenter.default.addObserver(forName: TitleRulesStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        render()
    }

    override func rowDidSelect(_ id: String) {
        if id == Self.resetID {
            TitleRulesStore.update(key, name: name, isShow: isShow) { $0 = TitlePlaybackRules() }
            render()
            leaveReset()
            return
        }
        guard let rule = rules.first(where: { Self.rowID($0.id) == id }) else { return }
        TVNavigation.push(TVTitleRuleChoiceViewController(key: key, name: name, isShow: isShow, rule: rule.id), from: self)
    }

    override func rowDidFocus(_ id: String?) {
        heading.setBody(rules.first { Self.rowID($0.id) == id }?.explanation ?? TitleRulesCopy.pageTitle)
    }

    /// Takes the focus off Use Settings for Everything, which giving everything back has just greyed out, to the first rule.
    private func leaveReset() {
        focusMemory.reset()
        collectionView.remembersLastFocusedIndexPath = false
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        collectionView.remembersLastFocusedIndexPath = true
    }

    private func render() {
        let kept = TitleRulesStore.rules(for: key)
        rules = TitleRule.all(for: kept, isShow: isShow)
        var rows = rules.map { rule in
            TVRowItem(id: Self.rowID(rule.id), title: rule.title, value: rule.value, symbol: rule.symbol, accessory: .chevron)
        }
        rows.append(TVRowItem(id: Self.resetID, title: TitleRulesCopy.useSettingsForAll, symbol: "arrow.counterclockwise", isDestructive: true,
                              isEnabled: kept.hasRules))
        setRows(rows)
    }

    static func rowID(_ id: TitleRule.ID) -> String {
        "titleRules.\(id.identifier)"
    }
}

/// The choices of one of a title's rules on the Apple TV, Settings' own first, the one followed now checked. Selecting
/// one keeps it at once; Back returns.
final class TVTitleRuleChoiceViewController: TVSettingsScaffold {
    private let key: String
    private let name: String
    private let isShow: Bool
    private let ruleID: TitleRule.ID
    private var rule: TitleRule?

    init(key: String, name: String, isShow: Bool, rule: TitleRule.ID) {
        self.key = key
        self.name = name
        self.isShow = isShow
        ruleID = rule
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? {
        rule?.choices.firstIndex(where: \.isSelected).map(Self.rowID)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        render()
        installHeading(TVSettingsHeading(title: rule?.title ?? name, body: rule?.explanation))
        title = rule?.title
    }

    override func rowDidSelect(_ id: String) {
        guard let choice = rule?.choices.indices.first(where: { Self.rowID($0) == id }).flatMap({ rule?.choices[$0] }) else { return }
        TitleRulesStore.update(key, name: name, isShow: isShow, choice.apply)
        render()
    }

    private func render() {
        let kept = TitleRulesStore.rules(for: key)
        rule = TitleRule.all(for: kept, isShow: isShow, present: ruleID.kind.map { [$0] } ?? []).first { $0.id == ruleID }
        setRows((rule?.choices ?? []).enumerated().map { index, choice in
            TVRowItem(id: Self.rowID(index), title: choice.title, subtitle: choice.detail, accessory: choice.isSelected ? .checkmark : .none)
        })
    }

    private static func rowID(_ index: Int) -> String {
        "choice.\(index)"
    }
}

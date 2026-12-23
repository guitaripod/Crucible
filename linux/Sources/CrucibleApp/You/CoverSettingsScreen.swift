import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Settings' Spoilers & Scores: the ready-made mixes, a rule for each thing that can be blurred, how many shows and movies have
/// an answer of their own, and whether the person's other devices follow.
@MainActor
final class CoverSettingsScreen: GroupedSettingsPage {
    private enum RowID {
        static let presetPrefix = "covers.preset."
        static let topicPrefix = "covers.topic."
        static let exceptions = "covers.exceptions"
        static let forget = "covers.forget"
        static let devices = "covers.devices"
    }

    private var coverWatch: CoverWatch?
    private var syncObserver: (any NSObjectProtocol)?
    private weak var openMenu: MenuView?

    init() {
        super.init(title: CoverCopy.title, detail: CoverCopy.howTo)
        coverWatch = CoverWatch { [weak self] in self?.render() }
        render()
    }

    override func screenDidAppear() {
        render()
        guard syncObserver == nil else { return }
        syncObserver = NotificationCenter.default.addObserver(forName: .choiceSyncChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
    }

    override func screenWillDisappear() {
        syncObserver.map { NotificationCenter.default.removeObserver($0) }
        syncObserver = nil
        openMenu?.dismiss()
    }

    private func render() {
        let book = CoverBook.shared
        let current = book.preset
        var sections = [Section(title: CoverCopy.presets, rows: CoverPreset.allCases.map { preset in
            RowItem(id: RowID.presetPrefix + preset.rawValue, title: CoverCopy.title(preset), subtitle: CoverCopy.explanation(preset),
                    symbol: Symbol(CoverCopy.symbol(preset)), accessory: preset == current ? .checkmark : .none)
        })]
        sections += CoverTopic.Group.allCases.map { group in
            Section(title: CoverCopy.title(group), rows: group.topics.map { topic in
                .choice(id: RowID.topicPrefix + topic.rawValue, title: CoverCopy.title(topic), subtitle: CoverCopy.explanation(topic),
                        options: topic.rules.map(CoverCopy.title), selected: topic.rules.firstIndex(of: book.rule(for: topic)), symbol: Symbol(CoverCopy.symbol(topic)))
            })
        }
        let count = book.exceptionCount
        var rest = [RowItem(id: RowID.exceptions, title: CoverCopy.exceptions, value: TitleRulesCopy.listValue(count), symbol: "film", isStatic: true)]
        if count > 0 { rest.append(RowItem(id: RowID.forget, title: CoverCopy.forgetExceptions, symbol: "arrow.counterclockwise", isDestructive: true)) }
        rest.append(RowItem(id: RowID.devices, title: CoverCopy.devices, subtitle: CoverCopy.syncNote(), symbol: "arrow.triangle.2.circlepath", isStatic: true))
        sections.append(Section(title: CoverCopy.everywhere, rows: rest))
        show(sections)
    }

    private func topic(_ id: String) -> CoverTopic? {
        guard id.hasPrefix(RowID.topicPrefix) else { return nil }
        return CoverTopic(rawValue: String(id.dropFirst(RowID.topicPrefix.count)))
    }

    override func rowSelected(_ id: String, anchor: Rect?) {
        guard let window else { return }
        if id.hasPrefix(RowID.presetPrefix), let preset = CoverPreset(rawValue: String(id.dropFirst(RowID.presetPrefix.count))) {
            CoverBook.shared.apply(preset)
        } else if id == RowID.forget {
            AlertView.confirm(title: CoverCopy.forgetExceptions + "?", message: CoverCopy.forgetExceptionsMessage, confirm: CoverCopy.followSettings,
                              in: window) { CoverBook.shared.forgetExceptions() }
        } else if let topic = topic(id) {
            openMenu?.dismiss()
            let current = CoverBook.shared.rule(for: topic)
            let menu = MenuView(title: CoverCopy.title(topic), items: topic.rules.map {
                MenuView.Item(id: $0.rawValue, title: CoverCopy.title($0), isChecked: $0 == current)
            }, anchor: anchor ?? self.anchor(for: id))
            menu.onSelect = { chosen in CoverRule(rawValue: chosen.id).map { CoverBook.shared.set($0, for: topic) } }
            openMenu = menu
            menu.present(in: window)
        }
    }

    override func optionChosen(_ id: String, index: Int) {
        guard let topic = topic(id), topic.rules.indices.contains(index) else { return }
        CoverBook.shared.set(topic.rules[index], for: topic)
    }
}

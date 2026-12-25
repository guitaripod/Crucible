import CrucibleCore
import CrucibleDesign
import UIKit

/// Home's rows on Apple TV in the order Home draws them. Select turns a row on or off. Holding Select makes the rows wiggle and
/// picks that one up: Up and Down carry it, Select puts it down or picks up another, and Done or Back ends it. Opened from Home
/// by holding a row's title there, it starts that way, and Done or Back returns to Home.
final class TVHomeRowsViewController: TVSettingsScaffold {
    private static let resetID = "homeRows.reset"
    private static let doneID = "homeRows.done"
    /// The shortest time between two steps of a carried row, so one swipe does not send it down the whole list.
    private static let stepInterval: TimeInterval = 0.11

    private let heading: TVSettingsHeading
    private let opensArranging: Bool
    private var isArranging: Bool
    private var carried: HomeRow?
    private var lastStep: TimeInterval = 0
    private lazy var back = UITapGestureRecognizer(target: self, action: #selector(backPressed))

    /// `arranging` opens the list with its rows wiggling and `row` picked up, if one is named.
    init(arranging: Bool = false, carrying row: HomeRow? = nil) {
        opensArranging = arranging
        isArranging = arranging
        carried = row
        heading = TVSettingsHeading(title: SettingsCatalog.title(.homeRows), body: SettingsCatalog.explanation(.homeRows))
        super.init()
        title = SettingsCatalog.title(.homeRows)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        collectionView.addGestureRecognizer(TVHoldRecognizer { [weak self] in self?.held() })
        back.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        back.isEnabled = false
        view.addGestureRecognizer(back)
        refreshRows()
        showHint()
    }

    override var preferredFocusRowID: String? {
        carried.map(Self.rowID)
    }

    override func rowDidSelect(_ id: String) {
        switch id {
        case Self.resetID:
            HomeLayout.reset()
            carried = nil
        case Self.doneID:
            endArranging()
            return
        default:
            guard let row = Self.row(for: id) else { return }
            if isArranging {
                carried = carried == row ? nil : row
            } else {
                HomeLayout.setOn(row, !HomeLayout.isOn(row))
            }
        }
        refreshRows()
    }

    override func rowDidFocus(_ id: String?) {
        guard !isArranging else { return }
        heading.setBody(Self.row(for: id ?? "")?.explanation ?? SettingsCatalog.explanation(.homeRows))
    }

    func collectionView(_ collectionView: UICollectionView, shouldUpdateFocusIn context: UICollectionViewFocusUpdateContext) -> Bool {
        guard isArranging, let carried, !context.focusHeading.isEmpty else { return true }
        if context.focusHeading.contains(.down) {
            step(carried, by: 1)
        } else if context.focusHeading.contains(.up) {
            step(carried, by: -1)
        }
        return false
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        wiggle(cell, at: indexPath)
    }

    private func step(_ row: HomeRow, by offset: Int) {
        let now = CACurrentMediaTime()
        let entries = HomeLayout.entries()
        guard now - lastStep >= Self.stepInterval, let index = entries.firstIndex(where: { $0.row == row }), entries.indices.contains(index + offset) else { return }
        lastStep = now
        HomeLayout.move(from: index, to: index + offset)
        refreshRows()
        UIAccessibility.post(notification: .announcement, argument: ArrangeCopy.moved(row.title, to: index + offset + 1, of: entries.count))
    }

    private func beginArranging(carrying row: HomeRow) {
        isArranging = true
        carried = row
        refreshRows()
        showHint()
    }

    private func endArranging() {
        guard !opensArranging else {
            TVNavigation.pop(from: self)
            return
        }
        isArranging = false
        carried = nil
        refreshRows()
        showHint()
    }

    private func showHint() {
        back.isEnabled = isArranging && !opensArranging
        heading.setBody(isArranging ? ArrangeCopy.remoteRows : SettingsCatalog.explanation(.homeRows))
    }

    private func refreshRows() {
        var rows = HomeLayout.entries().map { entry in
            TVRowItem(
                id: Self.rowID(entry.row),
                title: entry.row.title,
                value: entry.isOn ? String(localized: "On") : String(localized: "Off"),
                symbol: isArranging && carried == entry.row ? "arrow.up.and.down" : entry.row.symbol
            )
        }
        if isArranging { rows.append(TVRowItem(id: Self.doneID, title: ArrangeCopy.done, symbol: "checkmark")) }
        rows.append(TVRowItem(id: Self.resetID, title: String(localized: "Reset Order", comment: "Row that puts Home's rows back in their default order and turns them all on"), symbol: "arrow.counterclockwise"))
        setRows(rows)
        for path in collectionView.indexPathsForVisibleItems {
            collectionView.cellForItem(at: path).map { wiggle($0, at: path) }
        }
    }

    /// Shakes every row but the one being carried, and keeps Done and Reset Order still.
    private func wiggle(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        let row = rowID(at: indexPath).flatMap(Self.row)
        if isArranging, let row, row != carried {
            Wiggle.start(cell.contentView, index: indexPath.item, degrees: 0.3)
        } else {
            Wiggle.stop(cell.contentView)
        }
    }

    private func held() {
        guard let cell = collectionView.visibleCells.first(where: \.isFocused),
              let row = collectionView.indexPath(for: cell).flatMap(rowID).flatMap(Self.row) else { return }
        beginArranging(carrying: row)
    }

    @objc private func backPressed() {
        endArranging()
    }

    private static func rowID(_ row: HomeRow) -> String {
        "homeRows.\(row.rawValue)"
    }

    private static func row(for id: String) -> HomeRow? {
        HomeRow.allCases.first { rowID($0) == id }
    }
}

import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The sheet the player's `…` menu opens: which controls the deck's second row carries, and how far its skip buttons
/// jump. Both are the app's own preferences, so the choice holds for the next player and Settings shows the same values.
@MainActor
final class PlayerControlsSheet: UITableViewController {
    /// Called after a change has been stored, so the deck behind the sheet takes it up at once.
    var onChanged: (() -> Void)?

    private let controls = PlayerDeckControl.selectable
    private var chosen: [PlayerDeckControl] = Preferences.playerDeckControls

    init() {
        super.init(style: .insetGrouped)
        title = String(localized: "Player Controls", comment: "Title of the sheet that chooses the player's controls")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "control")
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Done"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )
        tableView.accessibilityIdentifier = "player.controls.sheet"
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        2
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? controls.count : 2
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0
            ? String(localized: "Second Row", comment: "Heading of the sheet section choosing the player's controls")
            : String(localized: "Skip", comment: "Heading of the sheet section choosing the player's skip distances")
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 else { return nil }
        return String(localized: "These sit in the row under the transport. Everything else stays in the player's … menu.", comment: "Footer of the sheet section choosing the player's controls")
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "control", for: indexPath)
        var content = cell.defaultContentConfiguration()
        if indexPath.section == 0 {
            let control = controls[indexPath.row]
            content.text = control.title
            content.image = UIImage(systemName: control.symbol)
            cell.accessoryType = chosen.contains(control) ? .checkmark : .none
            cell.accessoryView = nil
            cell.selectionStyle = .default
            cell.accessibilityIdentifier = "player.controls.\(control.rawValue)"
        } else {
            let isBack = indexPath.row == 0
            content.text = isBack
                ? String(localized: "Back", comment: "The player's back skip distance")
                : String(localized: "Ahead", comment: "The player's forward skip distance")
            cell.accessoryType = .none
            cell.selectionStyle = .none
            let current = isBack ? Preferences.skipBackSeconds : Preferences.skipForwardSeconds
            let button = UIButton(configuration: .plain())
            button.showsMenuAsPrimaryAction = true
            button.menu = skipMenu(seconds: current, isBack: isBack)
            button.isPointerInteractionEnabled = true
            button.setTitle(SkipRule.label(for: current), for: .normal)
            button.titleLabel?.font = Theme.Font.body
            button.sizeToFit()
            cell.accessoryView = button
            cell.accessibilityIdentifier = isBack ? "player.controls.skipBack" : "player.controls.skipAhead"
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 0 else { return }
        let control = controls[indexPath.row]
        if let index = chosen.firstIndex(of: control) {
            chosen.remove(at: index)
        } else {
            chosen.append(control)
        }
        Preferences.playerDeckControls = chosen
        Haptics.selection()
        tableView.reloadRows(at: [indexPath], with: .none)
        onChanged?()
    }

    /// The four distances the deck offers, plus whichever of the longer ones Settings has set, so a value is never
    /// shown as one it is not.
    private func skipMenu(seconds current: Int, isBack: Bool) -> UIMenu {
        var choices = [5, 10, 15, 30]
        if !choices.contains(current) { choices.append(current) }
        let actions = choices.map { seconds in
            UIAction(title: SkipRule.label(for: seconds), state: seconds == current ? .on : .off) { [weak self] _ in
                if isBack {
                    Preferences.skipBackSeconds = seconds
                } else {
                    Preferences.skipForwardSeconds = seconds
                }
                Haptics.selection()
                self?.tableView.reloadData()
                self?.onChanged?()
            }
        }
        return UIMenu(children: actions)
    }
}

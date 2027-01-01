import CrucibleCore
import CrucibleDesign
import UIKit

/// About: the app's identity on the left, version, build, licence, source, the support address and the
/// open-source credits on the right.
final class TVAboutViewController: TVSettingsScaffold {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "About Crucible")
        buildContextColumn()
        setRows(rows())
    }

    private func buildContextColumn() {
        let glyph = CrystalGlyphView()
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.isAccessibilityElement = false

        let nameLabel = UILabel()
        nameLabel.text = "Crucible"
        nameLabel.font = Theme.Font.title1
        nameLabel.textColor = Theme.Color.label
        nameLabel.accessibilityTraits = .header

        let versionLabel = UILabel()
        versionLabel.text = String(localized: "Version \(AppInfo.versionSummary)")
        versionLabel.font = Theme.Font.callout
        versionLabel.textColor = Theme.Color.labelSecondary

        let licenseLabel = UILabel()
        licenseLabel.text = AppInfo.licenseSummary
        licenseLabel.font = Theme.Font.body
        licenseLabel.textColor = Theme.Color.labelSecondary
        licenseLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [glyph, nameLabel, versionLabel, licenseLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Space.xs
        stack.setCustomSpacing(Theme.Space.l, after: versionLabel)
        NSLayoutConstraint.activate([
            glyph.widthAnchor.constraint(equalToConstant: 220),
            glyph.heightAnchor.constraint(equalToConstant: 220),
        ])
        let panel = TVReadOnlyPanel(wrapping: stack) {
            String(localized: "Crucible. Version \(AppInfo.versionSummary). \(AppInfo.licenseSummary)")
        }
        panel.accessibilityIdentifier = "about.context"
        installContext(panel)
    }

    private func rows() -> [TVRowItem] {
        var rows = [
            TVRowItem(id: "about.version", title: String(localized: "Version"), value: AppInfo.versionText, symbol: "info.circle"),
            TVRowItem(id: "about.build", title: String(localized: "Build", comment: "Build number of the app"), value: AppInfo.buildText, symbol: "hammer"),
            TVRowItem(id: "about.license", title: String(localized: "License"), value: AppInfo.licenseName, symbol: "doc.text", accessory: .chevron),
        ]
        if let source = AppInfo.sourceURL {
            rows.append(TVRowItem(
                id: "about.source",
                title: String(localized: "Source Code"),
                subtitle: (source.host ?? "") + source.path,
                symbol: "chevron.left.forwardslash.chevron.right"
            ))
        }
        if BugBoardDoor.current == nil, let issues = AppInfo.issuesURL {
            rows.append(TVRowItem(id: "about.support", title: String(localized: "Support"), subtitle: (issues.host ?? "") + issues.path, symbol: "questionmark.bubble"))
        }
        for credit in AppInfo.acknowledgements {
            rows.append(TVRowItem(
                id: "about.credit.\(credit.name)",
                title: credit.name,
                subtitle: (credit.url.host ?? "") + credit.url.path,
                value: credit.license,
                symbol: "shippingbox",
                accessory: .chevron
            ))
        }
        return rows
    }

    override func rowDidSelect(_ id: String) {
        if id == "about.license" {
            read(AppInfo.licenseText, called: AppInfo.licenseName)
        } else if let credit = AppInfo.acknowledgements.first(where: { "about.credit.\($0.name)" == id }) {
            read(credit.text, called: credit.name)
        }
    }

    private func read(_ license: String, called title: String) {
        present(TVSynopsisViewController(title: title, text: license), animated: TVMotion.animationsEnabled)
    }
}

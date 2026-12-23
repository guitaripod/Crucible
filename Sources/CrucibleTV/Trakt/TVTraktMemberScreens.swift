import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
import UIKit

/// A Trakt member on Apple TV: who they are on the left; Follow, what they are watching, what they wrote lately, Block and
/// Report on the right.
final class TVTraktMemberViewController: TVSettingsScaffold {
    private var user: TraktUser
    private var watching: TraktWatchingNow?
    private var following: TraktCommunity.Following?
    private var comments: [TraktUserComment] = []
    private let column = TVMemberColumn()
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var translationObserver: (any NSObjectProtocol)?

    init(user: TraktUser) {
        self.user = user
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let translationObserver { NotificationCenter.default.removeObserver(translationObserver) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installContext(column)
        translationObserver = TVCommunityScreens.observeTranslations { [weak self] in
            guard let self, !self.comments.isEmpty else { return }
            self.render()
        }
        column.show(user)
        presentState(.skeleton(.rows(count: 5)))
        let handle = user.handle
        Task { [weak self] in
            async let profile = try? TraktCommunity.shared.profile(handle)
            async let watching = TraktCommunity.shared.watchingNow(handle)
            async let following = TraktCommunity.shared.following(handle)
            async let comments = try? TraktCommunity.shared.comments(by: handle, page: 1, limit: 10)
            let (loadedProfile, loadedWatching, loadedFollowing, loadedComments) = await (profile, watching, following, comments)
            guard let self else { return }
            if let loadedProfile { self.user = loadedProfile.keepingAvatar(of: self.user) }
            self.watching = loadedWatching
            self.following = loadedFollowing
            self.comments = loadedComments?.items ?? []
            self.presentState(nil)
            self.render()
        }
    }

    override var preferredFocusRowID: String? { isMe ? nil : "member.follow" }

    private var isMe: Bool { TraktAccount.shared.profile?.username == user.username }

    override func coversChanged() {
        guard !isShowingState else { return }
        render()
    }

    private func render() {
        column.show(user)
        var rows: [TVRowItem] = []
        if !isMe, let following {
            let title: String
            let symbol: String
            switch following {
            case .notFollowing: (title, symbol) = (TraktCommunityCopy.follow, "person.badge.plus")
            case .following: (title, symbol) = (TraktCommunityCopy.following, "checkmark.circle.fill")
            case .requested: (title, symbol) = (TraktCommunityCopy.requested, "clock")
            }
            rows.append(TVRowItem(id: "member.follow", title: title, symbol: symbol))
        }
        if let watching {
            rows.append(TVRowItem(id: "member.watching", title: watching.title, subtitle: watching.subtitle, value: TraktCommunityCopy.watchingNowLabel, symbol: "play.tv.fill", isStatic: true))
        }
        for entry in comments {
            let row = TVRowItem(
                id: "member.comment.\(entry.comment.id)",
                title: entry.itemTitle ?? TraktCommunityCopy.comments,
                value: TraktCommunityCopy.age(entry.comment.createdAt),
                symbol: entry.comment.isReview ? "text.quote" : "text.bubble",
                accessory: .chevron
            )
            rows.append(TVCommunityScreens.row(row, showing: entry.comment, revealed: false, areCommentsCovered: CoverBook.shared.coversComments(on: entry.subject)))
        }
        if !isMe {
            if TraktCommunity.shared.isBlocked(user.handle) {
                rows.append(TVRowItem(id: "member.block", title: TraktCommunityCopy.unblock, symbol: "person.crop.circle.badge.checkmark"))
            } else {
                rows.append(TVRowItem(id: "member.block", title: TraktCommunityCopy.block, symbol: "hand.raised", isDestructive: true))
            }
            rows.append(TVRowItem(id: "member.report", title: TraktCommunityCopy.report, symbol: "flag", accessory: .chevron))
        }
        setRows(rows)
    }

    override func rowDidSelect(_ id: String) {
        let handle = user.handle
        switch id {
        case "member.follow":
            let follow = (following ?? .notFollowing) == .notFollowing
            Task { [weak self] in
                do {
                    self?.following = try await TraktCommunity.shared.setFollowing(follow, handle: handle)
                } catch {
                    self?.presentAlert(title: TraktCopy.name, message: error.localizedDescription)
                }
                self?.render()
            }
        case "member.block" where TraktCommunity.shared.isBlocked(handle):
            Task { [weak self] in
                do { try await TraktCommunity.shared.unblock(handle) } catch { self?.presentAlert(title: TraktCopy.name, message: error.localizedDescription) }
                self?.render()
            }
        case "member.block":
            presentConfirmation(title: TraktCommunityCopy.blockTitle, message: TraktCommunityCopy.blockMessage, confirmTitle: TraktCommunityCopy.block) { [weak self] in
                Task { [weak self] in
                    do {
                        try await TraktCommunity.shared.block(handle)
                        self?.following = .notFollowing
                    } catch {
                        self?.presentAlert(title: TraktCopy.name, message: error.localizedDescription)
                    }
                    self?.render()
                }
            }
        case "member.report":
            guard presentedViewController == nil else { return }
            let sheet = UIAlertController(title: TraktCommunityCopy.reportTitle, message: nil, preferredStyle: .actionSheet)
            for reason in TraktUserReportReason.allCases {
                sheet.addAction(UIAlertAction(title: reason.title, style: .default) { [weak self] _ in
                    Task { [weak self] in
                        do {
                            try await TraktCommunity.shared.report(user: handle, reason: reason)
                            self?.presentAlert(title: TraktCommunityCopy.reported)
                        } catch {
                            self?.presentAlert(title: TraktCopy.name, message: error.localizedDescription)
                        }
                    }
                })
            }
            sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            present(sheet, animated: TVMotion.animationsEnabled)
        default:
            guard id.hasPrefix("member.comment."), let commentID = Int(id.dropFirst(15)), let entry = comments.first(where: { $0.comment.id == commentID }) else { return }
            TVNavigation.push(TVCommentThreadViewController(comment: entry.comment, subject: entry.subject, titleName: entry.itemTitle), from: self)
        }
    }
}

/// A member's face, name, badges, where they are, since when and what they say about themselves.
final class TVMemberColumn: TVReadOnlyPanel {
    private let avatar = TraktAvatarView(diameter: 200)
    private let name = UILabel()
    private let details = UILabel()
    private let about = UILabel()
    private var spoken: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        name.font = Theme.Font.title2
        name.textColor = Theme.Color.label
        name.numberOfLines = 2
        details.font = TVFont.cardSubtitle
        details.textColor = Theme.Color.labelSecondary
        details.numberOfLines = 0
        about.font = Theme.Font.callout
        about.textColor = Theme.Color.label
        about.numberOfLines = 8
        let stack = UIStackView(arrangedSubviews: [avatar, name, details, about])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.setCustomSpacing(32, after: avatar)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        spokenLabel = { [weak self] in self?.spoken }
        accessibilityIdentifier = "trakt.member.column"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ user: TraktUser) {
        avatar.configure(user)
        name.text = user.displayName
        var facts = ["@\(user.username)"]
        if user.isVIP { facts.append(user.vipYears.map(TraktCommunityCopy.vipYears) ?? TraktCommunityCopy.vip) }
        if user.isDirector { facts.append(TraktCommunityCopy.director) }
        if let location = user.location { facts.append(location) }
        if let joined = user.joinedAt { facts.append(TraktCommunityCopy.joined(joined)) }
        details.text = facts.joined(separator: "  ·  ")
        about.text = user.isPrivate ? TraktCommunityCopy.privateProfile : user.about
        about.isHidden = about.text == nil
        spoken = [user.displayName, details.text, about.text].compactMap { $0 }.joined(separator: ", ")
    }
}

/// A list of members on Apple TV, such as who is watching a title right now, each opening their page.
final class TVTraktMembersViewController: TVSettingsScaffold {
    private let users: [TraktUser]
    private let heading: TVSettingsHeading

    init(title: String, detail: String?, users: [TraktUser]) {
        self.users = users
        heading = TVSettingsHeading(title: title, body: detail)
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        setRows(users.map { user in
            TVRowItem(id: "member.\(user.username)", title: user.displayName, subtitle: "@\(user.username)", value: user.isVIP ? TraktCommunityCopy.vip : nil, symbol: "person.crop.circle", accessory: .chevron)
        })
    }

    override func rowDidSelect(_ id: String) {
        guard let user = users.first(where: { "member.\($0.username)" == id }) else { return }
        TVNavigation.push(TVTraktMemberViewController(user: user), from: self)
    }
}

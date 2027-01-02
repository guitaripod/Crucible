import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// What to Watch on iPhone and iPad: a sentence about what the person feels like, then picks from their own library,
/// each with a reason. It says what is sent before anything is, and nothing is sent until they ask. In the demo
/// there is no field: its example requests are the ones that have an answer, and the one asked stays marked.
///
/// A viewer without Crucible Pro gets one real answer (`ProTasteStore`): the first pick as it is, and the others
/// sealed, showing why each was chosen but not what it is, until Pro is on.
final class WhatToWatchViewController: UIViewController, UICollectionViewDelegate, UITextFieldDelegate {
    private enum Phase {
        case asking
        case working(WatchStep)
        case answered(WatchAnswer)
        case failed(WatchFailure)
    }

    private enum Section: Hashable {
        case picks
    }

    /// A row of the answer: the request it answers, a pick, the line and button between the first pick of a taste and
    /// the sealed ones, the button for a fresh set, or a placeholder while the answer is made. A sealed pick is the
    /// same row as the pick it becomes (`seals`), so Crucible Pro opens it where it stands.
    private enum Row: Hashable {
        case request
        case pick(String)
        case seal
        case more
        case skeleton(Int)
    }

    /// Above what a button asks for its words, so the header and the list are as wide as the screen says and never as wide
    /// as an example. At equal priorities the two took turns where a bar stands at one side, as on iPhone Duo's outer
    /// screen: the wider header reached under the bar, its margin grew, the words wrapped and it was narrow again.
    private static let widthPriority = UILayoutPriority(999)
    private let api: APIClient
    private let session: WatchSession
    private let answersExamplesOnly = !HostedBrain.takesAnyRequest
    private var exampleButtons: [UIButton] = []
    private let field = UITextField()
    private let examples = UIStackView()
    private let privacyCard = UIView()
    private let explanationLabel = UILabel()
    private let statusRow = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let failureLabel = UILabel()
    private let header = UIStackView()
    private lazy var suggestButton = Self.button(WatchCopy.suggest, filled: true) { [weak self] in self?.suggest() }
    private lazy var shuffleButton: UIButton = {
        let button = Self.button(String(localized: "Surprise Me"), filled: false, symbol: "shuffle") { [weak self] in self?.surprise() }
        button.accessibilityIdentifier = "watch.shuffle"
        button.configuration?.baseForegroundColor = Theme.Color.accentText
        return button
    }()
    private lazy var retryButton = Self.button(WatchCopy.tryAgain, filled: false) { [weak self] in self?.suggest() }
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: Self.layout())
    private var dataSource: UICollectionViewDiffableDataSource<Section, Row>?
    private var coverWatch: CoverWatch?
    private var work: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    private var watchlistTask: Task<Void, Never>?
    private var playerCoordinator: PlayerCoordinator?
    /// The answer on screen was given as a taste, so all but its first pick stay sealed until Crucible Pro is on.
    private var answerIsTaste = false
    /// Every pick shown for the current request, so asking for something else leaves them out.
    private var shownIDs: Set<String> = []
    /// What the account's watchlist holds, read when the screen opens; `watchlistLoaded` says whether that read
    /// answered, so the pick menus do not offer a change before they know which way it goes.
    private var listedGuids: Set<String> = []
    private var watchlistLoaded = false
    private var isFindingMore = false
    private var scrollsToAnswerTop = false
    private var pickRatingOverrides: [String: UserRating] = [:]
    private var clearedPickRatings: Set<String> = []
    private var pickRatingTasks: [String: Task<Void, Never>] = [:]
    private lazy var proObservation = ProObservation { [weak self] in self?.unsealIfProArrived() }
    private var phase: Phase = .asking {
        didSet { render() }
    }

    init(api: APIClient) {
        self.api = api
        self.session = WatchSession(api: api)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        work?.cancel()
        moreTask?.cancel()
        watchlistTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = WatchCopy.title
        view.backgroundColor = Theme.Color.canvas
        navigationItem.largeTitleDisplayMode = .never
        buildHeader()
        buildList()
        loadWatchlist()
        _ = proObservation
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        render()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("what_to_watch", feature: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent {
            work?.cancel()
            moreTask?.cancel()
            watchlistTask?.cancel()
        }
    }

    private var request: String {
        WatchPicker.cleaned(field.text ?? "")
    }

    private func buildHeader() {
        field.placeholder = WatchCopy.placeholder
        field.font = Theme.Font.body
        field.adjustsFontForContentSizeCategory = true
        field.textColor = Theme.Color.label
        field.backgroundColor = Theme.Color.surface
        field.layer.cornerRadius = Theme.Radius.s
        field.layer.cornerCurve = .continuous
        field.layer.borderWidth = 1
        field.leftView = Self.fieldIcon()
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: Theme.Space.s, height: Theme.Space.s))
        field.rightViewMode = .unlessEditing
        field.clearButtonMode = .whileEditing
        field.returnKeyType = .go
        field.enablesReturnKeyAutomatically = true
        field.delegate = self
        field.accessibilityIdentifier = "watch.field"
        field.accessibilityLabel = WatchCopy.title
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        field.addAction(UIAction { [weak self] _ in self?.updateSuggestButton() }, for: .editingChanged)
        field.addAction(UIAction { [weak self] _ in self?.applyFieldBorder() }, for: .editingDidBegin)
        field.addAction(UIAction { [weak self] _ in self?.applyFieldBorder() }, for: .editingDidEnd)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyFieldBorder()

        suggestButton.accessibilityIdentifier = "watch.suggest"
        suggestButton.setContentHuggingPriority(.required, for: .horizontal)
        suggestButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let ask = UIStackView(arrangedSubviews: [field, suggestButton])
        ask.axis = .horizontal
        ask.spacing = Theme.Space.xs
        ask.alignment = .center
        ask.isHidden = answersExamplesOnly

        examples.axis = .vertical
        examples.spacing = Theme.Space.xs
        examples.alignment = .leading
        exampleButtons = WatchCopy.examples.enumerated().map { place, example in
            let symbol = Self.exampleSymbols[place % Self.exampleSymbols.count]
            let button = Self.button(example, filled: false, symbol: symbol) { [weak self] in
                self?.field.text = example
                self?.updateSuggestButton()
                self?.suggest()
            }
            button.accessibilityIdentifier = "watch.example.\(place)"
            button.configurationUpdateHandler = { button in
                button.configuration = Self.capsule(example, filled: button.isSelected, symbol: symbol)
            }
            return button
        }
        exampleButtons.forEach(examples.addArrangedSubview)
        examples.addArrangedSubview(shuffleButton)
        examples.setCustomSpacing(Theme.Space.s, after: exampleButtons.last ?? shuffleButton)

        Self.style(explanationLabel, font: Theme.Font.footnote, color: Theme.Color.labelSecondary)
        explanationLabel.text = WatchCopy.explanation
        let lockView = UIImageView(image: UIImage(systemName: "lock.shield", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)))
        lockView.tintColor = Theme.Color.labelTertiary
        lockView.contentMode = .scaleAspectFit
        lockView.setContentHuggingPriority(.required, for: .horizontal)
        lockView.translatesAutoresizingMaskIntoConstraints = false
        let privacyRow = UIStackView(arrangedSubviews: [lockView, explanationLabel])
        privacyRow.axis = .horizontal
        privacyRow.alignment = .top
        privacyRow.spacing = Theme.Space.s
        privacyCard.backgroundColor = Theme.Color.surface
        privacyCard.layer.cornerRadius = Theme.Radius.m
        privacyCard.layer.cornerCurve = .continuous
        privacyCard.layer.borderWidth = 1
        privacyRow.pin(to: privacyCard, insets: NSDirectionalEdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        NSLayoutConstraint.activate([
            lockView.widthAnchor.constraint(equalToConstant: 22),
            lockView.heightAnchor.constraint(equalToConstant: 22),
        ])
        applyPrivacyBorder()

        Self.style(statusLabel, font: Theme.Font.subheadline, color: Theme.Color.labelSecondary)
        statusLabel.accessibilityIdentifier = "watch.status"
        spinner.startAnimating()
        statusRow.axis = .horizontal
        statusRow.spacing = Theme.Space.xs
        statusRow.alignment = .center
        statusRow.addArrangedSubview(spinner)
        statusRow.addArrangedSubview(statusLabel)
        Self.style(failureLabel, font: Theme.Font.callout, color: Theme.Color.label)
        failureLabel.accessibilityIdentifier = "watch.failure"

        let retryRow = UIStackView(arrangedSubviews: [retryButton, UIView()])
        retryRow.axis = .horizontal
        [ask, statusRow, failureLabel, retryRow, examples, privacyCard].forEach(header.addArrangedSubview)
        header.axis = .vertical
        header.spacing = Theme.Space.m
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Theme.Space.s, leading: Theme.Space.l, bottom: Theme.Space.s, trailing: Theme.Space.l)
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: WhatToWatchViewController, _: UITraitCollection) in
            controller.applyFieldBorder()
            controller.applyPrivacyBorder()
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            header.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.readableWidth + 2 * Theme.Space.l),
            header.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor),
        ])
        let headerWidth = header.widthAnchor.constraint(equalTo: view.readableContentGuide.widthAnchor, constant: 2 * Theme.Space.l)
        headerWidth.priority = Self.widthPriority
        headerWidth.isActive = true
    }

    private func buildList() {
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .onDrag
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: header.bottomAnchor),
            collectionView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            collectionView.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.readableWidth + 2 * Theme.Space.l),
            collectionView.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        let listWidth = collectionView.widthAnchor.constraint(equalTo: view.readableContentGuide.widthAnchor, constant: 2 * Theme.Space.l)
        listWidth.priority = Self.widthPriority
        listWidth.isActive = true
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, row in
            guard let self else { return }
            var background = UIBackgroundConfiguration.listPlainCell()
            background.backgroundColor = .clear
            cell.backgroundConfiguration = background
            cell.accessibilityElementsHidden = false
            cell.isUserInteractionEnabled = true
            switch row {
            case .request:
                guard case .answered(let answer) = self.phase else { return }
                cell.contentConfiguration = WatchRequestConfiguration(request: answer.request, note: answer.note)
                cell.accessories = []
                cell.accessibilityIdentifier = "watch.request"
            case .more:
                cell.contentConfiguration = WatchMoreConfiguration(isLoading: self.isFindingMore) { [weak self] in
                    self?.findMore()
                }
                cell.accessories = []
                cell.accessibilityIdentifier = "watch.moreRow"
            case .skeleton:
                cell.contentConfiguration = WatchSkeletonConfiguration()
                cell.accessories = []
                cell.accessibilityElementsHidden = true
                cell.isUserInteractionEnabled = false
                cell.accessibilityIdentifier = "watch.loading"
            case .pick(let id):
                guard case .answered(let answer) = self.phase, let pick = answer.picks.first(where: { $0.id == id }) else { return }
                cell.isUserInteractionEnabled = true
                let isSealed = self.seals(pick, of: answer)
                cell.contentConfiguration = isSealed ? Self.sealedContent(for: pick) : Self.content(for: pick, posterPath: answer.item(for: pick)?.thumb)
                if !isSealed, let item = answer.item(for: pick) {
                    cell.accessories = [self.ratingAccessory(for: pick, item: item)]
                } else {
                    cell.accessories = []
                }
                cell.accessibilityIdentifier = isSealed ? "watch.sealed.\(id)" : "watch.pick.\(id)"
            case .seal:
                cell.contentConfiguration = WatchSealConfiguration(note: WatchCopy.sealedNote, action: WatchCopy.seeEveryPick) { [weak self] in
                    self?.unseal()
                }
                cell.accessories = []
                cell.accessibilityIdentifier = "watch.seal"
            }
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Row>(collectionView: collectionView) { collectionView, indexPath, row in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: row)
        }
    }

    private static func content(for pick: WatchPick, posterPath: String?) -> WatchPickConfiguration {
        var content = WatchPickConfiguration()
        content.posterPath = posterPath
        content.title = pick.title.title
        content.facts = WatchCopy.facts(pick.title)
        content.why = pick.why
        content.placeholderIcon = pick.title.kind == .show ? "tv" : "film"
        return content
    }

    /// A sealed pick says why it was chosen and nothing that names it: no title, no poster, no year or length.
    private static func sealedContent(for pick: WatchPick) -> WatchPickConfiguration {
        var content = WatchPickConfiguration()
        content.title = WatchCopy.sealedTitle
        content.why = pick.why
        content.placeholderIcon = ProLock.symbolName
        content.isSealed = true
        return content
    }

    /// The rows of an answer: the request it answers, then every pick, the line and button that seal a taste's later
    /// picks, and the button that asks for a fresh set when there is one to ask for.
    private func rows(for answer: WatchAnswer) -> [Row] {
        let picks = answer.picks.map { Row.pick($0.id) }
        guard let first = picks.first else { return [] }
        if sealsAnswer, picks.count > 1 {
            return [.request, first, .seal] + picks.dropFirst()
        }
        var rows: [Row] = [.request] + picks
        if canAskForMore {
            rows.append(.more)
        }
        return rows
    }

    private var sealsAnswer: Bool { answerIsTaste && !ProAccess.shared.hasFullAccess }

    /// Whether the screen can ask for a set the person has not seen: a taste has only the one answer, and the demo has
    /// one prepared answer per example.
    private var canAskForMore: Bool { !answerIsTaste && !answersExamplesOnly }

    /// Whether `pick` waits for Crucible Pro: every pick of a taste but its first.
    private func seals(_ pick: WatchPick, of answer: WatchAnswer) -> Bool {
        sealsAnswer && answer.picks.count > 1 && answer.picks.first?.id != pick.id
    }

    /// Opens the paywall from the sealed part of an answer. When it has closed the picks open where they stand if
    /// Crucible Pro is on by then, however it came to be.
    private func unseal() {
        ProAccess.shared.requestUnlock(.whatToWatch) { [weak self] _ in self?.unsealIfProArrived() }
    }

    /// Pro can also arrive while a sealed answer is on screen without this screen asking: a purchase made elsewhere, or
    /// a Pro Week that starts. Under a sheet the picks wait: the paywall opens them once it has closed, where the viewer
    /// sees them open and the work stays out of its way, and under any other sheet the button does.
    private func unsealIfProArrived() {
        guard ProAccess.shared.hasFullAccess, presentedViewController == nil else { return }
        openSealedPicks()
    }

    /// Opens the sealed picks where they stand: the line between them and the first pick goes, and each sealed row takes
    /// its title and poster in place. Nothing is asked again and no row is built anew, which on an iPhone XS held the
    /// screen for 60 ms when the whole list was reloaded.
    private func openSealedPicks() {
        guard answerIsTaste, case .answered(let answer) = phase, let dataSource else { return }
        answerIsTaste = false
        var snapshot = dataSource.snapshot()
        snapshot.deleteItems([.seal].filter { snapshot.indexOfItem($0) != nil })
        snapshot.reconfigureItems(answer.picks.dropFirst().map { Row.pick($0.id) }.filter { snapshot.indexOfItem($0) != nil })
        if canAskForMore, snapshot.indexOfItem(.more) == nil, let last = snapshot.itemIdentifiers.last {
            snapshot.insertItems([.more], afterItem: last)
        }
        dataSource.apply(snapshot, animatingDifferences: true)
        UIAccessibility.post(notification: .screenChanged, argument: collectionView)
    }

    private static func layout() -> UICollectionViewLayout {
        var list = UICollectionLayoutListConfiguration(appearance: .plain)
        list.backgroundColor = .clear
        list.showsSeparators = false
        return UICollectionViewCompositionalLayout.list(using: list)
    }

    private func render() {
        guard isViewLoaded else { return }
        var isAsking = false
        var step: WatchStep?
        var answer: WatchAnswer?
        var failure: WatchFailure?
        switch phase {
        case .asking: isAsking = true
        case .working(let current): step = current
        case .answered(let made): answer = made
        case .failed(let reason): failure = reason
        }
        statusRow.isHidden = step == nil
        statusLabel.text = step.map(WatchCopy.step)
        failureLabel.isHidden = failure == nil
        failureLabel.text = failure.map(WatchCopy.failure)
        retryButton.superview?.isHidden = !(failure.map(WatchCopy.canRetry) ?? false)
        examples.isHidden = !(answersExamplesOnly || isAsking || failure != nil)
        for (button, example) in zip(exampleButtons, WatchCopy.examples) {
            button.isSelected = answersExamplesOnly && !isAsking && WatchPicker.cleaned(example) == request
        }
        privacyCard.isHidden = answer != nil || step != nil
        field.isEnabled = step == nil
        updateSuggestButton()

        var rows = [Row]()
        if step != nil {
            rows = (0..<3).map { .skeleton($0) }
        } else if let answer {
            rows = self.rows(for: answer)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        snapshot.appendSections([.picks])
        snapshot.appendItems(rows)
        dataSource?.applySnapshotUsingReloadData(snapshot)
        if scrollsToAnswerTop, answer != nil {
            scrollsToAnswerTop = false
            DispatchQueue.main.async { [weak self] in
                self?.collectionView.setContentOffset(.zero, animated: false)
            }
        }
        if let failure {
            UIAccessibility.post(notification: .layoutChanged, argument: failureLabel)
            MidgarLog.notice("What to Watch showed a failure: \(failure)", category: .lifecycle)
        } else if answer != nil {
            UIAccessibility.post(notification: .screenChanged, argument: collectionView)
        }
    }

    private func updateSuggestButton() {
        var isWorking = false
        if case .working = phase { isWorking = true }
        suggestButton.isEnabled = !isWorking && !request.isEmpty
        shuffleButton.isEnabled = !isWorking
    }

    /// Asks for picks. What to Watch is part of Crucible Pro and of a Pro Week; a viewer without either is answered
    /// once on this device as a taste, and after that asking opens the paywall.
    private func suggest() {
        let request = request
        guard !request.isEmpty else { return }
        if case .working = phase { return }
        field.resignFirstResponder()
        switch ProAccess.shared.tasteAccess(to: .whatToWatch) {
        case .whole:
            run(request, asTaste: false)
        case .taste:
            run(request, asTaste: true)
        case .locked:
            ProAccess.shared.requestUnlock(.whatToWatch) { [weak self] unlocked in
                guard unlocked, let self else { return }
                self.run(request, asTaste: false)
            }
        }
    }

    private func surprise() {
        let alternatives = WatchCopy.examples.filter { WatchPicker.cleaned($0) != request }
        guard let example = alternatives.randomElement() ?? WatchCopy.examples.first else { return }
        field.text = example
        updateSuggestButton()
        suggest()
    }

    private func run(_ request: String, asTaste: Bool) {
        Haptics.selection()
        moreTask?.cancel()
        isFindingMore = false
        shownIDs = []
        scrollsToAnswerTop = false
        work?.cancel()
        phase = .working(.readingLibrary)
        let progress: @Sendable (WatchStep) -> Void = { [weak self] step in
            Task { @MainActor [weak self] in
                guard let self, case .working = self.phase else { return }
                self.phase = .working(step)
            }
        }
        work = Task { [weak self, session] in
            let result = await session.answer(request, progress: progress)
            guard !Task.isCancelled, let self else { return }
            switch result {
            case .success(let answer):
                Haptics.success()
                if asTaste { ProAccess.shared.noteTasteGiven(.whatToWatch) }
                self.answerIsTaste = asTaste
                self.shownIDs.formUnion(answer.picks.map(\.id))
                self.scrollsToAnswerTop = true
                self.phase = .answered(answer)
                self.loadWatchlist()
                DemoTour.shared.record(.whatToWatch)
            case .failure(let failure):
                Haptics.error()
                self.phase = .failed(failure)
            }
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        suggest()
        return true
    }

    /// Only a pick, sealed or not, is something to press. The request, the line between sealed picks and the fresh-set
    /// button are not rows to select.
    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        if case .pick = dataSource?.itemIdentifier(for: indexPath) { return true }
        return false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .answered(let answer) = phase, let row = dataSource?.itemIdentifier(for: indexPath) else { return }
        guard case .pick(let id) = row, let pick = answer.picks.first(where: { $0.id == id }) else { return }
        guard !seals(pick, of: answer) else {
            unseal()
            return
        }
        open(pick)
    }

    private func menu(for pick: WatchPick, item: PlexMetadata, at indexPath: IndexPath) -> UIMenu {
        let current = rating(for: item)
        var primary = [UIMenuElement]()
        if item.mediaType == "movie" {
            primary.append(UIAction(title: String(localized: "Play"), image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.play(item)
            })
        }
        primary.append(UIAction(title: UserRatingCopy.actionTitle(for: current, isCovered: current != nil && CoverBook.shared.covers(.stars, of: item.coverSubject)), image: UIImage(systemName: current == nil ? "star" : "star.fill")) { [weak self] _ in
            guard let self, let cell = collectionView.cellForItem(at: indexPath) else { return }
            Haptics.light()
            rate(pick, item: item, from: cell)
        })
        var save = [UIMenuElement]()
        if let watchlist = watchlistAction(for: item) {
            save.append(watchlist)
        }
        if item.mediaType == "movie" {
            save.append(DetailDownload.menu(for: item, onPlayOffline: nil))
        }
        save.append(PlaylistMenu.addMenu(for: [item], api: api, host: self))
        let navigate: [UIMenuElement] = [
            UIAction(title: String(localized: "Go to Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.open(pick)
            },
        ] + CoverMenu.elements(for: item)
        var groups: [UIMenuElement] = [UIMenu(options: .displayInline, children: primary)]
        if !save.isEmpty {
            groups.append(UIMenu(options: .displayInline, children: save))
        }
        groups.append(UIMenu(options: .displayInline, children: navigate))
        groups.append(UIMenu(options: .displayInline, children: ShareActions.elements(WatchCardOrigin(item: item), api: api, host: self)))
        return UIMenu(children: groups)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              case .answered(let answer) = phase,
              case .pick(let id) = dataSource?.itemIdentifier(for: indexPath),
              let pick = answer.picks.first(where: { $0.id == id }),
              !seals(pick, of: answer),
              let item = answer.item(for: pick) else { return nil }
        return UIContextMenuConfiguration(identifier: pick.id as NSString, previewProvider: nil) { [weak self] _ in
            self?.menu(for: pick, item: item, at: indexPath)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        leadingSwipeActionsConfigurationForItemAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard case .answered(let answer) = phase,
              case .pick(let id) = dataSource?.itemIdentifier(for: indexPath),
              let pick = answer.picks.first(where: { $0.id == id }),
              !seals(pick, of: answer),
              let item = answer.item(for: pick),
              item.mediaType == "movie" else { return nil }
        let play = UIContextualAction(style: .normal, title: String(localized: "Play")) { [weak self] _, _, done in
            done(true)
            self?.play(item)
        }
        play.image = UIImage(systemName: "play.fill")
        play.backgroundColor = Theme.Color.accent
        let configuration = UISwipeActionsConfiguration(actions: [play])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }

    func collectionView(
        _ collectionView: UICollectionView,
        trailingSwipeActionsConfigurationForItemAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard case .answered(let answer) = phase,
              case .pick(let id) = dataSource?.itemIdentifier(for: indexPath),
              let pick = answer.picks.first(where: { $0.id == id }),
              !seals(pick, of: answer),
              let item = answer.item(for: pick),
              let action = watchlistSwipeAction(for: item) else { return nil }
        return UISwipeActionsConfiguration(actions: [action])
    }

    private func open(_ pick: WatchPick) {
        switch pick.title.kind {
        case .movie: navigationController?.pushViewController(MediaDetailViewController(api: api, ratingKey: pick.id, mediaType: "movie"), animated: true)
        case .show: navigationController?.pushViewController(ShowDetailViewController(api: api, showRatingKey: pick.id), animated: true)
        }
    }

    private func play(_ item: PlexMetadata) {
        Haptics.light()
        playerCoordinator = Theme.quickPlay(api: api, item: item, from: self)
    }

    private func rating(for item: PlexMetadata) -> UserRating? {
        if clearedPickRatings.contains(item.id) { return nil }
        return pickRatingOverrides[item.id] ?? UserRating(plexValue: item.userRating)
    }

    /// The star at the end of a pick, filled when the viewer has rated it, opening the same rating control as the
    /// title's page.
    private func ratingAccessory(for pick: WatchPick, item: PlexMetadata) -> UICellAccessory {
        let rating = rating(for: item)
        let symbol = rating == nil ? "star" : "star.fill"
        let button = ThemeButton.icon(
            symbol: symbol,
            label: "\(UserRatingCopy.accessibilityLabel(for: rating, isCovered: rating != nil && CoverBook.shared.covers(.stars, of: item.coverSubject))), \(pick.title.title)",
            size: 36
        )
        var configuration = button.configuration ?? ThemeButton.glassConfiguration()
        var image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        if rating != nil {
            image = image?.withTintColor(Theme.Color.accent, renderingMode: .alwaysOriginal)
        }
        configuration.image = image
        button.configuration = configuration
        button.translatesAutoresizingMaskIntoConstraints = true
        button.frame = CGRect(x: 0, y: 0, width: 36, height: 36)
        button.accessibilityIdentifier = "watch.rate.\(pick.id)"
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, let button else { return }
            Haptics.light()
            self.rate(pick, item: item, from: button)
        }, for: .primaryActionTriggered)
        return .customView(configuration: .init(customView: button, placement: .trailing()))
    }

    private func rate(_ pick: WatchPick, item: PlexMetadata, from source: UIView) {
        RatingViewController.present(from: self, source: source, title: pick.title.title, rating: rating(for: item)) { [weak self] rating in
            self?.storeRating(rating, for: item)
        }
    }

    /// Shows the new rating on the pick at once, then sends it; a refused save puts the star back and says so.
    private func storeRating(_ rating: UserRating?, for item: PlexMetadata) {
        let previous = self.rating(for: item)
        applyRating(rating, for: item.id)
        let key = item.id
        let api = api
        let previousTask = pickRatingTasks[key]
        pickRatingTasks[key] = Task { @MainActor [weak self] in
            await previousTask?.value
            guard !Task.isCancelled, let self else { return }
            self.applyRating(rating, for: key)
            do {
                try await RatingService.setRating(rating, ratingKey: key, api: api)
            } catch {
                self.applyRating(previous, for: key)
                Haptics.error()
                presentSimpleAlert(title: String(localized: "Couldn’t Save Rating"), message: error.localizedDescription)
            }
        }
    }

    private func applyRating(_ rating: UserRating?, for id: String) {
        if let rating {
            pickRatingOverrides[id] = rating
            clearedPickRatings.remove(id)
        } else {
            pickRatingOverrides.removeValue(forKey: id)
            clearedPickRatings.insert(id)
        }
        guard let dataSource else { return }
        let row = Row.pick(id)
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(row) != nil else { return }
        snapshot.reconfigureItems([row])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Asks the same request again, leaving out every pick already on screen, so the answer is one the person has not
    /// seen. The answer on screen stays while the new one is made.
    private func findMore() {
        guard case .answered(let answer) = phase, canAskForMore, !isFindingMore else { return }
        field.resignFirstResponder()
        Haptics.selection()
        isFindingMore = true
        reconfigureMoreRow()
        moreTask?.cancel()
        let excluding = shownIDs
        moreTask = Task { [weak self, session] in
            let result = await session.answer(answer.request, excluding: excluding) { _ in }
            guard !Task.isCancelled, let self else { return }
            switch result {
            case .success(let more):
                self.isFindingMore = false
                self.shownIDs.formUnion(more.picks.map(\.id))
                self.scrollsToAnswerTop = true
                self.phase = .answered(more)
            case .failure(let failure):
                self.isFindingMore = false
                self.reconfigureMoreRow()
                self.presentSimpleAlert(title: String(localized: "Couldn't Pick Something"), message: WatchCopy.failure(failure))
            }
        }
    }

    private func reconfigureMoreRow() {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.more) != nil else { return }
        snapshot.reconfigureItems([.more])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Reads which picks the account already saved, so a pick's menu offers Add or Remove before it is opened.
    private func loadWatchlist() {
        watchlistTask?.cancel()
        let token = api.token
        watchlistTask = Task { [weak self] in
            let items = try? await WatchlistService.items(token: token)
            guard !Task.isCancelled, let self else { return }
            self.listedGuids = Set((items ?? []).compactMap(\.guid))
            self.watchlistLoaded = items != nil
        }
    }

    private func watchlistAction(for item: PlexMetadata) -> UIAction? {
        guard watchlistLoaded, let guid = item.guid, ["movie", "show"].contains(item.mediaType) else { return nil }
        let isListed = listedGuids.contains(guid)
        return UIAction(
            title: isListed ? WatchlistService.remove : WatchlistService.add,
            image: UIImage(systemName: isListed ? "bookmark.slash" : "bookmark")
        ) { [weak self] _ in
            self?.toggleWatchlist(item)
        }
    }

    private func watchlistSwipeAction(for item: PlexMetadata) -> UIContextualAction? {
        guard watchlistLoaded, let guid = item.guid, ["movie", "show"].contains(item.mediaType) else { return nil }
        let isListed = listedGuids.contains(guid)
        let action = UIContextualAction(style: .normal, title: isListed ? WatchlistService.remove : WatchlistService.add) { [weak self] _, _, done in
            done(true)
            self?.toggleWatchlist(item)
        }
        action.image = UIImage(systemName: isListed ? "bookmark.slash" : "bookmark")
        action.backgroundColor = isListed ? .systemGray : Theme.Color.accent
        return action
    }

    private func toggleWatchlist(_ item: PlexMetadata) {
        guard let guid = item.guid else { return }
        let adding = !listedGuids.contains(guid)
        if adding {
            listedGuids.insert(guid)
        } else {
            listedGuids.remove(guid)
        }
        Haptics.light()
        let token = api.token
        Task { @MainActor [weak self] in
            do {
                if adding {
                    try await WatchlistService.add(guid: guid, token: token)
                } else {
                    try await WatchlistService.remove(guid: guid, token: token)
                }
                Haptics.success()
            } catch {
                guard let self else { return }
                if adding {
                    listedGuids.remove(guid)
                } else {
                    listedGuids.insert(guid)
                }
                Haptics.error()
                presentSimpleAlert(title: String(localized: "Couldn’t Update"), message: error.localizedDescription)
            }
        }
    }

    private func applyFieldBorder() {
        traitCollection.performAsCurrent {
            field.layer.borderColor = (field.isFirstResponder ? Theme.Color.accentText : Theme.Color.separator).cgColor
        }
    }

    private func applyPrivacyBorder() {
        traitCollection.performAsCurrent {
            privacyCard.layer.borderColor = Theme.Color.separator.cgColor
        }
    }

    /// The sparkle ahead of the field's words. Its width is a constraint because a text field sizes an image view by its
    /// picture, whatever its frame says, which put the sparkle on the field's edge.
    private static func fieldIcon() -> UIView {
        let icon = UIImageView(image: UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
        icon.tintColor = Theme.Color.accentText
        icon.contentMode = .center
        icon.widthAnchor.constraint(equalToConstant: 38).isActive = true
        return icon
    }

    private static let exampleSymbols = ["film", "moon.stars", "tv", "person.3"]

    /// The look of this screen's buttons: the accent colour for the one that acts or is chosen, grey for the rest.
    private static func capsule(_ title: String, filled: Bool, symbol: String? = nil) -> UIButton.Configuration {
        var configuration = filled ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        configuration.cornerStyle = .capsule
        configuration.title = title
        if filled {
            configuration.baseBackgroundColor = Theme.Color.accent
            configuration.baseForegroundColor = .black
        } else {
            configuration.baseForegroundColor = Theme.Color.label
        }
        if let symbol {
            configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
            configuration.imagePadding = 8
        }
        return configuration
    }

    private static func button(_ title: String, filled: Bool, symbol: String? = nil, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(configuration: capsule(title, filled: filled, symbol: symbol), primaryAction: UIAction { _ in action() })
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        return button
    }

    private static func style(_ label: UILabel, font: UIFont, color: UIColor) {
        label.font = font
        label.textColor = color
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
    }
}

#if DEBUG
extension WhatToWatchViewController {
    /// Asks `request` as if it had been typed and sent, for a debug walk (`PhoneDebugWalk`).
    func ask(_ request: String) {
        field.text = request
        updateSuggestButton()
        suggest()
    }

    /// Reaches for the sealed picks as the button under the first pick does, for a debug walk.
    func reachForTheSealedPicks() {
        unseal()
    }
}
#endif

import CrucibleCore
import CrucibleDesign
import CrucibleStats
import CrucibleStatsUI
@preconcurrency import UIKit

extension StatisticsViewController {
    func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = dataSource.snapshot().sectionIdentifiers[safe: index] else { return nil }
            return layoutSection(section, environment: environment)
        }
    }

    private func headerItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44))
        return NSCollectionLayoutBoundarySupplementaryItem(layoutSize: size, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
    }

    private func posterRail(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width = Theme.Room(environment).posterRailWidth
        let height = width * Theme.Size.posterAspect + Theme.Size.captionBlockHeight
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(width), heightDimension: .estimated(height)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(width), heightDimension: .estimated(height)), subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = 12
        section.contentInsets = Self.insets(environment, top: 4, bottom: 14)
        section.boundarySupplementaryItems = [headerItem()]
        return section
    }

    private func cardSection(_ environment: NSCollectionLayoutEnvironment, estimatedHeight: CGFloat = 160, top: CGFloat = 0, bottom: CGFloat = 14) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimatedHeight))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = Self.insets(environment, top: top, bottom: bottom)
        return section
    }

    /// The dashboard's column: 16 points from the edges on a phone, centred and at most `dashboardWidth` wide on a large screen so the
    /// charts keep their proportions.
    private static func insets(_ environment: NSCollectionLayoutEnvironment, top: CGFloat, bottom: CGFloat) -> NSDirectionalEdgeInsets {
        let room = Theme.Room(environment)
        guard room != .compact else { return .init(top: top, leading: 16, bottom: bottom, trailing: 16) }
        let width = environment.container.effectiveContentSize.width
        let side = max(room.gutter, (width - dashboardWidth) / 2)
        return .init(top: top, leading: side, bottom: bottom, trailing: side)
    }

    private static let dashboardWidth: CGFloat = 960

    private func layoutSection(_ section: StatSection, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        switch section {
        case .range:
            return cardSection(environment, estimatedHeight: 70, top: 4, bottom: 12)
        case .path:
            return cardSection(environment, estimatedHeight: 84, top: 0, bottom: 12)
        case .hero:
            return cardSection(environment, estimatedHeight: 188, bottom: 10)
        case .vitals:
            return cardSection(environment, estimatedHeight: 186, bottom: 14)
        case .heatmap:
            return cardSection(environment, estimatedHeight: 200)
        case .topShows:
            return cardSection(environment, estimatedHeight: 310)
        case .topMovies, .onThisDay:
            return posterRail(environment)
        case .clock:
            return cardSection(environment, estimatedHeight: 250)
        case .momentum:
            return cardSection(environment, estimatedHeight: 210)
        case .libraries:
            return cardSection(environment, estimatedHeight: 200)
        case .binges:
            return cardSection(environment, estimatedHeight: 190)
        case .genres:
            return cardSection(environment, estimatedHeight: 150)
        case .superlatives:
            let width: NSCollectionLayoutDimension = room == .compact ? .fractionalWidth(0.82) : .absolute(380)
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: width, heightDimension: .absolute(StatsMetrics.platform.wrappedCard.intrinsicHeight)), subitems: [item])
            let s = NSCollectionLayoutSection(group: group)
            s.orthogonalScrollingBehavior = room == .compact ? .groupPagingCentered : .continuousGroupLeadingBoundary
            s.interGroupSpacing = 12
            s.contentInsets = Self.insets(environment, top: 4, bottom: 14)
            s.boundarySupplementaryItems = [headerItem()]
            return s
        case .closing:
            return cardSection(environment, estimatedHeight: 124, top: 2, bottom: 28)
        }
    }
}

extension StatisticsViewController {
    func configureDataSource() {
        let rangeReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            let chips = StatsRangeChipsView()
            chips.select(range)
            chips.setLocked(lockedRanges)
            chips.onRange = { [weak self] newRange in self?.selectRange(newRange) }
            rangeChips = chips
            let period = makePeriodCaption()
            guard StatsManager.shared.offersEverything else {
                sourceChips = nil
                let stack = UIStackView(arrangedSubviews: [chips, period])
                stack.axis = .vertical
                stack.spacing = 8
                host(stack, in: cell)
                return
            }
            let sources = StatsSourceChipsView()
            sources.select(source)
            sources.setEverythingLocked(ProAccess.shared.showsLocks)
            sources.onSource = { [weak self] newSource in self?.selectSource(newSource) }
            sourceChips = sources
            let stack = UIStackView(arrangedSubviews: [chips, sources, period])
            stack.axis = .vertical
            stack.spacing = 8
            host(stack, in: cell)
        }

        let pathReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            let journey = StatsJourney(page: page)
            guard !journey.isEmpty else {
                host(UIView(), in: cell)
                return
            }
            let card = StatsPathCardView()
            card.configure(
                title: String(localized: "Follow your story"),
                subtitle: String(localized: "\(journey.steps.count) stops · \(page.periodText)"),
                stops: journey.steps.count
            )
            card.onTap = { [weak self] in self?.openPath() }
            host(card, in: cell)
        }

        let heroReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            let hero = StatsHeroView()
            let content = page.hero
            hero.configure(eyebrow: content.eyebrow, value: content.value, unit: content.unit, detail: content.detail, since: content.since, animate: heroShouldAnimate)
            host(hero, in: cell)
        }

        let vitalsReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            let band = StatsVitalBandView()
            band.configure(page.tiles)
            host(band, in: cell)
        }

        let heatmapReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            let heatmap = ContributionHeatmapView(sideInset: StatsMetrics.platform.card.inset)
            heatmap.setModel(page.heatmap)
            heatmap.onSelectDay = { [weak self] dayEpoch in self?.pushDayDetail(dayEpoch: dayEpoch) }
            host(StatsCardView(
                title: String(localized: "Activity"),
                accessory: StatsHeatLegendView(),
                subtitle: page.activity.summary,
                appearance: .bleed,
                content: heatmap
            ), in: cell)
        }

        let showsReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            let podium = StatsPodiumView()
            podium.configure(page.topShows) { [weak self] ratingKey in
                self?.pushDestination(.show(ratingKey: ratingKey))
            }
            host(StatsCardView(title: String(localized: "Top Shows"), content: podium), in: cell)
        }

        let clockReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            host(StatsCardView(
                title: String(localized: "When You Watch"),
                subtitle: page.clock.peakWeekdayText,
                appearance: .ember,
                content: makeClockView()
            ), in: cell)
        }

        let momentumReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self, let momentum = page.momentum else { return }
            let trend = TrendAreaView()
            trend.showsAxes = true
            trend.peakAnnotation = momentum.peakText
            trend.setValues(momentum.values, animated: true)
            trend.isAccessibilityElement = true
            trend.accessibilityTraits = .image
            trend.accessibilityLabel = momentum.summary
            host(StatsCardView(
                title: String(localized: "Your Momentum"),
                accessory: makeDeltaPill(momentum),
                appearance: .bleed,
                content: trend
            ), in: cell)
        }

        let movieReg = UICollectionView.CellRegistration<UICollectionViewCell, StatsPoster> { cell, _, poster in
            cell.contentConfiguration = Self.posterConfiguration(poster)
        }

        let librariesReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            host(StatsCardView(title: String(localized: "Your Libraries"), content: makeLibrariesView()), in: cell)
        }

        let bingesReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            let timeline = BingeTimelineView()
            timeline.setSessions(page.binges)
            let longest = page.longestBinge.map { String(localized: "Longest binge \($0.value) · \($0.date)") }
            host(StatsCardView(title: String(localized: "Binges & Streaks"), subtitle: longest, appearance: .bleed, content: timeline), in: cell)
        }

        let genresReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            host(StatsCardView(title: String(localized: "Your Taste"), content: makeGenresView()), in: cell)
        }

        let onThisDayReg = UICollectionView.CellRegistration<UICollectionViewCell, StatsPoster> { cell, _, poster in
            cell.contentConfiguration = Self.posterConfiguration(poster)
        }

        let superlativeReg = UICollectionView.CellRegistration<UICollectionViewCell, Superlative> { cell, _, superlative in
            let card = SuperlativeCardView()
            card.configure(superlative)
            Self.host(card, in: cell)
        }

        let closingReg = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, _ in
            guard let self else { return }
            host(makeClosingBand(), in: cell)
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, row in
            switch row {
            case .range(let v): return collectionView.dequeueConfiguredReusableCell(using: rangeReg, for: indexPath, item: v)
            case .path(let v): return collectionView.dequeueConfiguredReusableCell(using: pathReg, for: indexPath, item: v)
            case .hero(let v): return collectionView.dequeueConfiguredReusableCell(using: heroReg, for: indexPath, item: v)
            case .vitals(let v): return collectionView.dequeueConfiguredReusableCell(using: vitalsReg, for: indexPath, item: v)
            case .heatmap(let v): return collectionView.dequeueConfiguredReusableCell(using: heatmapReg, for: indexPath, item: v)
            case .showsCard(let v): return collectionView.dequeueConfiguredReusableCell(using: showsReg, for: indexPath, item: v)
            case .clock(let v): return collectionView.dequeueConfiguredReusableCell(using: clockReg, for: indexPath, item: v)
            case .momentum(let v): return collectionView.dequeueConfiguredReusableCell(using: momentumReg, for: indexPath, item: v)
            case .moviePoster(let movie): return collectionView.dequeueConfiguredReusableCell(using: movieReg, for: indexPath, item: movie)
            case .libraries(let v): return collectionView.dequeueConfiguredReusableCell(using: librariesReg, for: indexPath, item: v)
            case .binges(let v): return collectionView.dequeueConfiguredReusableCell(using: bingesReg, for: indexPath, item: v)
            case .genresCard(let v): return collectionView.dequeueConfiguredReusableCell(using: genresReg, for: indexPath, item: v)
            case .onThisDayPoster(let item): return collectionView.dequeueConfiguredReusableCell(using: onThisDayReg, for: indexPath, item: item)
            case .superlative(let s): return collectionView.dequeueConfiguredReusableCell(using: superlativeReg, for: indexPath, item: s)
            case .closing(let v): return collectionView.dequeueConfiguredReusableCell(using: closingReg, for: indexPath, item: v)
            }
        }

        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let section = self?.dataSource.snapshot().sectionIdentifiers[safe: indexPath.section],
                  let title = Self.titleFor(section) else { return }
            var config = SectionHeaderConfiguration()
            config.title = title
            cell.contentConfiguration = config
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    // MARK: - Composite subviews

    private func makeGenresView() -> UIView {
        switch page.genres {
        case .pending(let pending):
            return makePendingView(pending)
        case .ranked(let genres):
            let spectrum = StatsTasteSpectrumView()
            spectrum.configure(genres)
            return spectrum
        }
    }

    private func makeClockView() -> UIView {
        let side: CGFloat = traitCollection.horizontalSizeClass == .regular ? 190 : 150
        let clock = RadialClockView()
        clock.setHours(page.clock.hours)
        clock.isAccessibilityElement = true
        clock.accessibilityTraits = .image
        clock.accessibilityLabel = page.clock.accessibilitySummary
        clock.setContentHuggingPriority(.required, for: .horizontal)
        let clockWidth = clock.widthAnchor.constraint(equalToConstant: side)
        clockWidth.priority = .required
        clockWidth.isActive = true

        let weekday = WeekdayColumnChartView()
        weekday.setValues(page.clock.weekdays)

        let charts = UIStackView(arrangedSubviews: [clock, weekday])
        charts.axis = .horizontal
        charts.spacing = 12
        charts.alignment = .fill
        charts.heightAnchor.constraint(equalToConstant: side).isActive = true

        let badgeRow = UIStackView(arrangedSubviews: [makeVerdictBadge(page.clock.verdict), UIView()])
        badgeRow.axis = .horizontal
        badgeRow.spacing = 0

        let stack = UIStackView(arrangedSubviews: [badgeRow, charts])
        stack.axis = .vertical
        stack.spacing = 12
        return stack
    }

    private func makeVerdictBadge(_ text: String) -> UIView {
        guard !text.isEmpty else { return UIView() }
        let label = UILabel()
        label.text = text
        label.font = Theme.Font.footnoteSemibold
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.accentText
        label.translatesAutoresizingMaskIntoConstraints = false

        let pill = UIView()
        pill.backgroundColor = Theme.Color.accentTint
        pill.layer.cornerRadius = 10
        pill.layer.cornerCurve = .continuous
        pill.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
        ])
        pill.setContentHuggingPriority(.required, for: .horizontal)
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)
        return pill
    }

    private func makeLibrariesView() -> UIView {
        let libraries = page.libraries
        let side: CGFloat = traitCollection.horizontalSizeClass == .regular ? 160 : 132
        let donut = DonutChartView()
        donut.setSegments(libraries.segments)
        donut.setCenter(title: libraries.centerTitle, subtitle: libraries.centerSubtitle)
        donut.setContentHuggingPriority(.required, for: .horizontal)
        donut.widthAnchor.constraint(equalToConstant: side).isActive = true
        donut.heightAnchor.constraint(equalToConstant: side).isActive = true
        donut.isAccessibilityElement = false
        donut.accessibilityElementsHidden = true

        let legend = UIStackView()
        legend.axis = .vertical
        legend.spacing = 8
        legend.alignment = .fill
        for row in libraries.legend {
            legend.addArrangedSubview(makeLegendRow(color: StatsStyle.categoricalColor(row.colorIndex), title: row.title, value: row.value))
        }
        legend.isAccessibilityElement = true
        legend.accessibilityTraits = .image
        legend.accessibilityLabel = libraries.accessibilitySummary
        let legendWrap = UIStackView(arrangedSubviews: [UIView(), legend, UIView()])
        legendWrap.axis = .vertical
        legendWrap.distribution = .equalCentering

        let row = UIStackView(arrangedSubviews: [donut, legendWrap])
        row.axis = .horizontal
        row.spacing = 16
        row.alignment = .fill

        let total = max(1, libraries.segments.reduce(0) { $0 + $1.value })
        let ribbon = StatsSpectrumBar(height: 10)
        ribbon.configure(
            fractions: libraries.segments.map { Double($0.value) / Double(total) },
            colorIndexes: libraries.segments.map(\.colorIndex),
            animated: true
        )

        let stack = UIStackView(arrangedSubviews: [ribbon, row])
        stack.axis = .vertical
        stack.spacing = 14
        return stack
    }

    private func makeLegendRow(color: UIColor, title: String, value: String) -> UIView {
        let dot = UIView()
        dot.backgroundColor = color
        dot.layer.cornerRadius = 5
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 10).isActive = true

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = Theme.Font.footnote
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 1

        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = Theme.Font.footnoteSemibold
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = Theme.Color.labelSecondary
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [dot, titleLabel, valueLabel])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        return row
    }

    private func makePendingView(_ pending: StatsPage.GenresPending) -> UIView {
        let label = UILabel()
        label.text = pending.title
        label.font = Theme.Font.subheadline
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary

        let bar = UIProgressView(progressViewStyle: .default)
        bar.progressTintColor = Theme.Color.accent
        bar.trackTintColor = StatsStyle.trackBackground
        bar.progress = Float(pending.barFraction)

        let stack = UIStackView(arrangedSubviews: [label, bar])
        stack.axis = .vertical
        stack.spacing = 8
        stack.alignment = .fill
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = pending.accessibilityLabel
        return stack
    }

    /// The exact window the chips are showing, under them, so "Week" also reads as "Nov 30 – Dec 6".
    private func makePeriodCaption() -> UIView {
        let symbol = UIImageView(image: UIImage(systemName: "calendar"))
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        symbol.tintColor = Theme.Color.labelTertiary
        symbol.setContentHuggingPriority(.required, for: .horizontal)

        let label = UILabel()
        label.font = Theme.Font.caption2Regular
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelTertiary
        label.numberOfLines = 1
        periodLabel = label
        refreshPeriodCaption()

        let row = UIStackView(arrangedSubviews: [symbol, label, UIView()])
        row.axis = .horizontal
        row.spacing = 5
        row.alignment = .center
        return row
    }

    /// Puts the loaded page's window in the caption. The chips' row stays in place from one range to the next, so a new page
    /// does not build it again.
    func refreshPeriodCaption() {
        periodLabel?.text = page.periodText.uppercased()
        periodLabel?.accessibilityLabel = String(localized: "Showing \(page.periodText)")
    }

    private func makeDeltaPill(_ momentum: StatsPage.Momentum) -> UIView? {
        guard let text = momentum.deltaText else { return nil }
        let color = momentum.deltaIsUp ? Theme.Color.accentText : Theme.Color.labelSecondary
        let symbol = UIImageView(image: UIImage(systemName: momentum.deltaIsUp ? "arrow.up.right" : "arrow.down.right"))
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        symbol.tintColor = color

        let label = UILabel()
        label.text = text
        label.font = Theme.Font.caption2
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 1

        let row = UIStackView(arrangedSubviews: [symbol, label])
        row.axis = .horizontal
        row.spacing = 4
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false

        let pill = UIView()
        pill.backgroundColor = color.withAlphaComponent(0.12)
        pill.layer.cornerRadius = 9
        pill.layer.cornerCurve = .continuous
        pill.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: pill.topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -3),
            row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
        ])
        pill.setContentHuggingPriority(.required, for: .horizontal)
        pill.accessibilityLabel = text
        return pill
    }

    /// The page's last card: the way into One View beside the existing share poster.
    private func makeClosingBand() -> UIView {
        let caption = UILabel()
        caption.text = String(localized: "One card, your picks, ready to share.")
        caption.font = Theme.Font.footnote
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = Theme.Color.labelSecondary
        caption.numberOfLines = 0

        var oneViewConfig = ThemeButton.glassConfiguration(title: String(localized: "One View"), symbol: "square.grid.2x2")
        oneViewConfig.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 16, bottom: 13, trailing: 16)
        let oneView = UIButton(configuration: oneViewConfig)
        oneView.isPointerInteractionEnabled = true
        oneView.accessibilityHint = String(localized: "Pick the parts of your data to put on one shareable card")
        oneView.addAction(UIAction { [weak self] _ in self?.openOneView() }, for: .primaryActionTriggered)

        let locked = ProAccess.shared.showsLocks
        let share = ThemeButton.primary(title: String(localized: "Share"), symbol: locked ? ProLock.symbolName : "square.and.arrow.up")
        share.accessibilityHint = locked ? String(localized: "Requires Crucible Pro") : nil
        share.addAction(UIAction { [weak self] action in
            self?.shareWrapped(from: action.sender as? UIButton)
        }, for: .touchUpInside)

        let buttons = UIStackView(arrangedSubviews: [oneView, share])
        buttons.axis = .horizontal
        buttons.distribution = .fillEqually
        buttons.spacing = 10
        oneView.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true

        let stack = UIStackView(arrangedSubviews: [caption, buttons])
        stack.axis = .vertical
        stack.spacing = 12
        return stack
    }

    // MARK: - Hosting helpers

    private func host(_ view: UIView, in cell: UICollectionViewCell, insets: NSDirectionalEdgeInsets = .zero) {
        Self.host(view, in: cell, insets: insets)
    }

    static func host(_ view: UIView, in cell: UICollectionViewCell, insets: NSDirectionalEdgeInsets = .zero) {
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: insets.top),
            view.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: insets.leading),
            view.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -insets.trailing),
            view.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -insets.bottom),
        ])
    }

    // MARK: - Selection

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return }
        switch row {
        case .moviePoster(let poster), .onThisDayPoster(let poster):
            pushDestination(poster.destination)
        default:
            break
        }
    }

    /// Opens the title on the server; a title watched elsewhere that the server doesn't have has nowhere to go.
    func pushDestination(_ destination: StatsDestination) {
        guard destination.isOnServer else { return }
        navigationController?.pushViewController(destination.makeViewController(api: api), animated: true)
    }

    func pushDayDetail(dayEpoch: Int) {
        guard let loader else { return }
        let date = statsTime.date(forDayEpoch: dayEpoch)
        navigationController?.pushViewController(StatsDayViewController(api: api, loader: loader, dayEpoch: dayEpoch, date: date, source: source), animated: true)
    }

    static func posterConfiguration(_ poster: StatsPoster) -> PosterContentConfiguration {
        var config = PosterContentConfiguration()
        config.posterPath = poster.posterPath
        config.title = poster.title
        config.subtitle = poster.subtitle
        config.placeholderIcon = poster.placeholderSymbol
        config.montage = poster.destination.montage
        return config
    }

    static func titleFor(_ section: StatSection) -> String? {
        sectionTitles[section]
    }
}

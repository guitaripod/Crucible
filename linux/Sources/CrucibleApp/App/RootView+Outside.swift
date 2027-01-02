import CrucibleCore
import CrucibleUI
import Foundation

/// What somebody asks of Crucible in the desktop's launcher or by a link, which the phone hears from Siri (`OutsideAsk`).
extension RootView {
    func carryOut(_ ask: OutsideAsk, with router: Router) {
        switch ask {
        case .resume:
            router.play(finding: { try await OutsideLibrary(api: $0).goOn() }, otherwise: { $0.open(.home) })
        case .play(let name):
            router.play(finding: { try await OutsideLibrary(api: $0).title(named: name) }, otherwise: { $0.search(aside: name) })
        case .search(let words?): search(aside: words)
        case .search(nil): open(.search)
        case .scene(let words): search(aside: words, isDescription: true)
        case .page(let page): open(page)
        case .pro: break
        }
    }

    private func search(aside words: String, isDescription: Bool = false) {
        setAside()
        search(for: words, isDescription: isDescription)
    }

    /// Opens `page`; what plays goes on in the corner.
    private func open(_ page: OutsidePage) {
        setAside()
        switch page {
        case .home, .downloads: select("home")
        case .library: selectFirstLibrary()
        case .guide: if Self.showsLiveTV { select(Self.liveID) }
        case .statistics: openStatistics()
        case .search: select("search")
        }
    }

    /// Opens What to Watch over the place that is shown, as Home's tile does; what plays goes on in the corner.
    func openWhatToWatch() {
        setAside()
        guard !(current?.top is WhatToWatchAskScreen) else { return }
        push(WhatToWatchAskScreen(api: payload.api))
    }

    private func setAside() {
        minimizePlayer()
        shorts?.close(animated: false)
    }

    /// Statistics has a place of its own in the sidebar; under a tab bar it is a page of You.
    private func openStatistics() {
        guard !usesSidebar else { return select(YouShortcut.statistics.identifier) }
        select("you")
        guard !(current?.top is StatisticsScreen) else { return }
        current?.popToRoot()
        push(StatisticsScreen(api: payload.api))
    }
}

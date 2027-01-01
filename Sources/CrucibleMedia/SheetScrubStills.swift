#if canImport(UIKit)
import CrucibleCore
import Foundation
import MidgarCore
import UIKit

/// A server's preview stills that come on sheets (`StillSheets`). The sheet around the playhead is fetched as playback goes and the
/// others behind it, nearest first, where the network is free to use; a scrub that reaches one not yet held fetches it at once. Sheets
/// are held as they came, a few hundred kilobytes each, and the one the scrub is on stays decoded, so the stills beside each other come
/// out of one decode.
@MainActor
package final class SheetScrubStills: ServerStills {
    package var onChange: (() -> Void)?
    package var isStreamStarved: (@MainActor () -> Bool)?
    package let partID: Int

    private let api: APIClient
    private let sheets: StillSheets
    private let shelf: SheetShelf
    private var held = HeldStills()
    private var wanted: Int?
    private var lastWanted: Int?
    private var isWorking = false
    private var playheadSheet: Int?
    private var fillTask: Task<Void, Never>?
    private var hasAnswered = false
    private var failed = false

    /// How many stills past the one wanted are cut with it, in the direction the scrub is going.
    private static let cutAhead = 3

    package init(api: APIClient, partID: Int, sheets: StillSheets) {
        self.api = api
        self.partID = partID
        self.sheets = sheets
        shelf = SheetShelf(sheets)
    }

    deinit { fillTask?.cancel() }

    package var offersStills: Bool { !failed }

    package func still(at seconds: Double) -> ScrubStill? {
        let still = sheets.still(at: seconds)
        if !held.holds(still) { want(still) }
        return held.still(at: still, reach: sheets.standInReach)
    }

    package func playheadMoved(to seconds: Double) {
        let still = sheets.still(at: seconds)
        let sheet = sheets.place(of: still).sheet
        guard sheet != playheadSheet, mayFetchUnasked else { return }
        playheadSheet = sheet
        fill(from: sheet)
    }

    // MARK: - Stills

    private func want(_ still: Int) {
        wanted = still
        work()
    }

    /// Cuts the still wanted and the next few on its sheet; one asked for meanwhile waits, and only the newest waiting is next.
    private func work() {
        guard !isWorking, !failed, let still = wanted else { return }
        wanted = nil
        guard !held.holds(still) else { return }
        isWorking = true
        let heading = still >= (lastWanted ?? still) ? 1 : -1
        lastWanted = still
        let sheet = sheets.place(of: still).sheet
        let batch = (0...Self.cutAhead).map { still + $0 * heading }
            .filter { (0..<sheets.count).contains($0) && sheets.place(of: $0).sheet == sheet && !held.holds($0) }
        Task { [weak self] in
            await self?.fetch(sheet, unasked: false)
            guard let shelf = self?.shelf else { return }
            let images = await shelf.cut(batch)
            guard let self else { return }
            isWorking = false
            for (still, image) in images { held.keep(image, at: still) }
            if !images.isEmpty { onChange?() }
            work()
        }
    }

    // MARK: - Sheets

    /// Brings `sheet` to the shelf unless it is there. A server whose first answer is no has none to offer.
    private func fetch(_ sheet: Int, unasked: Bool) async {
        guard await !shelf.holds(sheet), var request = await api.addresses.request(sheets.path(of: sheet)) else { return }
        request.timeoutInterval = 15
        if unasked {
            request.allowsExpensiveNetworkAccess = false
            request.allowsConstrainedNetworkAccess = false
            request.networkServiceType = .background
        }
        guard let (data, response) = try? await HTTPSession.current.data(for: request) else { return }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 {
            if !hasAnswered { MidgarLog.info("Scrub stills: part \(partID) has \(sheets.count) on \(sheets.sheetCount) sheets, one every \(Int(sheets.seconds.rounded())) s", category: .playback) }
            hasAnswered = true
            await shelf.keep(data, as: sheet)
        } else if !hasAnswered {
            failed = true
            MidgarLog.info("Scrub stills: part \(partID) answered \(status) to a sheet, none", category: .playback)
            onChange?()
        }
    }

    private var mayFetchUnasked: Bool { !failed && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// Fetches the sheets around the playhead, nearest first and as many as the shelf keeps, while the stream has the data it wants.
    private func fill(from sheet: Int) {
        fillTask?.cancel()
        let order = sheets.outward(from: sheet).prefix(SheetShelf.capacity)
        fillTask = Task { [weak self] in
            for next in order {
                while self?.isStreamStarved?() == true, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
                guard !Task.isCancelled, let self, mayFetchUnasked else { return }
                await fetch(next, unasked: true)
            }
        }
    }
}

/// The sheets of a title held in memory: a few as they came, and the one last cut from decoded.
private actor SheetShelf {
    /// How many sheets stay, which is every one of a film of up to four hours at a server's usual setting.
    static let capacity = 16

    private let sheets: StillSheets
    private var files: [Int: Data] = [:]
    private var order: [Int] = []
    private var open: (sheet: Int, image: CGImage)?

    init(_ sheets: StillSheets) { self.sheets = sheets }

    func holds(_ sheet: Int) -> Bool { files[sheet] != nil }

    func keep(_ data: Data, as sheet: Int) {
        if files.updateValue(data, forKey: sheet) == nil { order.append(sheet) }
        while order.count > Self.capacity { files[order.removeFirst()] = nil }
    }

    /// The stills asked for that are on sheets held.
    func cut(_ stills: [Int]) -> [(still: Int, image: UIImage)] {
        stills.compactMap { still in
            let place = sheets.place(of: still)
            return opened(place.sheet).flatMap { sheets.cut(place, from: $0) }.map { (still, UIImage(cgImage: $0)) }
        }
    }

    private func opened(_ sheet: Int) -> CGImage? {
        if let open, open.sheet == sheet { return open.image }
        guard let image = files[sheet].flatMap(StillSheets.decoded) else { return nil }
        open = (sheet, image)
        return image
    }
}
#endif

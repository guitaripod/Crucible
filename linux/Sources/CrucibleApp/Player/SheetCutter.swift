import CrucibleCore
import Foundation
import Kiln
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Cuts a title's preview stills out of the sheets its server keeps them on (`StillSheets`). A sheet stays as it came once it was
/// fetched, and the one last cut from stays decoded, so the stills beside each other come out of one decode.
actor SheetCutter {
    private let api: APIClient
    private let sheets: StillSheets
    private var files: [Int: Data] = [:]
    private var order: [Int] = []
    private var fetching: [Int: Task<Data?, Never>] = [:]
    private var open: (sheet: Int, image: DecodedImage)?

    /// How many sheets stay, which is every one of a film of up to four hours at a server's usual setting.
    private static let capacity = 16

    init(api: APIClient, sheets: StillSheets) {
        self.api = api
        self.sheets = sheets
    }

    /// Fetches the sheets around `still`, nearest first, so that a scrub finds them here.
    func fetchAhead(from still: Int) async {
        for sheet in sheets.outward(from: sheets.place(of: still).sheet).prefix(Self.capacity) {
            guard !Task.isCancelled else { return }
            _ = await file(of: sheet)
        }
    }

    /// The pixels of one still, or nil when its sheet cannot be had.
    func cut(_ still: Int) async -> DecodedImage? {
        let place = sheets.place(of: still)
        return await opened(place.sheet).flatMap { sheets.cut(place, from: $0) }
    }

    private func opened(_ sheet: Int) async -> DecodedImage? {
        if let open, open.sheet == sheet { return open.image }
        guard let data = await file(of: sheet), let image = try? ImageDecoder.decode(data) else { return nil }
        open = (sheet, image)
        return image
    }

    private func file(of sheet: Int) async -> Data? {
        if let held = files[sheet] { return held }
        if let running = fetching[sheet] { return await running.value }
        let api = api
        let path = sheets.path(of: sheet)
        let task = Task<Data?, Never> {
            guard var request = await api.addresses.request(path) else { return nil }
            request.timeoutInterval = 15
            guard let (data, response) = try? await HTTPSession.current.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
        fetching[sheet] = task
        let data = await task.value
        fetching[sheet] = nil
        if let data { keep(data, as: sheet) }
        return data
    }

    private func keep(_ data: Data, as sheet: Int) {
        if files.updateValue(data, forKey: sheet) == nil { order.append(sheet) }
        while order.count > Self.capacity { files[order.removeFirst()] = nil }
    }
}

extension StillSheets {
    /// The pixels at `place` of a decoded sheet, which may end below its last row; nil when it ends before that place.
    nonisolated func cut(_ place: Place, from sheet: DecodedImage) -> DecodedImage? {
        let width = sheet.width / columns
        let height = width * self.height / self.width
        let left = place.column * width, top = place.row * height
        guard width > 0, height > 0, top + height <= sheet.height else { return nil }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        for row in top..<top + height {
            let start = (row * sheet.width + left) * 4
            pixels.append(contentsOf: sheet.pixels[start..<start + width * 4])
        }
        return DecodedImage(width: width, height: height, pixels: pixels)
    }
}

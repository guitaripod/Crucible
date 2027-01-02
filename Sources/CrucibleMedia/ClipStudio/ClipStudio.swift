import AVFoundation
import CoreImage
import CrucibleCore
import Foundation
import MidgarCore

/// One sitting in the clip editor: the stretch of the title that is here, where the clip begins and ends in it, how it looks, and
/// the file it becomes.
@MainActor
package final class ClipStudio {
    package struct Subject: Sendable {
        package let source: ClipSource.Title
        package let title: String
        package let show: String?
        package let season: Int?
        package let episode: Int?

        package init(source: ClipSource.Title, title: String, show: String?, season: Int?, episode: Int?) {
            self.source = source
            self.title = title
            self.show = show
            self.season = season
            self.episode = episode
        }

        /// What a clip says it is from: the film, or the show over the episode.
        fileprivate var words: ClipWords {
            guard let show else { return ClipWords(title: title, detail: nil) }
            let line = [Formatters.episodeCode(season, episode), title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return ClipWords(title: show, detail: line)
        }
    }

    package enum Phase: Equatable {
        case loading
        /// The scene can be played and cut, though more of it may be on its way.
        case ready
        case failed(String)
    }

    package enum Change {
        case phase
        case trim
        case recipe
        case thumbs
        case window
    }

    package var onChange: ((Change) -> Void)?

    package let subject: Subject
    package let preview: ClipPreview
    package private(set) var phase = Phase.loading { didSet { if phase != oldValue { onChange?(.phase) } } }
    package private(set) var window: ClosedRange<Double>
    package private(set) var trim: ClipTrim
    package private(set) var recipe = ClipRecipe()
    package private(set) var thumbs: [ClipThumb] = []
    /// Whether anything was chosen that closing the editor would lose.
    package private(set) var hasUnsavedWork = false
    package var offersSubtitles: Bool { subject.source.hasSubtitles }

    private let source: ClipSource
    private let folder: ClipFolder
    private var picture = ClipPicture()
    private var words: ClipWords
    private var loading: Task<Void, Never>?
    private var maker: ClipProxyMaker?
    private var made: (order: ClipOrder, url: URL)?
    private let opened = ContinuousClock.now
    private var generation = 0

    package init(subject: Subject, pausedAt moment: Double, api: APIClient, sharpness: Double) throws {
        self.subject = subject
        folder = try ClipFolder()
        source = ClipSource(title: subject.source, api: api)
        words = subject.words
        let window = ClipWindow.around(moment, duration: subject.source.duration)
        self.window = window
        let trim = ClipTrim(pausedAt: moment, in: window)
        self.trim = trim
        preview = ClipPreview(at: min(max(moment, trim.start), trim.end), range: trim.range, words: words, sharpness: sharpness)
        preview.onReady = { [weak self] in self?.sceneIsReady() }
        preview.onFailure = { [weak self] error in self?.sceneIsUnplayable(error) }
    }

    package func open() { load() }

    package func close() {
        loading?.cancel()
        stopMaking()
        preview.close()
    }

    // MARK: - The scene

    package func canMove(_ direction: ClipWindow.Direction) -> Bool { ClipWindow.canMove(window, direction, duration: subject.source.duration) }

    /// Takes the editor to another stretch of the title, the clip coming along as far as that reaches.
    package func move(_ direction: ClipWindow.Direction) {
        guard canMove(direction) else { return }
        window = ClipWindow.moved(window, direction, duration: subject.source.duration)
        trim.reach(window)
        hasUnsavedWork = true
        thumbs = []
        preview.empty(at: trim.start, range: trim.range)
        onChange?(.window)
        load()
    }

    package func retry() { load() }

    private func load() {
        loading?.cancel()
        stopMaking()
        generation += 1
        let generation = generation
        phase = .loading
        let (window, usable, source) = (window, trim.end + 0.5, source)
        let folder: URL
        do {
            folder = try self.folder.scene()
        } catch {
            phase = .failed(ClipStudioCopy.loadFailed)
            return
        }
        let maker = ClipProxyMaker(folder: folder, focus: preview.position) { [weak self] progress in
            await self?.took(progress, generation: generation)
        }
        self.maker = maker
        loading = Task { [weak self] in
            do {
                let scene = try await source.load(window, into: folder, usableFrom: usable) { arrival in
                    await maker.add(arrival)
                } onUsable: { [weak self] material in
                    await self?.took(material, cues: nil, generation: generation)
                }
                self?.took(scene.material, cues: scene.cues, generation: generation)
                self?.leaveBehind(allBut: folder, generation: generation)
            } catch {
                guard !Task.isCancelled else { return }
                self?.failed(error, generation: generation)
            }
        }
    }

    private func took(_ material: ClipMaterial, cues: [ClipCue]?, generation: Int) {
        guard generation == self.generation else { return }
        if let cues {
            words.cues = cues
            preview.draw(recipe, words: words)
            settleBounds(in: material.range)
        }
        preview.show(material)
    }

    /// The stretches looked at before this one are no longer shown by anything, so their files can go.
    private func leaveBehind(allBut scene: URL, generation: Int) {
        guard generation == self.generation else { return }
        folder.keepOnly(scene)
    }

    private func took(_ progress: ClipProxyMaker.Progress, generation: Int) {
        guard generation == self.generation else { return }
        thumbs = progress.thumbs
        picture = progress.picture
        preview.show(progress.reels, picture: progress.picture)
        onChange?(.thumbs)
    }

    /// What can be cut is what came, which may end short of what was asked for at the end of a title.
    private func settleBounds(in range: ClosedRange<Double>) {
        let lower = min(max(window.lowerBound, range.lowerBound), range.upperBound)
        let upper = max(min(window.upperBound, range.upperBound), lower)
        guard upper - lower >= ClipTrim.shortest else { return }
        trim.reach(lower...upper)
        preview.trim(trim.range)
        onChange?(.trim)
    }

    private func sceneIsReady() {
        if phase == .loading {
            MidgarLog.notice("Clip: scene ready \((ContinuousClock.now - opened).milliseconds) ms after opening", category: .playback)
        }
        phase = .ready
    }

    private func failed(_ error: any Error, generation: Int) {
        guard generation == self.generation else { return }
        MidgarLog.error("Clip: the scene did not load: \(error.localizedDescription)", category: .playback)
        guard preview.material == nil else { return }
        phase = .failed((error as? ClipSourceError)?.errorDescription ?? ConnectionError.message(for: error))
    }

    private func sceneIsUnplayable(_ error: any Error) {
        MidgarLog.error("Clip: the scene cannot be played: \(error.localizedDescription)", category: .playback)
        guard phase == .loading else { return }
        phase = .failed(ClipSourceError.unreadable.errorDescription ?? ClipStudioCopy.loadFailed)
    }

    private func stopMaking() {
        let maker = maker
        self.maker = nil
        Task { await maker?.stop() }
    }

    // MARK: - Cutting

    package func moveStart(to seconds: Double) -> ClipTrim.Stop? {
        cut { $0.moveStart(to: seconds) } look: { $0.start }
    }

    package func moveEnd(to seconds: Double) -> ClipTrim.Stop? {
        cut { $0.moveEnd(to: seconds) } look: { $0.end }
    }

    package func slide(to seconds: Double) -> ClipTrim.Stop? {
        cut { $0.slide(to: seconds) } look: { $0.start }
    }

    private func cut(_ change: (inout ClipTrim) -> ClipTrim.Stop?, look: (ClipTrim) -> Double) -> ClipTrim.Stop? {
        let before = trim
        let stop = change(&trim)
        if trim != before {
            hasUnsavedWork = true
            preview.trim(trim.range)
            onChange?(.trim)
        }
        scrub(to: look(trim))
        return stop
    }

    /// Shows the frame at `seconds` while a finger moves, `settle` once it has left.
    package func scrub(to seconds: Double) {
        preview.scrub(to: min(max(seconds, trim.bounds.lowerBound), trim.bounds.upperBound))
    }

    package func settle() {
        preview.settle()
        let (maker, position) = (maker, preview.position)
        Task { await maker?.look(at: position) }
    }

    package func change(_ edit: (inout ClipRecipe) -> Void) {
        var next = recipe
        edit(&next)
        next.words = String(next.words.prefix(ClipRecipe.longestWords))
        guard next != recipe else { return }
        recipe = next
        hasUnsavedWork = true
        preview.draw(recipe, words: words)
        onChange?(.recipe)
    }

    /// Moves what a narrower shape shows of the picture by a drag `points` long over a clip drawn `width` wide.
    package func pan(from pan: Double, by points: Double, across width: Double) {
        guard let size = preview.material?.frameSize, size.height > 0 else { return }
        let aspect = size.width * picture.width / (size.height * picture.height)
        change { $0.pan = ClipLayout.pan(pan, draggedBy: points, across: width, recipe: $0, aspect: aspect) }
    }

    /// Whether a drag over the picture changes what shows.
    package var canPan: Bool {
        guard recipe.fills, let wanted = recipe.shape.aspect, let size = preview.material?.frameSize, size.height > 0 else { return false }
        return size.width * picture.width / (size.height * picture.height) > wanted * 1.01
    }

    /// The frame nearest to the clip's first, for showing what each look does to it, or `standIn` until there is one.
    package func sample(of look: ClipLook, standIn: CGImage?) -> CGImage? {
        guard let frame = thumbs.min(by: { abs($0.seconds - trim.start) < abs($1.seconds - trim.start) })?.image ?? standIn else { return nil }
        var recipe = ClipRecipe()
        recipe.look = look
        recipe.shape = .square
        let layout = ClipLayout(recipe: recipe, frameWidth: Double(frame.width), frameHeight: Double(frame.height), picture: picture, shortSide: 168)
        let painter = ClipPainter(layout: layout, recipe: recipe, range: 0...1, overlays: [], begins: 0, pace: 1)
        let drawn = painter.picture(of: CIImage(cgImage: frame), at: 0.4)
        return ClipPainter.context.createCGImage(drawn, from: CGRect(origin: .zero, size: painter.size), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    // MARK: - The file

    /// Whether the title has arrived as far as the clip goes.
    private var isTrimHere: Bool { preview.material.map { $0.range.upperBound >= trim.end - 0.05 } ?? false }

    /// The finished clip under the name it is sent with. Asked for again without a change in between, it is the same file at once.
    package func export(progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        preview.pause()
        if !isTrimHere, let loading {
            await loading.value
            try Task.checkCancellation()
        }
        guard let material = preview.material else { throw ClipSourceError.unreadable }
        let order = ClipOrder(material: material, range: trim.range, recipe: recipe, picture: picture, words: words)
        if let made, made.order.makesTheSame(as: order), FileManager.default.fileExists(atPath: made.url.path) {
            progress(1)
            hasUnsavedWork = false
            return made.url
        }
        if let made { try? FileManager.default.removeItem(at: made.url) }
        made = nil
        let url = folder.file(ClipStudioCopy.fileName(title: subject.title, show: subject.show, season: subject.season, episode: subject.episode, at: trim.start))
        try await ClipExporter.write(order, to: url) { part in
            Task { @MainActor in progress(part) }
        }
        made = (order, url)
        hasUnsavedWork = false
        return url
    }
}

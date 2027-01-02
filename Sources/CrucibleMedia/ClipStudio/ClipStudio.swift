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
        /// Where the eye goes in the scene is known, or known better.
        case interest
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
    private var interest: ClipInterest?
    private var aiming: Task<Void, Never>?
    private var aimedAt: [Double] = []
    /// Whether where the picture lies is still Crucible's own choice.
    private var isAimed = true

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
        let format = ClipFormat.last()
        recipe.shape = format.shape
        recipe.placement = ClipPlacement(zoom: format.showsWhole ? 0 : 1)
        preview.draw(recipe, words: words)
        preview.onReady = { [weak self] in self?.sceneIsReady() }
        preview.onFailure = { [weak self] error in self?.sceneIsUnplayable(error) }
    }

    package func open() { load() }

    package func close() {
        loading?.cancel()
        aiming?.cancel()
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
        (interest, aimedAt) = (nil, [])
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
        aim()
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
        aim()
    }

    package func change(_ edit: (inout ClipRecipe) -> Void) {
        var next = recipe
        edit(&next)
        next.words = String(next.words.prefix(ClipRecipe.longestWords))
        guard next != recipe else { return }
        hasUnsavedWork = true
        draw { $0 = next }
    }

    /// Changes the clip without that counting as somebody's work.
    private func draw(_ edit: (inout ClipRecipe) -> Void) {
        var next = recipe
        edit(&next)
        guard next != recipe else { return }
        recipe = next
        preview.draw(recipe, words: words)
        onChange?(.recipe)
    }

    // MARK: - The format

    /// Width over height of the title's picture, past its black bars; nil until any of it is here.
    package var aspect: Double? {
        if let size = preview.material?.frameSize, size.width > 0, size.height > 0 { return size.width * picture.width / (size.height * picture.height) }
        return thumbs.first.map { Double($0.image.width) * picture.width / (Double($0.image.height) * picture.height) }
    }

    private func shapeAspect(_ shape: ClipShape) -> Double? { shape.aspect ?? aspect }

    /// Whether all of the picture shows, with room around it.
    package var showsWhole: Bool {
        guard let aspect, let shape = shapeAspect(recipe.shape) else { return false }
        return recipe.placement.showsWhole(in: shape, of: aspect)
    }

    /// Whether the format leaves a choice between filling it and showing all of the picture.
    package var canShowWhole: Bool {
        guard let aspect, let shape = recipe.shape.aspect else { return false }
        return ClipPlacement.whole(in: shape, of: aspect) < 0.97
    }

    /// Turns the clip to `shape`, its picture filling it with the best of the scene in view, or whole as it was before.
    package func choose(_ shape: ClipShape) {
        guard shape != recipe.shape else { return }
        let whole = showsWhole
        isAimed = true
        change {
            $0.shape = shape
            $0.placement = self.start(in: shape, showingWhole: whole)
        }
        remember()
        aim()
    }

    /// Turns between filling the format and showing all of the picture in it.
    package func toggleWhole() {
        guard canShowWhole else { return }
        let whole = !showsWhole
        isAimed = true
        change { $0.placement = self.start(in: $0.shape, showingWhole: whole) }
        remember()
    }

    /// Lets fingers on the picture move and size it from where it was when they came down (`ClipPlacement.gripped`). Answers whether
    /// that just brought it to fill the format or to show whole, which a hand should feel.
    package func grip(from start: ClipPlacement, at anchor: CGPoint, scale: Double, moved: CGSize) -> Bool {
        guard let aspect, let shape = shapeAspect(recipe.shape) else { return false }
        let before = recipe.placement.zoom(in: shape, of: aspect)
        let next = start.gripped(at: anchor, scale: scale, moved: moved, in: shape, of: aspect)
        isAimed = false
        preview.isPlacing = true
        change { $0.placement = next }
        return next.zoom != before && (next.zoom == 1 || next.zoom == ClipPlacement.whole(in: shape, of: aspect))
    }

    /// The fingers have left the picture.
    package func letGo() {
        preview.isPlacing = false
        remember()
    }

    private func start(in shape: ClipShape, showingWhole: Bool) -> ClipPlacement {
        guard !showingWhole else { return ClipPlacement(zoom: 0) }
        guard let interest, let aspect, let wanted = shape.aspect else { return ClipPlacement() }
        return interest.placement(in: wanted, of: aspect)
    }

    private func remember() { ClipFormat(shape: recipe.shape, showsWhole: showsWhole).remember() }

    /// Looks through the clip for what draws the eye and brings it into view, unless the picture has been placed by hand. It is asked
    /// again as more of the scene comes and once the clip was moved, and does nothing when it has looked at the same frames before.
    package func aim() {
        guard recipe.shape.aspect != nil, isAimed, interest == nil || isSceneIn(trim.range) else { return }
        let inside = thumbs.filter { trim.range.contains($0.seconds) }
        let step = max(inside.count / 4, 1)
        let frames = stride(from: step / 2, to: inside.count, by: step).map { inside[$0] }
        guard !frames.isEmpty, frames.map(\.seconds) != aimedAt else { return }
        aimedAt = frames.map(\.seconds)
        aiming?.cancel()
        let (images, picture) = (frames.map(\.image), picture)
        aiming = Task { [weak self] in
            let found = await ClipGaze.interest(in: images, picture: picture)
            guard !Task.isCancelled, let self, let found else { return }
            interest = found
            onChange?(.interest)
            MidgarLog.debug("Clip: looked at \(images.count) frames from \(Int(aimedAt.first ?? 0)) to \(Int(aimedAt.last ?? 0)) s, the eye goes to \(String(format: "%.2f", StageFocus.offset(weights: found.columns, shownShare: 0.32)))", category: .playback)
            guard isAimed, recipe.shape.aspect != nil, !showsWhole else { return }
            draw { $0.placement = self.start(in: $0.shape, showingWhole: false) }
        }
    }

    /// Whether frames of all of `range` have come.
    private func isSceneIn(_ range: ClosedRange<Double>) -> Bool {
        guard let first = thumbs.first(where: { range.contains($0.seconds) }), let last = thumbs.last(where: { range.contains($0.seconds) }) else { return false }
        return first.seconds - range.lowerBound < 2 && range.upperBound - last.seconds < 2
    }

    // MARK: - Samples

    /// The frame nearest to the clip's first, for showing what each look does to it, or `standIn` until there is one.
    package func sample(of look: ClipLook, standIn: CGImage?) -> CGImage? {
        var recipe = ClipRecipe()
        recipe.look = look
        recipe.shape = .square
        return sample(recipe, standIn: standIn)
    }

    /// The same frame as `shape` would show it.
    package func sample(of shape: ClipShape, standIn: CGImage?) -> CGImage? {
        var recipe = ClipRecipe()
        recipe.shape = shape
        recipe.placement = start(in: shape, showingWhole: false)
        return sample(recipe, standIn: standIn)
    }

    private func sample(_ recipe: ClipRecipe, standIn: CGImage?) -> CGImage? {
        guard let frame = thumbs.min(by: { abs($0.seconds - trim.start) < abs($1.seconds - trim.start) })?.image ?? standIn else { return nil }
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

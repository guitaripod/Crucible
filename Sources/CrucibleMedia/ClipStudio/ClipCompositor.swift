import AVFoundation
import CoreImage
import Foundation
import os

/// The painter a timeline is drawn with, which can change while it plays without the player noticing.
final class ClipPainterBox: Sendable {
    private let held: OSAllocatedUnfairLock<ClipPainter>
    private let count = OSAllocatedUnfairLock(initialState: 0)

    /// How many frames were drawn with this box.
    var drawn: Int { count.withLock { $0 } }

    var painter: ClipPainter {
        get { held.withLock { $0 } }
        set { held.withLock { $0 = newValue } }
    }

    func drew() { count.withLock { $0 += 1 } }

    init(_ painter: ClipPainter) { held = OSAllocatedUnfairLock(initialState: painter) }
}

/// One stretch of a timeline and the painter that draws it.
final class ClipInstruction: NSObject, AVVideoCompositionInstructionProtocol, Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let box: ClipPainterBox
    private let track: CMPersistentTrackID

    var requiredSourceTrackIDs: [NSValue]? { [NSNumber(value: track)] }

    init(timeRange: CMTimeRange, track: CMPersistentTrackID, box: ClipPainterBox) {
        self.timeRange = timeRange
        self.track = track
        self.box = box
    }

    func frame(of request: AVAsynchronousVideoCompositionRequest) -> CVPixelBuffer? { request.sourceFrame(byTrackID: track) }
}

/// Hands AVFoundation the frames `ClipPainter` draws. It says nothing of HDR, so AVFoundation maps an HDR film down to standard
/// video before a frame gets here, which is what every phone and site a clip is sent to can show.
final class ClipCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]

    /// A few frames at once keep the decoder, the graphics chip and the encoder busy together; more only hold memory.
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.guitaripod.crucible.clip-compositor"
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInteractive
        return queue
    }()

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let job = Job(request: request)
        let operation = BlockOperation()
        operation.addExecutionBlock { [unowned operation] in
            if operation.isCancelled { job.request.finishCancelledRequest() } else { autoreleasepool { Self.draw(job.request) } }
        }
        queue.addOperation(operation)
    }

    /// Requests still waiting are answered as cancelled by the operation itself, which runs all the same.
    func cancelAllPendingVideoCompositionRequests() {
        for operation in queue.operations where !operation.isExecuting { operation.cancel() }
    }

    /// Carries one request into the operation that answers it. Nothing else touches the request, and AVFoundation takes the answer on
    /// any thread.
    private struct Job: @unchecked Sendable {
        let request: AVAsynchronousVideoCompositionRequest
    }

    private static func draw(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? ClipInstruction, let buffer = request.renderContext.newPixelBuffer() else {
            return request.finish(with: NSError(domain: "ClipCompositor", code: 1))
        }
        let painter = instruction.box.painter
        let canvas = CGRect(origin: .zero, size: painter.size)
        let picture = instruction.frame(of: request).map { painter.picture(of: CIImage(cvPixelBuffer: $0), at: request.compositionTime.seconds) }
        let backed = (picture ?? CIImage(color: .black)).cropped(to: canvas).composited(over: CIImage(color: .black).cropped(to: canvas))
        ClipPainter.context.render(backed, to: buffer, bounds: canvas, colorSpace: nil)
        instruction.box.drew()
        request.finish(withComposedVideoFrame: buffer)
    }
}

extension ClipPainterBox {
    /// Draws every frame of a composition `duration` long with this box's painter, at `frameRate` or, when none is given, as often as the title has one.
    func videoComposition(duration: CMTime, frameRate: Double?) -> AVVideoComposition {
        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = ClipCompositor.self
        video.renderSize = painter.size
        video.frameDuration = CMTime(value: 1, timescale: 30)
        if let frameRate {
            video.frameDuration = CMTime(seconds: 1 / frameRate, preferredTimescale: 90_000)
        } else {
            video.sourceTrackIDForFrameTiming = 1
        }
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        video.instructions = [ClipInstruction(timeRange: CMTimeRange(start: .zero, duration: duration + CMTime(value: 1, timescale: 1)), track: 1, box: self)]
        return video
    }
}

import CoreGraphics
import CrucibleCore
import Foundation
import MidgarCore
import Vision

/// Finds what somebody would look at in the frames of a clip: faces first, then whatever else stands out.
enum ClipGaze {
    private static let faceWeight = 3.0

    /// The interest of `frames` together, each without its black bars; nil when nothing could be read from them.
    static func interest(in frames: [CGImage], picture: ClipPicture) async -> ClipInterest? {
        await Task.detached(priority: .userInitiated) {
            ClipInterest(joining: frames.compactMap { frame in
                guard !Task.isCancelled else { return nil }
                return interest(in: cut(frame, to: picture))
            })
        }.value
    }

    private static func cut(_ frame: CGImage, to picture: ClipPicture) -> CGImage {
        let (width, height) = (Double(frame.width), Double(frame.height))
        return frame.cropping(to: CGRect(x: picture.left * width, y: picture.top * height, width: picture.width * width, height: picture.height * height)) ?? frame
    }

    private static func interest(in image: CGImage) -> ClipInterest? {
        let (saliency, faces) = (VNGenerateAttentionBasedSaliencyImageRequest(), VNDetectFaceRectanglesRequest())
        do {
            try VNImageRequestHandler(cgImage: image).perform([saliency, faces])
        } catch {
            MidgarLog.debug("Clip: no look at a frame, \(error.localizedDescription)", category: .playback)
            return nil
        }
        guard let map = saliency.results?.first?.pixelBuffer, var (columns, rows) = sums(of: map) else { return nil }
        let heaviest = max(columns.max() ?? 0, rows.max() ?? 0, 1e-6)
        for face in faces.results ?? [] {
            let box = face.boundingBox
            raise(&columns, from: box.minX, to: box.maxX, by: heaviest * faceWeight * Double(box.height).squareRoot())
            raise(&rows, from: 1 - box.maxY, to: 1 - box.minY, by: heaviest * faceWeight * Double(box.height).squareRoot())
        }
        return ClipInterest(columns: columns, rows: rows)
    }

    private static func raise(_ line: inout [Double], from start: CGFloat, to end: CGFloat, by weight: Double) {
        let count = Double(line.count)
        let (first, last) = (Int(Double(start) * count), Int((Double(end) * count).rounded(.up)))
        for index in max(first, 0)..<max(min(last, line.count), max(first, 0)) { line[index] += weight }
    }

    private static func sums(of map: CVPixelBuffer) -> (columns: [Double], rows: [Double])? {
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let (width, height, stride) = (CVPixelBufferGetWidth(map), CVPixelBufferGetHeight(map), CVPixelBufferGetBytesPerRow(map))
        var columns = [Double](repeating: 0, count: width)
        var rows = [Double](repeating: 0, count: height)
        for row in 0..<height {
            let line = base.advanced(by: row * stride).assumingMemoryBound(to: Float32.self)
            for column in 0..<width {
                let weight = Double(line[column] * line[column])
                columns[column] += weight
                rows[row] += weight
            }
        }
        return (columns, rows)
    }
}

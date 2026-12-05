import Foundation

/// Driving a window by hand: offscreen windows draw only when asked, and tests and gallery captures step time themselves.
extension Window {
    /// Draws now (offscreen windows render only when asked).
    public func render() {
        needsDisplay = true
        renderIfNeeded(time: lastFrameTime ?? 0)
    }

    /// Advances animations by `seconds` in 1/120 s steps and draws, for deterministic tests and gallery captures.
    public func advance(by seconds: Double) {
        var time = lastFrameTime ?? 0
        let end = time + seconds
        lastFrameTime = time
        while time < end - 1e-9 {
            time = min(time + 1.0 / 120, end)
            needsDisplay = true
            renderIfNeeded(time: time)
        }
    }

    /// Settles every animation and draws the result.
    public func settle() {
        var steps = 0
        while isAnimating && steps < 2400 {
            advance(by: 1.0 / 120)
            steps += 1
        }
        render()
    }

    /// The last drawn frame as linear RGBA floats, top row first.
    public func capture() -> (width: Int, height: Int, pixels: [Float]) {
        gpu.finish()
        let full = renderer.target.download()
        let (width, height) = renderer.viewport
        guard width != renderer.target.width || height != renderer.target.height else { return (width, height, full) }
        var pixels = [Float](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let from = row * renderer.target.width * 4
            pixels.replaceSubrange(row * width * 4..<(row + 1) * width * 4, with: full[from..<from + width * 4])
        }
        return (width, height, pixels)
    }
}

extension Window {
    /// Multiplies everything the window shows by `color`; white leaves it alone. A change spreads from the pointer while it
    /// shows, else from the focused view, or with `spreads` false simply turns into the new colour. The picture in
    /// `renderer.target` stays as it was.
    public func setLight(_ color: LightColor, spreads: Bool = true, animation: Animation?) {
        guard light.set(color, from: lightOrigin, spreads: spreads, animation: animation) else { return }
        lastFrameTime = nil
        setNeedsDisplay()
    }

    private var lightOrigin: Point {
        if let pointer = pointerLocation, shownCursor != Cursor.hidden { return pointer }
        let place = focus.focusedView?.frameInWindow ?? Rect(x: 0, y: 0, width: size.width, height: size.height)
        return Point(x: place.midX, y: place.midY)
    }
}

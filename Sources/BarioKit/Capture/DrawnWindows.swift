import CoreGraphics

/// A window another program draws somewhere the window server does not have it.
///
/// A window manager that animates with stand-ins — pictures of windows on a cover of its own —
/// moves the real windows the moment the cover is up, then spends half a second drawing the
/// pictures getting there. Through that half second the window server's list is exact and
/// useless: it says where the windows are, behind a cover, and the bar casts their shadows
/// there, while the desktop the bar continues shows them somewhere else. A source that knows
/// where they are drawn says so, and its word stands in for the list's. DESIGN.md §7.
///
/// **Spelled in the window server's own terms**, so the source needs to know nothing about
/// bario and bario nothing about the source: what `CGWindowListCopyWindowInfo` would say of the
/// window, as JSON.
///
/// ```json
/// {"windows": [{"number": 4242,
///               "bounds": {"X": 20, "Y": 46, "Width": 990, "Height": 926},
///               "alpha": 0.5, "focused": true, "cornerRadius": 12}]}
/// ```
///
/// `number` is the window's `kCGWindowNumber`; `bounds` is `kCGWindowBounds`, global points
/// down from the top of the main display, as `CGRect(dictionaryRepresentation:)` reads it; and
/// `alpha` is how much of the window is drawn. Only `number` and `bounds` are required. The
/// rest are what the source knows better than the list does: a window drawn half dissolved
/// casts half a shadow, one drawn as the key window casts the key window's, and a picture's
/// corners are the picture's.
public struct DrawnWindow: Sendable, Hashable {
    public var id: CGWindowID
    /// In the window server's space: y down from the top of the main display.
    public var bounds: CGRect
    public var alpha: Double
    /// Whether it is drawn as the key window, or nil to leave that to the window server.
    public var focused: Bool?
    public var cornerRadius: Double?

    public init(id: CGWindowID, bounds: CGRect, alpha: Double = 1, focused: Bool? = nil,
                cornerRadius: Double? = nil) {
        self.id = id
        self.bounds = bounds
        self.alpha = alpha
        self.focused = focused
        self.cornerRadius = cornerRadius
    }

    /// What a source's state says is drawn now. A source whose process has exited says nothing,
    /// whatever its last line was: a window manager that quit mid-animation left no cover up,
    /// and the windows are back where the list has them. A window without a number or bounds
    /// is skipped rather than guessed at.
    public static func parse(_ state: JSONValue?) -> [DrawnWindow] {
        guard let state, state["exit-code"]?.intValue ?? 0 == 0,
              let windows = state["windows"]?.arrayValue else { return [] }
        return windows.compactMap { window in
            guard let number = window["number"]?.intValue, number >= 0, number <= Int(UInt32.max),
                  let bounds = window["bounds"],
                  let x = bounds["X"]?.doubleValue, let y = bounds["Y"]?.doubleValue,
                  let width = bounds["Width"]?.doubleValue, let height = bounds["Height"]?.doubleValue
            else { return nil }
            return DrawnWindow(id: CGWindowID(number),
                               bounds: CGRect(x: x, y: y, width: width, height: height),
                               alpha: min(max(window["alpha"]?.doubleValue ?? 1, 0), 1),
                               focused: window["focused"]?.boolValue,
                               cornerRadius: window["cornerRadius"]?.doubleValue)
        }
    }
}

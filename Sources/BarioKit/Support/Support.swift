import AppKit
import ImageIO
import os
import UniformTypeIdentifiers

/// What `warn` prefixes its messages with. Each executable sets it once at startup.
public nonisolated(unsafe) var programName = "bario"

/// Where `note` and `warn` also write, when set. The bar sets it: opened as an app, its stdout
/// and stderr are /dev/null, and this is what `log show`, filtered to its subsystem, reads back
/// afterwards.
public nonisolated(unsafe) var systemLog: Logger?

extension NSScreen {
    public var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// How much of the top of this screen the menu bar is currently eating, in points.
    /// Zero-ish while the menu bar hides on the desktop. A full screen app does not change it:
    /// over one, it is whatever the desktop's is, measured on both kinds of display.
    public var menuBarInset: CGFloat { frame.maxY - visibleFrame.maxY }

    /// The inset, or while the menu bar is hidden, its height as its window has it, and a sane
    /// guess where there is no such window.
    @MainActor public var menuBarHeight: CGFloat {
        let inset = menuBarInset
        return inset > 1 ? inset : MenuBar.height(on: self) ?? max(NSStatusBar.system.thickness, 24)
    }

    @MainActor public var menuBarFrame: CGRect {
        let h = menuBarHeight
        return CGRect(x: frame.minX, y: frame.maxY - h, width: frame.width, height: h)
    }

    /// The notch, in screen coordinates, or nil on a display without one. `NSScreen` says
    /// exactly where: the two auxiliary areas are the usable rects and the gap between them
    /// is the obstacle.
    @MainActor public var notchFrame: CGRect? {
        guard let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return nil }
        let height = safeAreaInsets.top > 0 ? safeAreaInsets.top : menuBarHeight
        let x = left.maxX
        let width = right.minX - left.maxX
        guard width > 1 else { return nil }
        return CGRect(x: x, y: frame.maxY - height, width: width, height: height)
    }
}

/// The system menu bar, where `NSScreen` says nothing. Neither read is an API, and either one
/// missing errs towards a bar that hides rather than one that covers something.
@MainActor
public enum MenuBar {
    /// Whether macOS keeps the menu bar over full screen apps, so they leave its strip clear on
    /// every display and not only beside a notch: "Automatically hide and show the menu bar" set
    /// to Never or On Desktop Only. System Settings writes this key and announces nothing, so
    /// it is read on the timer that looks for full screen Spaces. Missing, it is the default.
    public static var staysInFullscreen: Bool {
        (CFPreferencesCopyAppValue("AppleMenuBarVisibleInFullscreen" as CFString,
                                   kCFPreferencesAnyApplication) as? NSNumber)?.boolValue ?? false
    }

    /// What `height(on:)` found for each display, the frame the display had then, and when.
    private static var heights: [CGDirectDisplayID: (frame: CGRect, height: CGFloat?, at: CFTimeInterval)] = [:]

    /// The menu bar's height as its own window has it, shown or not. The window server keeps a
    /// window the menu bar's size at the top of each display whether it is showing or hidden
    /// (MenuBarAgent's, on macOS 27), so a menu bar that only shows over full screen apps has
    /// its height before one comes. Steadier than the inset, too: on a notched display the
    /// inset reads 38pt or 39pt depending on when and who asks, while the window, and the top
    /// of a full screen app, are at 39. A listing costs about 2ms, too much for every tick, so
    /// a height is kept until the display changes size, and a window not found yet (bario
    /// started at login before it was made, say) is looked for again every few seconds.
    static func height(on screen: NSScreen) -> CGFloat? {
        guard let id = screen.displayID else { return nil }
        let now = CACurrentMediaTime()
        if let known = heights[id], known.frame == screen.frame,
           known.height != nil || now - known.at < 5 { return known.height }
        // The window server's list is y-down from the top of the primary display.
        let top = (NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY) - screen.frame.maxY
        let level = Int(CGWindowLevelForKey(.mainMenuWindow))
        let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        let height = list.lazy.compactMap { entry -> CGFloat? in
            guard (entry[kCGWindowLayer as String] as? Int) == level,
                  let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  bounds["X"] == screen.frame.minX, bounds["Y"] == top,
                  bounds["Width"] == screen.frame.width,
                  let height = bounds["Height"], height > 1 else { return nil }
            return height
        }.first
        heights[id] = (screen.frame, height, now)
        return height
    }
}

extension CGRect {
    /// Whether a pointer at `point`, in Cocoa's coordinates, is over this rect. Not `contains`,
    /// which is half open the wrong way up for a pointer: Cocoa flips it from the window
    /// server's top-down pixel rows, so a pointer pressed against the top of a screen is at
    /// its `maxY` exactly (1169.0 on a 1169pt screen, measured on macOS 27), which `contains`
    /// leaves out, and one on the row just below a rect is at its `minY`.
    public func containsPointer(_ point: CGPoint) -> Bool {
        point.x >= minX && point.x < maxX && point.y > minY && point.y <= maxY
    }
}

public struct RGBA: Sendable, Hashable {
    public var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1

    public init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    public init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        r = c.redComponent; g = c.greenComponent; b = c.blueComponent; a = c.alphaComponent
    }

    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    public var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

    /// `t` of the way to `other`, premultiplied as CSS interpolates: a colour fading to
    /// transparent keeps its hue all the way, where straight channels would pass through black.
    public func blended(to other: RGBA, _ t: Double) -> RGBA {
        let alpha = lerp(a, other.a, t)
        guard alpha > 0 else {
            return RGBA(r: lerp(r, other.r, t), g: lerp(g, other.g, t), b: lerp(b, other.b, t), a: 0)
        }
        func channel(_ x: CGFloat, _ y: CGFloat) -> CGFloat { lerp(x * a, y * other.a, t) / alpha }
        return RGBA(r: channel(r, other.r), g: channel(g, other.g), b: channel(b, other.b), a: alpha)
    }

    /// `#rrggbb`, or `#rrggbbaa` when it is not opaque: how a computed colour is written back
    /// out, for a renderer reading custom properties or a person reading a palette.
    public var hex: String {
        func byte(_ channel: CGFloat) -> Int { Int((min(1, max(0, channel)) * 255).rounded()) }
        let rgb = String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
        return byte(a) == 255 ? rgb : rgb + String(format: "%02x", byte(a))
    }
}

/// Everything about one display that the strip renderers need, snapshotted on the main
/// thread so the async capture path never touches AppKit off-main.
public struct DisplayInfo: Sendable, Hashable {
    public var displayID: CGDirectDisplayID
    public var name: String
    public var frame: CGRect
    public var scale: CGFloat
    /// The strip bario covers and photographs, down from the top of the screen: the real menu
    /// bar, or the bar's own height where that is taller. See `Config.strip(on:)`.
    public var stripHeight: CGFloat
    /// The system's menu bar on this display, which varies with the display (30pt on most on
    /// macOS 27, 38–39pt on a notched MacBook) and is not the bar's height.
    public var menuBarHeight: CGFloat
    /// The menu bar's own window, shown or not: what a full screen app leaves clear when it
    /// leaves the menu bar room. nil where the window server has no such window.
    public var menuBarWindowHeight: CGFloat?
    public var isBuiltIn: Bool
    /// In screen coordinates; nil on a display without a notch.
    public var notch: CGRect?

    public init(displayID: CGDirectDisplayID, name: String, frame: CGRect, scale: CGFloat,
                stripHeight: CGFloat, menuBarHeight: CGFloat? = nil,
                menuBarWindowHeight: CGFloat? = nil, isBuiltIn: Bool = false, notch: CGRect? = nil) {
        self.displayID = displayID
        self.name = name
        self.frame = frame
        self.scale = scale
        self.stripHeight = stripHeight
        self.menuBarHeight = menuBarHeight ?? stripHeight
        self.menuBarWindowHeight = menuBarWindowHeight
        self.isBuiltIn = isBuiltIn
        self.notch = notch
    }

    /// The display as the system has it, with a strip exactly over its menu bar.
    @MainActor public init?(screen: NSScreen) {
        guard let id = screen.displayID else { return nil }
        displayID = id
        name = screen.localizedName
        frame = screen.frame
        scale = screen.backingScaleFactor
        menuBarHeight = screen.menuBarHeight
        stripHeight = menuBarHeight
        menuBarWindowHeight = MenuBar.height(on: screen)
        isBuiltIn = CGDisplayIsBuiltin(id) != 0
        notch = screen.notchFrame
    }

    /// The notch in the cover view's own coordinates: x from the left of the strip, y up from
    /// its bottom, so the notch hangs from the top.
    public var notchInStrip: CGRect? {
        notch.map { CGRect(x: $0.minX - frame.minX, y: stripHeight - $0.height,
                           width: $0.width, height: $0.height) }
    }
}

/// The desktop picture settings for one screen, as plain data.
public struct WallpaperSpec: Sendable {
    public var url: URL?
    public var scalingRaw: UInt
    public var clips: Bool
    public var fill: RGBA

    public init(screen: NSScreen) {
        let ws = NSWorkspace.shared
        url = ws.desktopImageURL(for: screen)
        let opts = ws.desktopImageOptions(for: screen) ?? [:]
        scalingRaw = (opts[.imageScaling] as? NSNumber)?.uintValue ?? NSImageScaling.scaleProportionallyUpOrDown.rawValue
        clips = (opts[.allowClipping] as? NSNumber)?.boolValue ?? true
        fill = RGBA((opts[.fillColor] as? NSColor) ?? .black)
    }

    public var scaling: NSImageScaling { NSImageScaling(rawValue: scalingRaw) ?? .scaleProportionallyUpOrDown }
}

public enum PNG {
    public static func write(_ image: CGImage, to path: String) {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}

public func note(_ message: String) {
    print(message)
    fflush(stdout)
    systemLog?.notice("\(message, privacy: .public)")
}

public func warn(_ message: String) {
    FileHandle.standardError.write(Data("\(programName): \(message)\n".utf8))
    systemLog?.error("\(message, privacy: .public)")
}

/// One instance of a given name at a time. Two covers fight over the same strip of screen,
/// and — worse — ScreenCaptureKit disconnects the second client and then never resumes its
/// async calls.
public enum SingleInstance {
    private nonisolated(unsafe) static var held: Int32 = -1

    /// Returns nil if we now hold the lock, or the pid of whoever already does.
    public static func claim(name: String) -> pid_t? {
        let path = NSTemporaryDirectory() + "\(name).lock"
        let fd = open(path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return nil }          // can't lock: don't stand in the way

        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            var buf = [UInt8](repeating: 0, count: 32)
            let n = read(fd, &buf, 31)
            close(fd)
            guard n > 0 else { return 0 }
            return pid_t(String(decoding: buf.prefix(n), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }

        ftruncate(fd, 0)
        _ = "\(getpid())\n".withCString { write(fd, $0, strlen($0)) }
        held = fd                                   // stays open for the life of the process
        return nil
    }
}

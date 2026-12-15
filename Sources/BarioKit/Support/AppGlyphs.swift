import AppKit
import Synchronization

/// An app's icon as a glyph: white coverage for `icon-rendering: monochrome` to tint, as the
/// system's tinted icon style draws it in the Dock.
///
/// IconServices renders that style on request, through private API with no public counterpart:
/// `ISImageDescriptor`'s `appearanceVariant` 2 on `background` 1 is a segmentation map, the
/// foreground in red and the plate's rim in blue, on black. An Icon Composer icon is segmented by
/// its layers, a legacy one by IconServices' own guess. Each class and selector is looked up when
/// first wanted, and a macOS without them gets nil, so the caller draws the whole icon instead.
enum AppGlyphs {
    /// Per bundle, as it was last modified: an app updated in place gets its new glyph.
    private struct Key: Hashable {
        var path: String
        var modified: Date?
    }

    private static let cache = Mutex<[Key: CGImage?]>([:])

    /// The glyph of the bundle at `path`, an app or any bundle with an icon of its own, trimmed to
    /// its ink; nil where IconServices can't say.
    static func glyph(forBundleAt path: String) -> CGImage? {
        let modified = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        let key = Key(path: path, modified: modified)
        if let cached = cache.withLock({ $0[key] }) { return cached }
        let glyph = segmentation(of: path).flatMap(glyph(fromSegmentation:))
        cache.withLock { cache in
            cache = cache.filter { $0.key.path != path }
            cache[key] = glyph
        }
        return glyph
    }

    static var isAvailable: Bool { IconServices.shared != nil }

    // MARK: - IconServices

    /// Pixels on a side: enough to stay sharp scaled down to any icon size a bar draws.
    private static let side = 256

    private struct IconServices: @unchecked Sendable {
        typealias Send = @convention(c) (AnyObject, ObjectiveC.Selector) -> UnsafeMutableRawPointer?
        typealias SendURL = @convention(c) (AnyObject, ObjectiveC.Selector, NSURL) -> UnsafeMutableRawPointer?
        typealias SendSize = @convention(c) (AnyObject, ObjectiveC.Selector, CGSize, Double) -> UnsafeMutableRawPointer?
        typealias SendObject = @convention(c) (AnyObject, ObjectiveC.Selector, AnyObject) -> UnsafeMutableRawPointer?

        let icon: AnyClass
        let descriptor: AnyClass
        let send: UnsafeMutableRawPointer

        static let shared: IconServices? = {
            guard dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY) != nil,
                  let icon = NSClassFromString("ISBundleIcon"),
                  let descriptor = NSClassFromString("ISImageDescriptor"),
                  let send = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "objc_msgSend"),
                  class_respondsToSelector(icon, NSSelectorFromString("initWithBundleURL:")),
                  class_respondsToSelector(icon, NSSelectorFromString("prepareImageForDescriptor:")),
                  class_respondsToSelector(icon, NSSelectorFromString("CGImageForImageDescriptor:")),
                  class_respondsToSelector(descriptor, NSSelectorFromString("initWithSize:scale:")),
                  class_respondsToSelector(descriptor, NSSelectorFromString("setAppearanceVariant:")),
                  class_respondsToSelector(descriptor, NSSelectorFromString("setBackground:"))
            else { return nil }
            return IconServices(icon: icon, descriptor: descriptor, send: send)
        }()

        /// `alloc` hands back an object `init…` consumes, and `init…` one this owns.
        func make(_ type: AnyClass, _ initialize: (AnyObject) -> UnsafeMutableRawPointer?) -> AnyObject? {
            let alloc = unsafeBitCast(send, to: Send.self)
            guard let allocated = alloc(type, NSSelectorFromString("alloc")),
                  let made = initialize(Unmanaged<AnyObject>.fromOpaque(allocated).takeUnretainedValue())
            else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(made).takeRetainedValue()
        }

        func segmentation(of url: URL, side: Int) -> CGImage? {
            let withURL = unsafeBitCast(send, to: SendURL.self)
            let withSize = unsafeBitCast(send, to: SendSize.self)
            let withObject = unsafeBitCast(send, to: SendObject.self)
            guard let icon = make(self.icon, { withURL($0, NSSelectorFromString("initWithBundleURL:"), url as NSURL) }),
                  let descriptor = make(self.descriptor, {
                      withSize($0, NSSelectorFromString("initWithSize:scale:"), CGSize(width: side, height: side), 1)
                  }) as? NSObject
            else { return nil }
            descriptor.setValue(2, forKey: "appearanceVariant")
            descriptor.setValue(1, forKey: "background")
            _ = withObject(icon, NSSelectorFromString("prepareImageForDescriptor:"), descriptor)
            // Not retained for us: taking it retains it past `icon`.
            guard let image = withObject(icon, NSSelectorFromString("CGImageForImageDescriptor:"), descriptor)
            else { return nil }
            return Unmanaged<CGImage>.fromOpaque(image).takeUnretainedValue()
        }
    }

    private static func segmentation(of path: String) -> CGImage? {
        IconServices.shared?.segmentation(of: URL(fileURLWithPath: path), side: side)
    }

    // MARK: - From segmentation to glyph

    /// Coverage from the map's red. Where the plate itself came out lit, an icon drawn edge to edge
    /// whose foreground is the whole plate, the plate's level is taken off, so what is drawn on it
    /// shows rather than a rounded square. Then levels, so a glyph's mid-tones read at a bar's
    /// sizes, and a trim to the ink, so it fills its box as a symbol does. Nil for a map with no ink.
    static func glyph(fromSegmentation map: CGImage) -> CGImage? {
        let n = map.width
        guard n > 0, map.height == n else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        var rgba = [UInt8](repeating: 0, count: n * n * 4)
        guard let reader = CGContext(data: &rgba, width: n, height: n, bitsPerComponent: 8,
                                     bytesPerRow: n * 4, space: space, bitmapInfo: info)
        else { return nil }
        reader.draw(map, in: CGRect(x: 0, y: 0, width: n, height: n))
        let red = (0..<(n * n)).map { Double(rgba[$0 * 4]) / 255 }

        // The plate on macOS's icon grid: 824 of 1024, its corners about 0.225 of that.
        let plate = Double(n) * 824 / 1024
        let corner = plate * 0.225
        /// How far inside the plate's edge a pixel is; negative outside it.
        func depth(_ x: Int, _ y: Int) -> Double {
            let cx = abs(Double(x) + 0.5 - Double(n) / 2) - (plate / 2 - corner)
            let cy = abs(Double(y) + 0.5 - Double(n) / 2) - (plate / 2 - corner)
            let outside = (max(cx, 0) * max(cx, 0) + max(cy, 0) * max(cy, 0)).squareRoot()
            return -(outside + min(max(cx, cy), 0) - corner)
        }
        // The plate's level, from a ring just inside its edge, where a glyph seldom reaches.
        var ring: [Double] = []
        for y in 0..<n {
            for x in 0..<n where (plate * 0.04..<plate * 0.08).contains(depth(x, y)) {
                ring.append(red[y * n + x])
            }
        }
        ring.sort()
        let level = ring.isEmpty ? 0 : ring[ring.count / 2]
        let lit = level > 0.08 * (red.max() ?? 0)

        var coverage = red
        if lit {
            for y in 0..<n {
                for x in 0..<n {
                    // Faded out over the plate's outer edge, which would otherwise outline it.
                    let edge = min(max((depth(x, y) - plate * 0.03) / (plate * 0.04), 0), 1)
                    coverage[y * n + x] = abs(red[y * n + x] - level) * edge
                }
            }
        }
        let peak = coverage.max() ?? 0
        guard peak > 0.02 else { return nil }
        var out = [UInt8](repeating: 0, count: n * n * 4)
        var ink = (minX: n, minY: n, maxX: -1, maxY: -1)
        for i in 0..<(n * n) {
            let v = UInt8(min(max((coverage[i] / peak - 0.1) / 0.65, 0), 1) * 255)
            out[i * 4] = v; out[i * 4 + 1] = v; out[i * 4 + 2] = v; out[i * 4 + 3] = v
            if v > 20 {
                let x = i % n, y = i / n
                ink = (min(ink.minX, x), min(ink.minY, y), max(ink.maxX, x), max(ink.maxY, y))
            }
        }
        guard ink.maxX >= 0,
              let whole = CGContext(data: &out, width: n, height: n, bitsPerComponent: 8,
                                    bytesPerRow: n * 4, space: space, bitmapInfo: info)?.makeImage()
        else { return nil }
        let trimmed = max(ink.maxX - ink.minX, ink.maxY - ink.minY) + 4
        let centre = (x: (ink.minX + ink.maxX) / 2, y: (ink.minY + ink.maxY) / 2)
        guard let square = CGContext(data: nil, width: trimmed, height: trimmed, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: info)
        else { return nil }
        // Rows count down from the top in memory and up from the bottom in a context.
        square.draw(whole, in: CGRect(x: trimmed / 2 - centre.x, y: trimmed / 2 - (n - centre.y),
                                      width: n, height: n))
        return square.makeImage()
    }
}

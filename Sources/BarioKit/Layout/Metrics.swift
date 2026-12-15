import AppKit
import CoreText

/// Everything layout needs to know about how big things draw. Injectable so the layout tests
/// can assert exact numbers without the machine's fonts deciding the answer.
public protocol Metrics: Sendable {
    func textSize(_ text: String, style: Style) -> CGSize
    func iconSize(_ icon: IconSpec, style: Style) -> CGSize
    func lineHeight(_ style: Style) -> Double
}

/// The real one: CoreText for text, SF Symbols for icons, both cached because a clock
/// re-measures the same six glyphs every minute.
public final class CoreTextMetrics: Metrics, @unchecked Sendable {
    private let lock = NSLock()
    private var textCache: [TextKey: CGSize] = [:]
    private var iconCache: [IconKey: CGSize] = [:]

    private struct TextKey: Hashable {
        var text: String
        var font: FontSpec
        var letterSpacing: Double
        var transform: TextTransform
    }

    private struct IconKey: Hashable {
        var icon: IconSpec
        var size: Double
        var weight: Double
    }

    public init() {}

    public func textSize(_ text: String, style: Style) -> CGSize {
        let key = TextKey(text: text, font: style.font, letterSpacing: style.letterSpacing,
                          transform: style.textTransform)
        lock.lock()
        if let cached = textCache[key] { lock.unlock(); return cached }
        lock.unlock()

        let transformed = style.textTransform.apply(to: text)
        let font = CoreTextMetrics.font(for: style.font)
        let line = CoreTextMetrics.line(transformed, font: font, letterSpacing: style.letterSpacing)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        let size = CGSize(width: ceil(width), height: ceil(ascent + descent))

        lock.lock()
        textCache[key] = size
        if textCache.count > 4096 { textCache.removeAll(keepingCapacity: true) }
        lock.unlock()
        return size
    }

    public func iconSize(_ icon: IconSpec, style: Style) -> CGSize {
        let key = IconKey(icon: icon, size: style.effectiveIconSize, weight: style.effectiveIconWeight)
        lock.lock()
        if let cached = iconCache[key] { lock.unlock(); return cached }
        lock.unlock()

        // As tall as the point size. A symbol is as wide as it draws at that size, and any
        // height past the frame overhangs (`symbolRect`): scaling every image to one height
        // would undo the optical sizing that makes symbols look alike, shrinking tall ones and
        // growing flat ones. A file has no point size to draw at, so it is scaled to fit.
        let point = style.effectiveIconSize
        var size = CGSize(width: point, height: point)
        if let image = CoreTextMetrics.image(for: icon, style: style) {
            let natural = image.size
            if !icon.isFile {
                size.width = ceil(natural.width)
            } else if natural.height > 0 {
                size.width = ceil(natural.width * point / natural.height)
            }
        }

        lock.lock()
        iconCache[key] = size
        lock.unlock()
        return size
    }

    public func lineHeight(_ style: Style) -> Double {
        let font = CoreTextMetrics.font(for: style.font)
        return ceil(font.ascender - font.descender)
    }

    public static func image(for icon: IconSpec, style: Style) -> NSImage? {
        switch icon {
        case .symbol(let name):
            let weight = NSFont.Weight(styleWeight: style.effectiveIconWeight)
            let configuration = NSImage.SymbolConfiguration(pointSize: style.effectiveIconSize,
                                                            weight: weight)
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        case .file(let path):
            let path = (path as NSString).expandingTildeInPath
            // An app is a folder, with no image of its own to read: it draws as Finder shows it.
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return bundleIcon(path, style: style)
            }
            return NSImage(contentsOfFile: path)
        case .app(let id):
            // Resolved, not `/Applications/<name>.app`: Safari's there is a link, which Finder
            // badges as an alias.
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return bundleIcon(url.path, style: style)
        }
    }

    /// A bundle as Finder shows it, or under `monochrome` its glyph for the tint to fill, since
    /// the whole icon's alpha would fill as a rounded square.
    private static func bundleIcon(_ path: String, style: Style) -> NSImage {
        if style.iconRendering == .monochrome, let glyph = AppGlyphs.glyph(forBundleAt: path) {
            return NSImage(cgImage: glyph, size: NSSize(width: glyph.width, height: glyph.height))
        }
        return NSWorkspace.shared.icon(forFile: path)
    }

    /// Where a symbol draws in a frame laid out for it: at its own size, on the baseline text
    /// of its point size would have there (`drawText` centres the ascender/descender box), so
    /// symbols sit level with each other and with text. The alignment rectangle starts at the
    /// symbol's baseline. Taller symbols reach past the frame, up to about a third of the point
    /// size each way (`NodeRasterizer.overhang`). In a frame wider than itself, given a `width`
    /// so a column of symbols lines up, it is centred.
    public static func symbolRect(_ image: NSImage, in frame: CGRect, style: Style) -> CGRect {
        let font = NSFont.systemFont(ofSize: style.effectiveIconSize)
        let baseline = frame.midY - (font.ascender + font.descender) / 2
        return CGRect(x: frame.minX + max(0, (frame.width - image.size.width) / 2),
                      y: baseline - image.alignmentRect.minY,
                      width: image.size.width, height: image.size.height)
    }

    public static func font(for spec: FontSpec) -> NSFont {
        let weight = NSFont.Weight(styleWeight: spec.weight)
        switch spec.family {
        case .system, .systemUI:
            return NSFont.systemFont(ofSize: spec.size, weight: weight)
        case .monospace:
            return NSFont.monospacedSystemFont(ofSize: spec.size, weight: weight)
        case .named(let name):
            if let font = NSFont(name: name, size: spec.size) { return font }
            return NSFont.systemFont(ofSize: spec.size, weight: weight)
        }
    }

    /// The line a text node is measured as and drawn as, from one place so the two agree.
    ///
    /// A figure space comes out exactly as wide as the font's `0`. Padding with them is how a
    /// number that changes keeps its width (`Humanise.rate`), and that only holds if they are
    /// as wide as a digit, which not every font makes them: SF Mono has no figure space, so
    /// CoreText draws Menlo's, 5.418pt at 9pt to SF Mono's 5.563pt digit, and a padded rate
    /// would measure a point narrower than a full one, sliding the whole bar whenever the
    /// padding changes.
    static func line(_ text: String, font: NSFont, letterSpacing: Double,
                     color: NSColor? = nil) -> CTLine {
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let color { attributes[.foregroundColor] = color }
        if letterSpacing != 0 { attributes[.kern] = letterSpacing }
        let string = NSMutableAttributedString(string: text, attributes: attributes)
        let slack = text.contains(figureSpace) ? figureSlack(font) : 0
        if slack != 0 {
            let characters = text as NSString
            var range = characters.range(of: figureSpace)
            while range.location != NSNotFound {
                string.addAttribute(.kern, value: letterSpacing + slack, range: range)
                let rest = range.upperBound
                range = characters.range(of: figureSpace,
                                         range: NSRange(location: rest, length: characters.length - rest))
            }
        }
        return CTLineCreateWithAttributedString(string)
    }

    private static let figureSpace = "\u{2007}"

    /// How much wider the font's `0` draws than its figure space. Measured as drawn, since the
    /// figure space may come from a fallback font and the font's own glyphs would not say so.
    private static func figureSlack(_ font: NSFont) -> CGFloat {
        func width(_ text: String) -> CGFloat {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        return width("0") - width(figureSpace)
    }
}

extension NSFont.Weight {
    init(styleWeight: Double) {
        switch styleWeight {
        case ..<150: self = .ultraLight
        case ..<250: self = .thin
        case ..<350: self = .light
        case ..<450: self = .regular
        case ..<550: self = .medium
        case ..<650: self = .semibold
        case ..<750: self = .bold
        case ..<850: self = .heavy
        default: self = .black
        }
    }
}

extension IconSpec {
    /// A picture with no point size of its own, scaled to fit: anything but a symbol.
    var isFile: Bool { if case .symbol = self { return false } else { return true } }

    /// Whether `monochrome` draws it as coverage, which a canvas fills with its tint: a symbol,
    /// and an app's glyph. A file is drawn as it is.
    var isMask: Bool { if case .file = self { return false } else { return true } }
}

extension TextTransform {
    public func apply(to text: String) -> String {
        switch self {
        case .none: return text
        case .uppercase: return text.uppercased()
        case .lowercase: return text.lowercased()
        case .capitalize: return text.capitalized
        }
    }
}

/// Deterministic metrics for tests: every character is half the font size wide.
public struct FixedMetrics: Metrics {
    public var characterWidth: Double
    public var height: Double

    public init(characterWidth: Double = 0.5, height: Double = 14) {
        self.characterWidth = characterWidth
        self.height = height
    }

    public func textSize(_ text: String, style: Style) -> CGSize {
        let transformed = style.textTransform.apply(to: text)
        let width = Double(transformed.count) * style.font.size * characterWidth
            + Double(max(0, transformed.count - 1)) * style.letterSpacing
        return CGSize(width: width, height: height)
    }

    public func iconSize(_ icon: IconSpec, style: Style) -> CGSize {
        CGSize(width: style.effectiveIconSize, height: style.effectiveIconSize)
    }

    public func lineHeight(_ style: Style) -> Double { height }
}

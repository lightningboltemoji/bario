import AppKit
import Testing
@testable import BarioKit

// Extraction is a few passes over a bitmap, and the real thing asks IconServices: work that would
// pin a thread of the cooperative pool the frame loop's tests are timed on, so it runs off it.
@Suite("App glyphs")
struct AppGlyphTests {
    static let side = 128

    /// What a test reads from a glyph: its size and the alpha at a few points from its top left.
    struct Read: Sendable {
        var width = 0, height = 0
        var alphas: [UInt8] = []
    }

    func read(_ red: @escaping @Sendable (_ x: Int, _ y: Int) -> Double,
              at points: @escaping @Sendable (Int) -> [(Int, Int)] = { _ in [] }) async -> Read? {
        await offPool {
            guard let glyph = AppGlyphs.glyph(fromSegmentation: AppGlyphTests.map(red)) else { return nil }
            let rep = NSBitmapImageRep(cgImage: glyph)
            let alphas = points(glyph.width).map { UInt8((rep.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 0) * 255) }
            return Read(width: glyph.width, height: glyph.height, alphas: alphas)
        }
    }

    /// A segmentation map as IconServices draws one: coverage in red, on black.
    static func map(_ red: (_ x: Int, _ y: Int) -> Double) -> CGImage {
        let n = AppGlyphTests.side
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let i = (y * n + x) * 4
                pixels[i] = UInt8(red(x, y) * 255)
                pixels[i + 3] = 255
            }
        }
        return CGContext(data: &pixels, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }

    @Test("a glyph is its ink, in a square trimmed to it")
    func trims() async throws {
        let glyph = try #require(await read({ x, y in hypot(Double(x) - 64, Double(y) - 64) < 20 ? 0.8 : 0 },
                                            at: { side in [(side / 2, side / 2), (0, 0)] }))
        #expect(glyph.width == glyph.height)
        #expect(abs(glyph.width - 44) <= 2, "the disc's 40 and 2 either side, not the 128 it was drawn in")
        #expect(glyph.alphas == [255, 0], "its brightest solid, and nothing past it")
    }

    @Test("a plate that came out lit is taken off, leaving what is drawn on it")
    func knocksOutPlate() async throws {
        // An icon whose foreground is its whole plate, with a dark bar drawn down its middle.
        let glyph = try #require(await read({ x, y in
            let onPlate = (14..<114).contains(x) && (14..<114).contains(y)
            let onBar = (60..<68).contains(x) && (30..<98).contains(y)
            return onBar ? 0.1 : onPlate ? 0.8 : 0
        }, at: { side in [(side / 2, side / 2), (side / 2 - 24, side / 2)] }))
        #expect(glyph.alphas[0] > 200, "the bar")
        #expect(glyph.alphas[1] < 20, "the plate beside it")
        #expect(glyph.height < 80, "trimmed to the bar, not the plate")
    }

    @Test("a map with no ink has no glyph")
    func empty() async {
        #expect(await read({ _, _ in 0 }) == nil)
    }

    @Test("an app is found by its bundle id, and under monochrome is its glyph",
          .enabled(if: AppGlyphs.isAvailable))
    func finder() async throws {
        let (icon, glyph, missing) = await offPool { () -> (CGSize?, CGSize?, Bool) in
            var style = Style()
            style.iconRendering = .multicolor
            let icon = CoreTextMetrics.image(for: .app("com.apple.finder"), style: style)?.size
            style.iconRendering = .monochrome
            let glyph = CoreTextMetrics.image(for: .app("com.apple.finder"), style: style)?.size
            return (icon, glyph, CoreTextMetrics.image(for: .app("invalid.bundle.nothing.here"), style: style) == nil)
        }
        #expect(try #require(glyph) != (try #require(icon)), "trimmed to the face, where the icon is its whole canvas")
        #expect(missing)
    }
}

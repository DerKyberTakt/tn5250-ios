import SwiftUI
import UIKit

/// A logo reveal drawn as a grid of monospaced characters. A round lens swells
/// over the symbol (glyphs bulge and split into red, green and blue at the rim),
/// then widens across the wordmark while the floor dots fade and the characters
/// decode left to right. It plays once (or repeats with `loop`), then holds; the
/// timeline is paused while nothing moves. Tap to play again. With Reduce Motion
/// the final picture shows at once.
struct LensLogo: View {
    let symbol: String
    let wordmark: String
    let loop: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var raster: LensRaster?
    @State private var startDate = Date()
    @State private var playing = true
    @State private var runID = 0

    private static let totalSeconds: Double = 2.6
    private static let pauseSeconds: Double = 1.2
    /// Enough rows that the name under the symbol can be read.
    private static let rowCount = 40
    private static let ramp: [Character] = Array(" .:-=+*#%@")

    init(symbol: String = "5250", wordmark: String = "TN5250", loop: Bool = false) {
        self.symbol = symbol
        self.wordmark = wordmark
        self.loop = loop
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !playing)) { timeline in
                Canvas { context, size in
                    guard let raster = raster else { return }
                    var progress: Double = 1
                    var tick = 0
                    if playing {
                        var elapsed = timeline.date.timeIntervalSince(startDate)
                        if elapsed < 0 { elapsed = 0 }
                        if loop {
                            elapsed = elapsed.truncatingRemainder(dividingBy: LensLogo.totalSeconds + LensLogo.pauseSeconds)
                        }
                        progress = min(1, elapsed / LensLogo.totalSeconds)
                        tick = Int(elapsed * 18)
                    }
                    LensLogo.draw(&context, size: size, raster: raster, progress: progress, tick: tick)
                }
            }
            .onAppear {
                rebuild(for: geo.size)
                begin()
            }
            .onChange(of: geo.size) { newSize in
                rebuild(for: newSize)
            }
        }
        .frame(height: 240)
        .contentShape(Rectangle())
        .onTapGesture {
            Haptics.tap()
            if !reduceMotion {
                begin()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(wordmark) logo"))
        .accessibilityHint(Text(verbatim: "Plays the reveal again"))
        .accessibilityAddTraits(.isButton)
    }

    /// Starts the reveal from the beginning, or shows the end state with Reduce Motion.
    private func begin() {
        if reduceMotion {
            playing = false
            return
        }
        startDate = Date()
        playing = true
        runID += 1
        if !loop {
            let token = runID
            DispatchQueue.main.asyncAfter(deadline: .now() + LensLogo.totalSeconds + 0.15) {
                if token == runID {
                    playing = false
                }
            }
        }
    }

    /// Rasterises the symbol and wordmark for the current size.
    private func rebuild(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let rows = LensLogo.rowCount
        let cellH = size.height / CGFloat(rows)
        let wanted = Int(size.width / (cellH * 0.62))
        let cols = max(24, min(140, wanted))
        let aspect = (size.width / CGFloat(cols)) / cellH
        if let existing = raster, existing.cols == cols, existing.rows == rows,
           abs(existing.aspect - aspect) < 0.001 {
            return
        }
        raster = LensRaster.make(cols: cols, rows: rows, aspect: aspect,
                                 symbol: symbol, wordmark: wordmark)
    }

    private static func ease(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }

    /// Draws one frame. `progress` runs 0...1 over the whole reveal.
    private static func draw(_ context: inout GraphicsContext, size: CGSize,
                             raster: LensRaster, progress p: Double, tick: Int) {
        let cols = raster.cols
        let rows = raster.rows
        guard cols > 0, rows > 0, size.width > 0, size.height > 0 else { return }
        let cellW = size.width / CGFloat(cols)
        let cellH = size.height / CGFloat(rows)
        let aspect = raster.aspect
        let font = Font.system(size: cellH * 0.92, design: .monospaced)

        let shotOneEnd = 0.45
        let s1: Double = min(1, p / shotOneEnd)
        let s2: Double = p <= shotOneEnd ? 0 : min(1, (p - shotOneEnd) / (1 - shotOneEnd))
        let bulge: Double = p <= shotOneEnd ? 1 : max(0, 1 - s2 / 0.4)
        let lensRadius: CGFloat = raster.symbolRadius * CGFloat(ease(s1))
        let bandHalf: CGFloat = raster.wordHalfWidth * 1.35 * CGFloat(ease(s2))
        let splitRow = raster.splitRow
        let finished = p >= 1

        // Resolve each glyph of the ramp once and reuse it for every cell.
        var white: [GraphicsContext.ResolvedText] = []
        for glyph in ramp {
            white.append(context.resolve(Text(verbatim: String(glyph)).font(font).foregroundColor(.white)))
        }
        var red: [GraphicsContext.ResolvedText] = []
        var green: [GraphicsContext.ResolvedText] = []
        var blue: [GraphicsContext.ResolvedText] = []
        let useSplit = !finished
        if useSplit {
            for glyph in ramp {
                let text = String(glyph)
                red.append(context.resolve(Text(verbatim: text).font(font)
                    .foregroundColor(Color(red: 1.0, green: 0.25, blue: 0.3))))
                green.append(context.resolve(Text(verbatim: text).font(font)
                    .foregroundColor(Color(red: 0.3, green: 1.0, blue: 0.4))))
                blue.append(context.resolve(Text(verbatim: text).font(font)
                    .foregroundColor(Color(red: 0.3, green: 0.5, blue: 1.0))))
            }
        }

        // Faint accent glow behind the revealed characters.
        let glowAmount: Double = p <= shotOneEnd ? 0 : ease(s2)
        if glowAmount > 0.01 {
            var glow = Path()
            for index in raster.glowCells {
                let row = index / cols
                let col = index % cols
                if row >= splitRow {
                    let x = (CGFloat(col) + 0.5) * aspect
                    if abs(x - raster.wordCenterX) > bandHalf { continue }
                }
                glow.addEllipse(in: CGRect(x: CGFloat(col) * cellW - cellW * 0.3,
                                           y: CGFloat(row) * cellH - cellH * 0.1,
                                           width: cellW * 1.6,
                                           height: cellH * 1.2))
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 3))
                layer.fill(glow, with: .color(AppColors.accent.opacity(0.35 * glowAmount)))
            }
        }

        for row in 0..<rows {
            let y = CGFloat(row) + 0.5
            let isWordRow = row >= splitRow
            for col in 0..<cols {
                let index = row * cols + col
                let x = (CGFloat(col) + 0.5) * aspect
                let point = CGPoint(x: (CGFloat(col) + 0.5) * cellW, y: (CGFloat(row) + 0.5) * cellH)
                var coverage: Float = 0
                var shown = false
                var rim = false

                if isWordRow {
                    if s2 > 0 {
                        let dx = abs(x - raster.wordCenterX)
                        if dx <= bandHalf {
                            shown = true
                            coverage = raster.coverage[index]
                            rim = s2 < 1 && dx > bandHalf - 2.0
                        }
                    }
                } else if lensRadius > 0 {
                    let dx = x - raster.symbolCenter.x
                    let dy = y - raster.symbolCenter.y
                    let distance = (dx * dx + dy * dy).squareRoot()
                    if distance <= lensRadius {
                        shown = true
                        let u = distance / lensRadius
                        let factor = 1 - CGFloat(bulge) * 0.5 * (1 - u * u)
                        coverage = raster.sample(x: raster.symbolCenter.x + dx * factor,
                                                 y: raster.symbolCenter.y + dy * factor)
                        rim = bulge > 0 && u > 0.86
                    }
                }

                var glyphIndex = 0
                if shown && coverage > 0.06 {
                    let boosted = min(1.0, Double(coverage) * 1.5)
                    glyphIndex = min(9, max(1, Int(boosted * 9.99)))
                    if isWordRow && !finished {
                        let left = raster.wordCenterX - raster.wordHalfWidth
                        let along = Double((x - left) / (2 * raster.wordHalfWidth))
                        let settle = min(1, max(0, along))
                        let local = (s2 - 0.15 - settle * 0.55) / 0.3
                        if local < 0.999 {
                            let mixed = (row &* 73856093) ^ (col &* 19349663) ^ (tick &* 83492791)
                            glyphIndex = 2 + Int(UInt(bitPattern: mixed) % 8)
                        }
                    }
                }

                if glyphIndex > 0 {
                    if rim && useSplit {
                        let shift = cellW * 0.45
                        context.opacity = 0.6
                        context.draw(red[glyphIndex], at: CGPoint(x: point.x - shift, y: point.y), anchor: .center)
                        context.draw(green[glyphIndex], at: point, anchor: .center)
                        context.draw(blue[glyphIndex], at: CGPoint(x: point.x + shift, y: point.y), anchor: .center)
                    } else {
                        context.opacity = 1
                        context.draw(white[glyphIndex], at: point, anchor: .center)
                    }
                } else {
                    let dotOpacity: Double = shown ? 0.12 * (1 - s2) : 0.05 * (1 - s2)
                    if dotOpacity > 0.002 {
                        context.opacity = dotOpacity
                        context.draw(white[1], at: point, anchor: .center)
                    }
                }
            }
        }
        context.opacity = 1
    }
}

/// The logo sampled once into a grid of coverage values, one per character cell.
private struct LensRaster {
    let cols: Int
    let rows: Int
    /// Cell width divided by cell height.
    let aspect: CGFloat
    let coverage: [Float]
    /// Cells with solid coverage, used for the glow.
    let glowCells: [Int]
    /// First row of the wordmark area.
    let splitRow: Int
    /// Symbol centre and radius in row units (one row = 1).
    let symbolCenter: CGPoint
    let symbolRadius: CGFloat
    let wordCenterX: CGFloat
    let wordHalfWidth: CGFloat

    func sample(x: CGFloat, y: CGFloat) -> Float {
        let col = Int((x / aspect).rounded(.down))
        let row = Int(y.rounded(.down))
        guard col >= 0, col < cols, row >= 0, row < rows else { return 0 }
        return coverage[row * cols + col]
    }

    private static func attributes(size: CGFloat, kern: CGFloat, mono: Bool) -> [NSAttributedString.Key: Any] {
        let font: UIFont
        if mono {
            font = UIFont.monospacedSystemFont(ofSize: size, weight: .heavy)
        } else {
            font = UIFont.systemFont(ofSize: size, weight: .black)
        }
        return [
            .font: font,
            .foregroundColor: UIColor.white,
            .kern: kern
        ]
    }

    /// Draws the symbol and the wordmark big and bold into a grayscale bitmap
    /// (three samples per cell in each direction) and averages it down to one value per cell.
    static func make(cols: Int, rows: Int, aspect: CGFloat, symbol: String, wordmark: String) -> LensRaster? {
        let oversample = 3
        let width = cols * oversample
        let height = rows * oversample
        let space = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Flip so (0,0) is the top-left, then scale so one unit is one row tall
        // and `aspect` units wide per column.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        let virtualWidth = CGFloat(cols) * aspect
        let virtualHeight = CGFloat(rows)
        ctx.scaleBy(x: CGFloat(width) / virtualWidth, y: CGFloat(height) / virtualHeight)

        UIGraphicsPushContext(ctx)

        // Symbol, upper part.
        let symbolCenterY = virtualHeight * 0.33
        var symbolSize = virtualHeight * 0.52
        var symbolAttrs = attributes(size: symbolSize, kern: 0, mono: false)
        var symbolBox = (symbol as NSString).size(withAttributes: symbolAttrs)
        let symbolMaxWidth = virtualWidth * 0.78
        if symbolBox.width > symbolMaxWidth && symbolBox.width > 0 {
            symbolSize = symbolSize * symbolMaxWidth / symbolBox.width
            symbolAttrs = attributes(size: symbolSize, kern: 0, mono: false)
            symbolBox = (symbol as NSString).size(withAttributes: symbolAttrs)
        }
        (symbol as NSString).draw(at: CGPoint(x: virtualWidth / 2 - symbolBox.width / 2,
                                              y: symbolCenterY - symbolBox.height / 2),
                                  withAttributes: symbolAttrs)

        // Wordmark, lower part.
        let wordCenterY = virtualHeight * 0.80
        var wordSize = virtualHeight * 0.30
        var wordAttrs = attributes(size: wordSize, kern: wordSize * 0.12, mono: true)
        var wordBox = (wordmark as NSString).size(withAttributes: wordAttrs)
        let wordMaxWidth = virtualWidth * 0.86
        if wordBox.width > wordMaxWidth && wordBox.width > 0 {
            wordSize = wordSize * wordMaxWidth / wordBox.width
            wordAttrs = attributes(size: wordSize, kern: wordSize * 0.12, mono: true)
            wordBox = (wordmark as NSString).size(withAttributes: wordAttrs)
        }
        (wordmark as NSString).draw(at: CGPoint(x: virtualWidth / 2 - wordBox.width / 2,
                                                y: wordCenterY - wordBox.height / 2),
                                    withAttributes: wordAttrs)

        UIGraphicsPopContext()

        guard let data = ctx.data else { return nil }
        let bytesPerRow = ctx.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        var values = [Float](repeating: 0, count: cols * rows)
        var glow: [Int] = []
        let denominator = Float(255 * oversample * oversample)
        for row in 0..<rows {
            for col in 0..<cols {
                var sum = 0
                for dy in 0..<oversample {
                    let base = (row * oversample + dy) * bytesPerRow + col * oversample
                    for dx in 0..<oversample {
                        sum += Int(pixels[base + dx])
                    }
                }
                let value = Float(sum) / denominator
                values[row * cols + col] = value
                if value > 0.35 { glow.append(row * cols + col) }
            }
        }

        let halfWidth = symbolBox.width / 2 * 0.95
        let halfHeight = symbolSize * 0.4
        let radius = (halfWidth * halfWidth + halfHeight * halfHeight).squareRoot() * 1.05
        return LensRaster(cols: cols, rows: rows, aspect: aspect, coverage: values, glowCells: glow,
                          splitRow: Int(virtualHeight * 0.66),
                          symbolCenter: CGPoint(x: virtualWidth / 2, y: symbolCenterY),
                          symbolRadius: radius,
                          wordCenterX: virtualWidth / 2,
                          wordHalfWidth: max(1, wordBox.width / 2))
    }
}

import UIKit

/// The constructs of the enhanced 5250 interface on a screen, as the Go core reports them
/// (core/mobile Gui): windows, scroll bars and selection fields. Rows and columns count
/// from 0. The characters the host would show on a plain display are still in the cells;
/// the cells a control replaces are flagged there, so they are not drawn twice.
struct GuiState: Decodable, Equatable {
    struct Window: Decodable, Equatable {
        var row = 0
        var col = 0
        var rows = 0
        var cols = 0
        var title = ""
        var titleAlign = "center"
        var footer = ""
        var footerAlign = "center"
    }

    struct Bar: Decodable, Equatable {
        var row = 0
        var col = 0
        var horizontal = false
        /// Rows (or columns) the bar occupies, arrows included.
        var size = 0
        /// Rows (or columns) that can be scrolled through, and how many come before the first shown.
        var total = 0
        var pos = 0
        /// Rows (or columns) that show at once: what the slider stands for.
        var page = 0
    }

    struct Choice: Decodable, Equatable {
        var row = 0
        var col = 0
        var length = 0
        /// The column of the radio button or check box, -1 when the field has none.
        var indicator = -1
        /// "available", "selected" or "unavailable".
        var state = "available"
        var empty = false
        var noBox = false
        /// The offset of the mnemonic letter in the text, -1 for none.
        var mnemonic = -1
    }

    struct Selection: Decodable, Equatable {
        /// "radio", "check", "button" or "plain" (menu bars and lists: text only).
        var style = "plain"
        /// The choice the selection cursor is on, -1 when the cursor is elsewhere.
        var cursor = -1
        var choices: [Choice] = []
        var sepRow = -1
        var sepCol = 0
        var sepLength = 0
    }

    var windows: [Window] = []
    var bars: [Bar] = []
    var selections: [Selection] = []

    var isEmpty: Bool { return windows.isEmpty && bars.isEmpty && selections.isEmpty }

    /// Reads the JSON of the Go core; anything unreadable is an empty state.
    static func parse(_ json: String) -> GuiState {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let state = try? JSONDecoder().decode(GuiState.self, from: data) else { return GuiState() }
        return state
    }
}

/// Draws the controls of the enhanced interface under the text of the screen.
enum GuiPainter {
    struct Layout {
        var originX: CGFloat
        var originY: CGFloat
        var cellW: CGFloat
        var cellH: CGFloat
        var font: UIFont

        func rect(row: Int, col: Int, width: Int = 1, height: Int = 1) -> CGRect {
            return CGRect(x: originX + CGFloat(col) * cellW, y: originY + CGFloat(row) * cellH,
                          width: CGFloat(width) * cellW, height: CGFloat(height) * cellH)
        }
    }

    /// True for a colour that is closer to white than to black.
    private static func isLight(_ color: UIColor) -> Bool {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return 0.299 * red + 0.587 * green + 0.114 * blue > 0.6
    }

    /// The background a step away from itself: lighter on a dark screen, darker on a light one.
    private static func lifted(_ background: UIColor, by amount: CGFloat) -> UIColor {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        background.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let target: CGFloat = isLight(background) ? 0 : 1
        return UIColor(red: red + (target - red) * amount, green: green + (target - green) * amount,
                       blue: blue + (target - blue) * amount, alpha: 1)
    }

    static func draw(_ gui: GuiState, in ctx: CGContext, layout g: Layout, palette: Palette) {
        if gui.isEmpty { return }
        let border = palette.color(6)  // blue: what a 5250 draws its window borders in
        let accent = palette.color(3)  // turquoise
        let plate = lifted(palette.background, by: 0.16)
        let radius = min(g.cellH * 0.3, 8)

        for window in gui.windows {
            drawWindow(window, in: ctx, layout: g, border: border, fill: lifted(palette.background, by: 0.07), radius: radius + 2)
        }
        for selection in gui.selections {
            drawSelection(selection, in: ctx, layout: g, border: border, accent: accent, plate: plate, radius: radius)
        }
        for bar in gui.bars {
            drawBar(bar, in: ctx, layout: g, border: border, accent: accent, plate: plate)
        }
    }

    // MARK: windows

    /// A window: a rounded frame through the middle of its border cells, with a shadow,
    /// and the title and the footer as labels on the top and bottom edge.
    private static func drawWindow(_ window: GuiState.Window, in ctx: CGContext, layout g: Layout,
                                   border: UIColor, fill: UIColor, radius: CGFloat) {
        // Column 0 of the rectangle is the attribute, the corner characters sit in column 1.
        let frame = CGRect(x: g.originX + (CGFloat(window.col) + 1.5) * g.cellW,
                           y: g.originY + (CGFloat(window.row) + 0.5) * g.cellH,
                           width: CGFloat(max(window.cols - 3, 1)) * g.cellW,
                           height: CGFloat(max(window.rows - 1, 1)) * g.cellH)
        let path = UIBezierPath(roundedRect: frame, cornerRadius: radius)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 3, height: 5), blur: 14, color: UIColor(white: 0, alpha: 0.6).cgColor)
        fill.setFill()
        path.fill()
        ctx.restoreGState()
        border.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        drawWindowLabel(window.title, align: window.titleAlign, lineY: frame.minY, frame: frame, layout: g, fill: border)
        drawWindowLabel(window.footer, align: window.footerAlign, lineY: frame.maxY, frame: frame, layout: g, fill: border)
    }

    private static func drawWindowLabel(_ text: String, align: String, lineY: CGFloat, frame: CGRect,
                                        layout g: Layout, fill: UIColor) {
        if text.isEmpty { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: g.font,
            .foregroundColor: isLight(fill) ? UIColor.black : UIColor.white,
        ]
        let label = text as NSString
        let textWidth = label.size(withAttributes: attributes).width
        let pad = g.cellW * 0.6
        let width = min(frame.width - g.cellW, textWidth + pad * 2)
        if width <= pad * 2 { return }
        var x = frame.minX + (frame.width - width) / 2
        if align == "left" { x = frame.minX + g.cellW }
        if align == "right" { x = frame.maxX - g.cellW - width }
        let box = CGRect(x: x, y: lineY - g.cellH / 2 + 1, width: width, height: g.cellH - 2)
        fill.setFill()
        UIBezierPath(roundedRect: box, cornerRadius: min(g.cellH * 0.3, 8)).fill()
        label.draw(with: CGRect(x: box.minX + pad, y: lineY - g.font.lineHeight / 2, width: width - pad * 2, height: g.font.lineHeight),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes, context: nil)
    }

    // MARK: selection fields

    /// Radio buttons and check boxes in the indicator cells, push buttons as rounded
    /// plates behind their text, the selection cursor as a frame, mnemonic letters
    /// underlined, the line under a menu bar.
    private static func drawSelection(_ selection: GuiState.Selection, in ctx: CGContext, layout g: Layout,
                                      border: UIColor, accent: UIColor, plate: UIColor, radius: CGFloat) {
        for (index, choice) in selection.choices.enumerated() where !choice.empty && choice.length > 0 {
            let onCursor = selection.cursor == index
            let alpha: CGFloat = choice.state == "unavailable" ? 0.45 : 1
            let text = g.rect(row: choice.row, col: choice.col, width: choice.length)
            let box = text.insetBy(dx: -g.cellW * 0.35, dy: 0.75)
            if selection.style == "button" {
                if !choice.noBox {
                    let path = UIBezierPath(roundedRect: box, cornerRadius: radius)
                    (choice.state == "selected" ? accent.withAlphaComponent(0.4 * alpha) : plate.withAlphaComponent(alpha)).setFill()
                    path.fill()
                    (onCursor ? accent : border).withAlphaComponent(alpha).setStroke()
                    path.lineWidth = onCursor ? 2 : 1
                    path.stroke()
                }
            } else if (selection.style == "radio" || selection.style == "check") && choice.indicator >= 0 {
                let centre = CGPoint(x: g.originX + (CGFloat(choice.indicator) + 0.5) * g.cellW, y: text.midY)
                let r = max(2.5, min(g.cellH * 0.34, g.cellW * 0.8))
                let mark = CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)
                let outline = selection.style == "radio" ? UIBezierPath(ovalIn: mark)
                    : UIBezierPath(roundedRect: mark, cornerRadius: max(1, r * 0.25))
                plate.withAlphaComponent(alpha).setFill()
                outline.fill()
                (onCursor ? accent : border).withAlphaComponent(alpha).setStroke()
                outline.lineWidth = max(1, r * 0.18)
                outline.stroke()
                if choice.state == "selected" {
                    if selection.style == "radio" {
                        accent.setFill()
                        UIBezierPath(ovalIn: mark.insetBy(dx: r * 0.45, dy: r * 0.45)).fill()
                    } else {
                        let tick = UIBezierPath()
                        tick.move(to: CGPoint(x: centre.x - r * 0.55, y: centre.y))
                        tick.addLine(to: CGPoint(x: centre.x - r * 0.1, y: centre.y + r * 0.5))
                        tick.addLine(to: CGPoint(x: centre.x + r * 0.6, y: centre.y - r * 0.5))
                        tick.lineWidth = max(1.5, r * 0.3)
                        tick.lineCapStyle = .round
                        tick.lineJoinStyle = .round
                        accent.setStroke()
                        tick.stroke()
                    }
                }
            }
            if onCursor && selection.style != "button" {
                let path = UIBezierPath(roundedRect: box, cornerRadius: radius)
                plate.setFill()
                path.fill()
                accent.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
            if choice.mnemonic >= 0 && choice.mnemonic < choice.length {
                (onCursor ? accent : border).withAlphaComponent(alpha).setFill()
                ctx.fill(CGRect(x: text.minX + CGFloat(choice.mnemonic) * g.cellW, y: text.maxY - 1.5, width: g.cellW, height: 1))
            }
        }
        if selection.sepRow >= 0 && selection.sepLength > 0 {
            let line = g.rect(row: selection.sepRow, col: selection.sepCol, width: selection.sepLength)
            border.setFill()
            ctx.fill(CGRect(x: line.minX, y: line.midY - 0.5, width: line.width, height: 1))
        }
    }

    // MARK: scroll bars

    /// Where the parts of a scroll bar are. A vertical bar of the host is three cells wide
    /// (attribute, bar, attribute); the drawn bar sits in the middle of them.
    struct BarGeometry {
        var box: CGRect
        var back: CGRect
        var forward: CGRect
        var thumb: CGRect
    }

    static func geometry(_ bar: GuiState.Bar, layout g: Layout) -> BarGeometry {
        let span: CGFloat = bar.horizontal ? 1 : 3
        let cells = g.rect(row: bar.row, col: bar.col)
        let thickness = min(14, max(6, bar.horizontal ? g.cellH - 2 : span * g.cellW - 2))
        let length = CGFloat(max(bar.size, 1)) * (bar.horizontal ? g.cellW : g.cellH)
        let box = bar.horizontal
            ? CGRect(x: cells.minX, y: cells.minY + (g.cellH - thickness) / 2, width: length, height: thickness)
            : CGRect(x: cells.minX + (span * g.cellW - thickness) / 2, y: cells.minY, width: thickness, height: length)
        // An arrow is one cell, as the core counts a tap on the first or last cell as one.
        let arrow = min(bar.horizontal ? g.cellW : g.cellH, length / 3)
        let back = bar.horizontal ? CGRect(x: box.minX, y: box.minY, width: arrow, height: box.height)
            : CGRect(x: box.minX, y: box.minY, width: box.width, height: arrow)
        let forward = bar.horizontal ? CGRect(x: box.maxX - arrow, y: box.minY, width: arrow, height: box.height)
            : CGRect(x: box.minX, y: box.maxY - arrow, width: box.width, height: arrow)
        let track = max(0, length - 2 * arrow)
        let total = CGFloat(max(bar.total, 1))
        let page = max(1, min(total, CGFloat(bar.page > 0 ? bar.page : bar.size)))
        let pos = max(0, min(total - page, CGFloat(bar.pos)))
        let thumbLength = min(track, max(min(arrow, track), track * page / total))
        let offset = total > page ? (track - thumbLength) * pos / (total - page) : 0
        let thumb = bar.horizontal
            ? CGRect(x: box.minX + arrow + offset, y: box.minY, width: thumbLength, height: box.height)
            : CGRect(x: box.minX, y: box.minY + arrow + offset, width: box.width, height: thumbLength)
        return BarGeometry(box: box, back: back, forward: forward, thumb: thumb)
    }

    private static func drawBar(_ bar: GuiState.Bar, in ctx: CGContext, layout g: Layout,
                                border: UIColor, accent: UIColor, plate: UIColor) {
        let parts = GuiPainter.geometry(bar, layout: g)
        let radius = min(6, parts.box.width / 2, parts.box.height / 2)
        let track = UIBezierPath(roundedRect: parts.box, cornerRadius: radius)
        plate.setFill()
        track.fill()
        border.withAlphaComponent(0.7).setStroke()
        track.lineWidth = 1
        track.stroke()
        drawArrow(in: parts.back, pointing: bar.horizontal ? .left : .up, color: accent)
        drawArrow(in: parts.forward, pointing: bar.horizontal ? .right : .down, color: accent)
        let thumb = parts.thumb.insetBy(dx: 2, dy: 2)
        if thumb.width > 0 && thumb.height > 0 {
            accent.setFill()
            UIBezierPath(roundedRect: thumb, cornerRadius: max(1, radius - 2)).fill()
        }
    }

    private enum Direction { case up, down, left, right }

    private static func drawArrow(in rect: CGRect, pointing direction: Direction, color: UIColor) {
        let cx = rect.midX
        let cy = rect.midY
        let s = max(2.5, min(rect.width, rect.height) * 0.28)
        let path = UIBezierPath()
        switch direction {
        case .up:
            path.move(to: CGPoint(x: cx - s, y: cy + s / 2))
            path.addLine(to: CGPoint(x: cx, y: cy - s / 2))
            path.addLine(to: CGPoint(x: cx + s, y: cy + s / 2))
        case .down:
            path.move(to: CGPoint(x: cx - s, y: cy - s / 2))
            path.addLine(to: CGPoint(x: cx, y: cy + s / 2))
            path.addLine(to: CGPoint(x: cx + s, y: cy - s / 2))
        case .left:
            path.move(to: CGPoint(x: cx + s / 2, y: cy - s))
            path.addLine(to: CGPoint(x: cx - s / 2, y: cy))
            path.addLine(to: CGPoint(x: cx + s / 2, y: cy + s))
        case .right:
            path.move(to: CGPoint(x: cx - s / 2, y: cy - s))
            path.addLine(to: CGPoint(x: cx + s / 2, y: cy))
            path.addLine(to: CGPoint(x: cx - s / 2, y: cy + s))
        }
        path.close()
        color.setFill()
        path.fill()
    }
}

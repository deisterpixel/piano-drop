import SwiftUI

/// The open piece as notes on staves, cut into strips as wide as the window.
@MainActor final class Score {
    let sheet: LeadSheet
    let meter: Meter
    /// The distance between two lines of a staff, and the height of a strip.
    let space: CGFloat, height: CGFloat
    private let above: CGFloat, below: CGFloat
    private let notes: [PianoNote]
    private var pages: (width: CGFloat, bars: [Range<Int>]) = (0, [])
    private var drawn: (page: Int, width: CGFloat, german: Bool, image: CGImage, layout: LeadSheet.Layout)?
    private static var last: Score?

    /// The names of the chords above the staves, and the numbers of the bars below.
    private static let names: CGFloat = 26, numbers: CGFloat = 16

    static func of(_ open: OpenPiece) -> Score {
        if let last, last.meter == open.meter, last.sheet.key == open.analysis.key, last.notes == open.midi.notes { return last }
        let score = Score(open)
        last = score
        return score
    }

    private init(_ open: OpenPiece) {
        // Sixteenths where they are played: this is for reading along, not for a tidy page.
        sheet = LeadSheet(midi: open.midi, analysis: open.analysis, meter: open.meter, sixteenths: true)
        meter = open.meter
        notes = open.midi.notes
        let reach = sheet.reach, lines = 16.5
        above = min(reach.above, 11); below = min(reach.below, 9)
        // Pieces that reach far up and down get slightly smaller notes rather than half of the window.
        space = min(max((190 - Self.names - Self.numbers) / (above + lines + below), 4.3), 5.6)
        height = (Self.names + Self.numbers + (above + lines + below) * space).rounded(.up)
    }

    func bars(width: CGFloat) -> [Range<Int>] {
        if pages.width != width { pages = (width, sheet.strips(width: width, space: space)) }
        return pages.bars
    }

    func page(at time: Double, width: CGFloat) -> Int {
        let bar = meter.bar(at: time)
        return bars(width: width).lastIndex { $0.lowerBound <= bar } ?? 0
    }

    func picture(_ page: Int, width: CGFloat, german: Bool) -> (CGImage, LeadSheet.Layout)? {
        if let drawn, drawn.page == page, drawn.width == width, drawn.german == german { return (drawn.image, drawn.layout) }
        let bars = bars(width: width), scale: CGFloat = 2
        guard bars.indices.contains(page), width > 100,
              let c = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        var options = LeadSheet.Options()
        options.german = german
        let strip = LeadSheet.Strip(bars: bars[page], size: CGSize(width: width, height: height), space: space, above: above, below: below,
                                    ink: NSColor(Palette.text).cgColor, faint: NSColor(Palette.muted).cgColor)
        let layout = sheet.draw(options, in: c, strip: strip)
        guard let image = c.makeImage() else { return nil }
        drawn = (page, width, german, image, layout)
        return (image, layout)
    }
}

extension LeadSheet.Layout {
    /// The place of a sixteenth of the piece, also between two notes.
    func x(_ slot: Double) -> CGFloat? {
        guard let first = marks.first, let last = marks.last, slot >= Double(first.slot), slot <= Double(last.slot) else { return nil }
        guard let next = marks.firstIndex(where: { Double($0.slot) > slot }) else { return last.x }
        let a = marks[next - 1], b = marks[next]
        return a.x + (b.x - a.x) * CGFloat((slot - Double(a.slot)) / Double(b.slot - a.slot))
    }

    func slot(_ x: CGFloat) -> Double {
        guard let next = marks.firstIndex(where: { $0.x > x }) else { return Double(marks.last?.slot ?? 0) }
        guard next > 0 else { return Double(marks[0].slot) }
        let a = marks[next - 1], b = marks[next]
        return Double(a.slot) + Double(b.slot - a.slot) * Double((x - a.x) / (b.x - a.x))
    }
}

extension Meter {
    /// The time at a number of beats after the start of bar 1.
    func time(_ position: Double) -> Double {
        let at = min(max(position, 0), Double(beats.count - 1)), low = min(Int(at), beats.count - 2)
        return beats[low] + (beats[low + 1] - beats[low]) * (at - Double(low))
    }
}

/// The notes on staves above the stage. What sounds lights up, and a line shows the place.
struct ScoreStrip: View {
    let open: OpenPiece
    @ObservedObject var player = Player.shared
    @AppStorage(Prefs.german) private var german = false
    @AppStorage(Prefs.handColors) private var byHand = false
    /// The bar at which a part to repeat was begun with the mouse.
    @State private var anchor: Int?

    var body: some View {
        let score = Score.of(open)
        GeometryReader { geo in
            let width = geo.size.width.rounded(.down)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.playing)) { _ in
                let now = player.position
                Canvas { context, size in draw(context, size, score, now) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let page = score.page(at: player.position, width: width)
                    guard let layout = score.picture(page, width: width, german: german)?.1 else { return }
                    let slots = open.meter.per * 4, last = max(open.meter.bars - 1, 0)
                    func bar(_ x: CGFloat) -> Int { min(Int(layout.slot(x)) / slots, last) }
                    if player.practising, abs(drag.translation.width) > 8 {
                        let from = anchor ?? bar(drag.startLocation.x), to = bar(drag.location.x)
                        anchor = from
                        // Turning the page under the mouse would be confusing, so the place stays until the end.
                        pending = min(from, to)...max(from, to)
                    } else if anchor == nil, drag.translation == .zero {
                        player.seek(open.meter.time(layout.slot(drag.location.x) / 4))
                    }
                }
                .onEnded { _ in
                    if let pending { player.repeatBars(pending, of: open.meter) }
                    anchor = nil; pending = nil
                })
        }
        .frame(height: score.height)
        .background(Color(hex: 0x1F1729))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line))
        .help(player.practising ? "Click to play from there. Drag across bars to repeat them." : "Click to play from there")
        .accessibilityElement()
        .accessibilityLabel("Notes of this piece, \(open.meter.bars) bars")
    }

    @State private var pending: ClosedRange<Int>?

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ score: Score, _ now: Double) {
        let width = size.width.rounded(.down), page = score.page(at: now, width: width)
        guard let (image, layout) = score.picture(page, width: width, german: german) else { return }
        let slots = Double(open.meter.per * 4), top = layout.top - 10, tall = layout.bottom - layout.top + 20

        // The part that repeats.
        let part = pending.map { Double($0.lowerBound) * slots...Double($0.upperBound + 1) * slots }
            ?? player.loop.map { open.meter.position($0.lowerBound) * 4...open.meter.position($0.upperBound) * 4 }
        if let part, let first = layout.marks.first, let last = layout.marks.last, part.upperBound > Double(first.slot), part.lowerBound < Double(last.slot) {
            let a = layout.x(max(part.lowerBound, Double(first.slot)))! - 9, b = layout.x(min(part.upperBound, Double(last.slot)))! - (part.upperBound < Double(last.slot) ? 9 : 0)
            context.fill(Path(roundedRect: CGRect(x: a, y: top, width: max(b - a, 4), height: tall), cornerRadius: 6), with: .color(Palette.teal.opacity(0.16)))
            if part.lowerBound >= Double(first.slot) { context.fill(Path(CGRect(x: a, y: top, width: 2, height: tall)), with: .color(Palette.teal)) }
            if part.upperBound <= Double(last.slot) { context.fill(Path(CGRect(x: b - 2, y: top, width: 2, height: tall)), with: .color(Palette.teal)) }
        }
        if let x = layout.x(open.meter.position(now) * 4) {
            context.fill(Path(roundedRect: CGRect(x: x - 7, y: top, width: 14, height: tall), cornerRadius: 7), with: .color(Palette.accent.opacity(0.2)))
        }
        context.draw(Image(decorative: image, scale: 2), in: CGRect(x: 0, y: 0, width: width, height: score.height))
        for head in layout.heads {
            guard let played = score.sheet.played[head.strike], played.start <= now, now < played.end else { continue }
            let color = byHand ? (head.strike.left ? Palette.leftHand : Palette.rightHand) : Palette.accent, path = Path(head.path)
            context.fill(Path(ellipseIn: path.boundingRect.insetBy(dx: -3.5, dy: -3.5)), with: .color(color.opacity(0.35)))
            if head.hollow { context.stroke(path, with: .color(color), lineWidth: 2) } else { context.fill(path, with: .color(color)); context.stroke(path, with: .color(color), lineWidth: 1) }
        }
    }
}

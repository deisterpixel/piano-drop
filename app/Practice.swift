import SwiftUI

extension Player {
    func repeatBars(_ bars: ClosedRange<Int>, of meter: Meter) {
        let last = max(meter.bars - 1, 0), a = min(max(bars.lowerBound, 0), last), b = min(max(bars.upperBound, a), last)
        let start = max(meter.start(bar: a), 0), end = min(meter.start(bar: b + 1), duration)
        if end - start > 0.2 { loop = start...end }
    }

    /// The bars that repeat, counted from 0.
    func repeated(in meter: Meter) -> ClosedRange<Int>? {
        guard let loop else { return nil }
        let a = meter.bar(at: loop.lowerBound + 0.02), b = meter.bar(at: loop.upperBound - 0.02)
        return a...max(a, b)
    }
}

/// A small square button with a symbol.
struct StepButton: View {
    let image: String, help: String
    var size = 28.0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: image).font(.system(size: 11, weight: .bold)).frame(width: size, height: size)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.outline)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled).help(help).accessibilityLabel(help)
    }
}

/// Speed, and the bars to repeat.
struct PracticeBar: View {
    let open: OpenPiece
    @ObservedObject var player = Player.shared
    static let height = 48.0

    var body: some View {
        ViewThatFits(in: .horizontal) { row(roomy: true); row(roomy: false) }
            .lineLimit(1)
            .padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: Self.height)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0x1F1729)))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line))
    }

    private func row(roomy: Bool) -> some View {
        let percent = Int((player.speed * 100).rounded())
        return HStack(spacing: 8) {
            Image(systemName: "tortoise.fill").font(.system(size: 12)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            Slider(value: $player.speed, in: 0.5...1, step: 0.05) { Text("Speed") }.labelsHidden().tint(Palette.accent).frame(width: roomy ? 150 : 110)
                .accessibilityValue("\(percent) percent").help("Plays slower at the same pitch")
            Text("\(percent) %").font(.system(size: 13, weight: .bold)).monospacedDigit().frame(width: 46, alignment: .leading)
            if roomy { Text("about \(Int((open.meter.tempo * player.speed).rounded())) BPM").font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize() }
            Rectangle().fill(Palette.line).frame(width: 1, height: 24).padding(.horizontal, 6)
            Button { toggleRepeat() } label: { Label("Repeat", systemImage: "repeat") }
                .buttonStyle(PillButton(filled: player.loop != nil)).scaleEffect(0.88).keyboardShortcut("r", modifiers: [])
                .help("Repeat a few bars (R)").accessibilityAddTraits(player.loop != nil ? .isSelected : [])
            if let bars = player.repeated(in: open.meter) {
                stepper("From bar", bars.lowerBound) { set(bars.lowerBound + $0, bars.upperBound, moving: .start) }
                stepper("to", bars.upperBound) { set(bars.lowerBound, bars.upperBound + $0, moving: .end) }
                if roomy { Text(bars.count == 1 ? "1 bar" : "\(bars.count) bars").font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize() }
            } else if roomy {
                Text("Plays a few bars over and over").font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize()
            }
            Spacer(minLength: 0)
            Button { player.practising = false } label: { Image(systemName: "xmark") }.buttonStyle(IconButton()).scaleEffect(0.85)
                .help("Close, and play at full speed again").accessibilityLabel("Close practice")
        }
    }

    private enum Edge { case start, end }

    /// Moves one end of the part. The other one gives way rather than stopping it.
    private func set(_ a: Int, _ b: Int, moving: Edge) {
        let last = open.meter.bars - 1
        guard a >= 0, b >= 0, a <= last, b <= last else { return }
        player.repeatBars(moving == .start ? a...max(a, b) : min(a, b)...b, of: open.meter)
    }

    private func toggleRepeat() {
        guard player.loop == nil else { player.loop = nil; return }
        let bar = open.meter.bar(at: player.position)
        player.repeatBars(bar...bar + 3, of: open.meter)
    }

    private func stepper(_ title: String, _ bar: Int, move: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize()
            StepButton(image: "chevron.left", help: "One bar earlier") { move(-1) }
            Text("\(bar + 1)").font(.system(size: 14, weight: .bold)).monospacedDigit().frame(width: 28)
            StepButton(image: "chevron.right", help: "One bar later") { move(1) }
        }
    }
}

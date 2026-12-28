import SwiftUI

/// The whole recording with a handle at each end. What is outside of them goes when it is saved.
struct TrimStage: View {
    let open: OpenPiece
    @Binding var range: ClosedRange<Double>
    @ObservedObject var player = Player.shared
    @ObservedObject var library = Library.shared

    static let waveHeight = 84.0, height = waveHeight + 48
    /// The space at both sides for the handles.
    private static let edge = 16.0
    static let shortest = 1.0

    private var whole: Double { max(open.piece.duration, 0.1) }
    /// The notes that would be lost.
    private var lost: Int { open.midi.notes.count { $0.start < range.lowerBound - 0.0005 || $0.start >= range.upperBound } }
    private var changed: Bool { range.lowerBound > 0.001 || range.upperBound < whole - 0.001 }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let scale = (geo.size.width - 2 * Self.edge) / whole
                ZStack(alignment: .topLeading) {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.playing)) { _ in
                        let now = player.position
                        Canvas { draw($0, $1, scale, now) }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek(($0.location.x - Self.edge) / scale) })
                    handle("Start", range.lowerBound, scale) { move(start: $0) }
                    handle("End", range.upperBound, scale) { move(end: $0) }
                }
                .coordinateSpace(.named("trim"))
            }
            .frame(height: Self.waveHeight)
            controls.padding(.horizontal, 12).frame(height: 48)
        }
        .background(Color(hex: 0x1F1729))
    }

    private var controls: some View {
        HStack(spacing: 8) {
            time("Start", range.lowerBound) { move(start: range.lowerBound + $0) }
            time("End", range.upperBound) { move(end: range.upperBound + $0) }
            Group {
                if lost > 0 { Text("\(noteCount(lost)) will be cut").foregroundStyle(Palette.peach) }
                else { Text("Keeps \(exact(range.upperBound - range.lowerBound))").foregroundStyle(Palette.muted) }
            }
            .font(.system(size: 12, weight: .semibold)).padding(.leading, 4)
            Spacer(minLength: 0)
            Button { range = Self.music(open) } label: { Label("Find Silence", systemImage: "wand.and.stars") }.buttonStyle(PillButton(filled: false)).fixedSize()
                .help("Puts the handles just before the first and after the last note")
            Button("Cancel") { library.trimming = nil }.buttonStyle(PillButton(filled: false)).fixedSize().keyboardShortcut(.cancelAction)
            Button(library.saving ? "Saving…" : "Save") { library.trim(to: range) }.buttonStyle(PillButton()).fixedSize()
                .disabled(!changed || library.saving).opacity(changed && !library.saving ? 1 : 0.45)
                .help(open.piece.live ? "Cuts the recording and the MIDI file. The old files go to the Trash." : "Cuts the piece. Your audio file stays as it is.")
        }
        .lineLimit(1)
    }

    /// From just before the first note until the last one has rung out, as when a recording is converted.
    static func music(_ open: OpenPiece) -> ClosedRange<Double> {
        let whole = max(open.piece.duration, 0.1), first = open.midi.notes.first?.start ?? 0, last = open.midi.end
        let start = max(first - 0.3, 0)
        return start...max(min(last + 2.5, whole), start)
    }

    private func move(start: Double) {
        let start = min(max(start, 0), range.upperBound - Self.shortest)
        guard start >= 0 else { return }
        range = start...range.upperBound
        player.seek(start)
    }

    private func move(end: Double) {
        let end = max(min(end, whole), range.lowerBound + Self.shortest)
        guard end <= whole else { return }
        range = range.lowerBound...end
    }

    private func exact(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    private func time(_ title: String, _ seconds: Double, move: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(Palette.muted)
            StepButton(image: "chevron.left", help: "\(title) a tenth of a second earlier", size: 24) { move(-0.1) }
            Text(exact(seconds)).font(.system(size: 13, weight: .bold)).monospacedDigit().frame(width: 54)
            StepButton(image: "chevron.right", help: "\(title) a tenth of a second later", size: 24) { move(0.1) }
        }
        .fixedSize()
    }

    private func handle(_ title: String, _ time: Double, _ scale: Double, move: @escaping (Double) -> Void) -> some View {
        let start = title == "Start"
        return Image(systemName: start ? "chevron.compact.left" : "chevron.compact.right").font(.system(size: 15, weight: .black)).foregroundStyle(Palette.background)
            .frame(width: 13, height: Self.waveHeight - 8)
            .background(UnevenRoundedRectangle(topLeadingRadius: start ? 6 : 0, bottomLeadingRadius: start ? 6 : 0, bottomTrailingRadius: start ? 0 : 6, topTrailingRadius: start ? 0 : 6).fill(Palette.accent))
            .frame(width: 25).contentShape(Rectangle())
            .pointer(.resizeLeftRight)
            // The handle is outside of what stays.
            .position(x: Self.edge + time * scale + (start ? -6.5 : 6.5), y: Self.waveHeight / 2)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("trim"))
                .onChanged { move(($0.location.x - Self.edge) / scale) })
            .accessibilityElement().accessibilityLabel(title).accessibilityValue(exact(time))
            .accessibilityAdjustableAction { move(time + ($0 == .increment ? 0.1 : -0.1)) }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ scale: Double, _ now: Double) {
        let from = Self.edge + range.lowerBound * scale, to = Self.edge + range.upperBound * scale
        let kept = CGRect(x: from, y: 4, width: to - from, height: size.height - 8)
        context.fill(Path(kept), with: .color(Color(hex: 0x3A2C54)))
        if !open.wave.isEmpty {
            // One peak per point, however long the recording is.
            let count = Int(size.width - 2 * Self.edge), each = whole * OpenPiece.waveRate / Double(max(count, 1))
            let peaks = (0..<max(count, 0)).map { i -> (Float, Float) in
                let a = Int(Double(i) * each), b = min(max(Int(Double(i + 1) * each), a + 1), open.wave.count)
                return a < b ? open.wave[a..<b].reduce((0, 0)) { (min($0.0, $1.0), max($0.1, $1.1)) } : (0, 0)
            }
            context.drawWave(peaks, middle: size.height / 2, height: size.height / 2 - 10) { Self.edge + Double($0) }
        }
        for area in [CGRect(x: 0, y: 0, width: from, height: size.height), CGRect(x: to, y: 0, width: max(size.width - to, 0), height: size.height)] {
            context.fill(Path(area), with: .color(Color(hex: 0x1F1729).opacity(0.72)))
        }
        for y in [4, size.height - 6] { context.fill(Path(CGRect(x: from, y: y, width: to - from, height: 2)), with: .color(Palette.accent)) }
        context.fill(Path(CGRect(x: Self.edge + now * scale - 1, y: 0, width: 2, height: size.height)), with: .color(Palette.text))
    }
}

/// Opens the handles for trimming.
struct TrimButton: View {
    let piece: Piece

    var body: some View {
        Button { Library.shared.trimming = 0...max(piece.duration, 0.1) } label: {
            Label("Trim", systemImage: "scissors").font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 9).frame(height: 22)
                .background(Capsule().fill(Palette.panel)).overlay(Capsule().strokeBorder(Palette.outline)).contentShape(Capsule())
        }
        .buttonStyle(.plain).help("Cut off the beginning or the end")
    }
}

/// Shows another pointer over a view, and gives it back when the view goes.
private struct PointerShape: ViewModifier {
    let cursor: NSCursor
    @State private var inside = false

    func body(content: Content) -> some View {
        content
            .onHover { over in
                guard over != inside else { return }
                inside = over
                if over { cursor.push() } else { NSCursor.pop() }
            }
            .onDisappear { if inside { NSCursor.pop() } }
    }
}

extension View {
    func pointer(_ cursor: NSCursor) -> some View { modifier(PointerShape(cursor: cursor)) }
}

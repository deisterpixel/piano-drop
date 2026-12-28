import SwiftUI

/// The chord of one moment, and what comes after it.
struct ChordMoment {
    var chord: Chord?
    /// Not set as long as the key is open.
    var key: MusicalKey?
    /// Whether the chord sounds. Between two chords the last one stays, only fainter.
    var sounding = true
    /// The next chord, how long until then, and how much of the way is done. Unknown while listening.
    var next: (chord: Chord, wait: String, done: Double)?
    var live = false

    /// The key to spell the names in.
    var spelling: MusicalKey { key ?? MusicalKey(tonic: 0, minor: false) }

    init() {}

    init(_ open: OpenPiece, at time: Double) {
        key = open.analysis.key
        let chords = open.analysis.chords, last = chords.last { $0.start <= time }
        chord = last?.chord
        sounding = last.map { time < $0.end } ?? false
        guard let coming = chords.first(where: { $0.start > time && $0.chord != last?.chord }) else { return }
        let from = last?.start ?? 0, beats = open.meter.position(coming.start) - open.meter.position(time), per = open.meter.per
        let count = max(Int((beats - 0.001).rounded(.up)), 1)
        let wait = count == 1 ? "in 1 beat" : count <= 2 * per ? "in \(count) beats" : "in \(Int((beats / Double(per)).rounded())) bars"
        next = (coming.chord, wait, min(max((time - from) / max(coming.start - from, 0.01), 0), 1))
    }

    @MainActor init(_ harmony: LiveHarmony, at time: Double) {
        live = true
        key = harmony.settled ? harmony.key : nil
        chord = harmony.chord(at: time)
    }

    func name(german: Bool) -> String { chord?.name(in: spelling, german: german) ?? "–" }
}

/// A chord as a simple position for both hands on two octaves, with a name on every key.
struct ChordKeys: View {
    let chord: Chord?
    let key: MusicalKey
    @AppStorage(Prefs.german) private var german = false

    var body: some View {
        Canvas { context, size in
            let keys = Keyboard(48, 71), names = chord?.handNames(in: key, german: german), white = size.width / 14
            var lit: [Int: Color] = [:]
            if let names {
                for note in names.right { lit[note.0] = ChordSheet.right }
                lit[names.left.0] = ChordSheet.left
            }
            keys.draw(in: context, CGRect(origin: .zero, size: size), lit: lit)
            guard let names else { return }
            for (pitch, name) in [names.left] + names.right {
                let place = keys.note(pitch, width: size.width), large = Keyboard.isWhite(pitch)
                let font = large ? min(max(white * 0.42, 9), 22) : min(max(white * 0.32, 7), 16)
                context.draw(Text(name).font(.system(size: font, weight: .heavy)).foregroundStyle(Palette.background),
                             at: CGPoint(x: place.x + place.width / 2, y: large ? size.height - font * 1.1 : size.height * 0.6 - font * 1.1))
            }
        }
        .accessibilityHidden(true)
    }
}

/// How far it is to the next chord.
private struct Approach: View {
    let done: Double
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Palette.line).overlay(alignment: .leading) { Capsule().fill(Palette.accent).frame(width: geo.size.width * done) }
        }
        .frame(height: 6).clipShape(Capsule()).accessibilityHidden(true)
    }
}

/// The chord of the moment, large, above the notes and clear of the keyboard.
struct ChordBand: View {
    let moment: ChordMoment
    @AppStorage(Prefs.german) private var german = false
    @AppStorage(Prefs.largeChord) private var large = false
    static let height = 196.0

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 0) {
                    label("CHORD NOW")
                    Text(moment.name(german: german)).font(.system(size: 72, weight: .heavy)).tracking(-1)
                        .minimumScaleFactor(0.3).opacity(moment.sounding ? 1 : 0.45)
                        .frame(maxHeight: .infinity)
                    Text(place).font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.muted)
                }
                .frame(width: min(max(geo.size.width * 0.24, 200), 300), alignment: .leading)
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 8) {
                    ChordKeys(chord: moment.chord, key: moment.spelling).clipShape(RoundedRectangle(cornerRadius: 8)).opacity(moment.sounding ? 1 : 0.6)
                    hands
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Button { large = false; ChordWindow.shared.show() } label: { Label("Detach", systemImage: "macwindow.on.rectangle") }
                            .buttonStyle(PillButton(filled: false)).fixedSize().help("Show it in a window of its own")
                        Button { large = false } label: { Image(systemName: "xmark") }
                            .buttonStyle(IconButton()).help("Close the large chord").accessibilityLabel("Close the large chord")
                    }
                    Spacer(minLength: 0)
                    if let next = moment.next {
                        label("NEXT, " + next.wait).monospacedDigit()
                        Text(next.chord.name(in: moment.spelling, german: german)).font(.system(size: 34, weight: .heavy)).minimumScaleFactor(0.5)
                        Approach(done: next.done)
                    }
                }
                .frame(width: 184)
            }
            .lineLimit(1)
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .frame(height: Self.height).background(Color(hex: 0x1F1729))
    }

    private var place: String {
        guard let key = moment.key else { return moment.live ? "Listening for the key…" : " " }
        return (moment.chord.map { $0.roman(in: key) + " in " } ?? "") + key.name(german: german)
    }

    private var hands: some View {
        let names = moment.chord?.handNames(in: moment.spelling, german: german)
        return HStack(spacing: 20) {
            hand(ChordSheet.left, "Left hand", names?.left.1)
            hand(ChordSheet.right, "Right hand", names?.right.map(\.1).joined(separator: "  "))
        }
    }

    private func hand(_ color: Color, _ title: String, _ notes: String?) -> some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2.5).fill(color).frame(width: 10, height: 10)
            Text(notes ?? "–").font(.system(size: 14, weight: .bold))
        }
        .accessibilityElement(children: .combine).accessibilityLabel(title + " " + (notes ?? "nothing"))
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(Palette.muted)
    }
}

/// Turns the large chord on the stage on and off.
struct LargeChordButton: View {
    var words = true
    @AppStorage(Prefs.largeChord) private var large = false

    var body: some View {
        Button { large.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "pianokeys").font(.system(size: 11, weight: .bold))
                if words { Text("Large Chord") }
            }
            .font(.system(size: 12, weight: .bold)).fixedSize()
            .foregroundStyle(large ? Palette.background : Palette.text)
            .padding(.horizontal, 12).frame(height: 32)
            .background(Capsule().fill(large ? Palette.accent : Palette.panel))
            .overlay(Capsule().strokeBorder(large ? .clear : Palette.line)).contentShape(Capsule())
        }
        .buttonStyle(.plain).help(large ? "Close the large chord" : "Show the chord of the moment large")
        .accessibilityLabel("Large chord").accessibilityAddTraits(large ? .isSelected : [])
    }
}

/// The small window with nothing but the chord of the moment. It leaves the keyboard to the main
/// window, so the space bar still plays and pauses there.
@MainActor final class ChordWindow: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = ChordWindow()
    @Published private(set) var shown = false
    private(set) var panel: NSPanel?
    static let size = NSSize(width: 400, height: 336)

    func toggle() { shown ? panel?.close() : show() }

    func show() {
        let panel = panel ?? make()
        self.panel = panel
        pin(UserDefaults.standard.bool(forKey: Prefs.chordOnTop))
        panel.orderFront(nil)
        shown = true
    }

    func close() { panel?.close() }

    /// In front of other apps, on every desktop, or an ordinary window.
    func pin(_ on: Bool) {
        panel?.level = on ? .floating : .normal
        panel?.collectionBehavior = on ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenAuxiliary]
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Chord Now"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = NSColor(Palette.background)
        let host = NSHostingView(rootView: ChordWindowView())
        host.sizingOptions = []
        panel.contentView = host
        panel.contentAspectRatio = Self.size
        panel.contentMinSize = NSSize(width: 280, height: 280 * Self.size.height / Self.size.width)
        panel.contentMaxSize = NSSize(width: 1000, height: 1000 * Self.size.height / Self.size.width)
        panel.delegate = self
        // Where it was last time, or at the top right.
        if !panel.setFrameUsingName("ChordNow"), let screen = (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 24, y: screen.maxY - panel.frame.height - 24))
        }
        panel.setFrameAutosaveName("ChordNow")
        return panel
    }

    func windowWillClose(_ notification: Notification) { shown = false }
}

struct ChordWindowView: View {
    @ObservedObject var library = Library.shared
    @ObservedObject var recorder = LiveRecorder.shared
    @ObservedObject var player = Player.shared
    @AppStorage(Prefs.chordOnTop) private var onTop = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !player.playing && !recorder.live)) { _ in
            ChordCard(moment: moment)
        }
        .overlay(alignment: .topTrailing) {
            Button { onTop.toggle(); ChordWindow.shared.pin(onTop) } label: {
                Label("On Top", systemImage: onTop ? "pin.fill" : "pin").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(onTop ? Palette.background : Palette.text)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(onTop ? Palette.accent : .clear))
                    .overlay(Capsule().strokeBorder(onTop ? .clear : Palette.outline)).contentShape(Capsule())
            }
            .buttonStyle(.plain).padding(8).help("Keep this window in front of other apps").accessibilityAddTraits(onTop ? .isSelected : [])
        }
        .foregroundStyle(Palette.text).background(Palette.background)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    private var moment: ChordMoment {
        if recorder.live { return ChordMoment(recorder.harmony, at: recorder.meter.snapshot().time) }
        return library.open.map { ChordMoment($0, at: player.position) } ?? ChordMoment()
    }
}

/// What the chord window shows. Everything grows with its width.
struct ChordCard: View {
    let moment: ChordMoment
    @AppStorage(Prefs.german) private var german = false

    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / 400
            VStack(alignment: .leading, spacing: 12 * unit) {
                HStack(alignment: .lastTextBaseline, spacing: 12 * unit) {
                    Text(moment.name(german: german)).font(.system(size: 68 * unit, weight: .heavy)).tracking(-unit).minimumScaleFactor(0.3)
                    Spacer(minLength: 0)
                    if let chord = moment.chord, let key = moment.key {
                        Text(chord.roman(in: key)).font(.system(size: 20 * unit, weight: .bold)).foregroundStyle(Palette.muted).fixedSize()
                    }
                }
                .frame(height: 78 * unit)
                .opacity(moment.sounding ? 1 : 0.45)
                .accessibilityElement(children: .combine)
                ChordKeys(chord: moment.chord, key: moment.spelling)
                    .clipShape(RoundedRectangle(cornerRadius: 8 * unit)).opacity(moment.sounding ? 1 : 0.6)
                HStack(spacing: 10 * unit) { footer(unit) }
                    .font(.system(size: 13 * unit)).foregroundStyle(Palette.muted).frame(height: 26 * unit)
            }
            .lineLimit(1)
            .padding(.horizontal, 18 * unit).padding(.bottom, 16 * unit).padding(.top, 40)
        }
        .overlay(alignment: .top) {
            Text("CHORD NOW").font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(Palette.muted).frame(height: 40).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func footer(_ unit: Double) -> some View {
        if let next = moment.next {
            Text("Next")
            Text(next.chord.name(in: moment.spelling, german: german)).font(.system(size: 21 * unit, weight: .heavy)).foregroundStyle(Palette.text).fixedSize()
            Approach(done: next.done)
            Text(next.wait).monospacedDigit().fixedSize()
        } else if moment.live {
            Text(moment.key.map { "Key so far: " + $0.name(german: german) } ?? "Listening for the key…")
        } else if let key = moment.key {
            Text(key.name(german: german) + (moment.chord == nil ? "" : ", last chord"))
        } else { Text("Open a piece or listen to see its chords.") }
        if moment.next == nil { Spacer(minLength: 0) }
    }
}

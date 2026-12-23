import SwiftUI
import UniformTypeIdentifiers

func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

struct IconButton: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
            .frame(width: 36, height: 36)
            .background(Circle().fill(active ? Palette.divider : .clear))
            .overlay(Circle().strokeBorder(Palette.outline))
            .contentShape(Circle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Two or more choices in one capsule.
struct Choice<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    let selection: Value
    var height: CGFloat = 30
    /// A symbol in front of an option's title.
    var icons: [Value: String] = [:]
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { choose(option.value) } label: {
                    HStack(spacing: 5) {
                        if let icon = icons[option.value] { Image(systemName: icon).accessibilityHidden(true) }
                        Text(option.title)
                    }
                    .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(on ? Palette.background : Palette.text)
                        .padding(.horizontal, 11).frame(height: height)
                        .background(Capsule().fill(on ? Palette.accent : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Palette.panel))
        .overlay(Capsule().strokeBorder(Palette.line))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Play button, time, the chords as a scrubber, and what to listen to.
struct Transport: View {
    let open: OpenPiece
    /// Whether the bars are shown large in place of the falling notes.
    var arrangement: Binding<Bool> = .constant(false)
    @ObservedObject var player = Player.shared
    @AppStorage(Prefs.german) private var german = false

    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18)).foregroundStyle(Palette.background)
                    .frame(width: 44, height: 44).background(Circle().fill(Palette.accent)).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(player.playing ? "Pause" : "Play")
            .help("Space bar")
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !player.playing)) { _ in
                let now = player.position
                HStack(spacing: 12) {
                    (Text(clock(now)).fontWeight(.bold) + Text(" / \(clock(open.piece.duration))").foregroundColor(Palette.muted))
                        .font(.system(size: 13)).monospacedDigit().frame(width: 84, alignment: .leading)
                    scrubber(now)
                }
            }
            Button { arrangement.wrappedValue.toggle() } label: { Label("Arrangement", systemImage: "square.grid.2x2") }
                .buttonStyle(PillButton(filled: arrangement.wrappedValue))
                .help(arrangement.wrappedValue ? "Back to the falling notes" : "Show all chords large, bar by bar")
                .accessibilityAddTraits(arrangement.wrappedValue ? .isSelected : [])
            Button { Library.shared.exporting = true } label: { Label("Lead Sheet", systemImage: "square.and.arrow.up") }
                .buttonStyle(PillButton(filled: false))
                .help("Save the notes and chords as a PDF")
                .accessibilityLabel("Export Lead Sheet")
            Choice(label: "Sound", options: [(Player.Sound.recording, "Recording"), (.midi, "MIDI")], selection: player.sound,
                   icons: [.recording: "speaker.wave.2", .midi: "pianokeys"]) { player.use($0) }
                .help(player.hasRecording ? "Listen to the recording or to the MIDI file" : "The recording is no longer there")
        }
        .frame(height: 48)
    }

    private func scrubber(_ now: Double) -> some View {
        GeometryReader { geo in
            Canvas { context, size in
                let scale = size.width / max(open.piece.duration, 0.1), bar = CGRect(x: 0, y: 4, width: size.width, height: size.height - 8)
                var inner = context
                inner.clip(to: Path(roundedRect: bar, cornerRadius: 8))
                inner.fill(Path(bar), with: .color(Palette.panel))
                for span in open.analysis.chords {
                    let part = CGRect(x: span.start * scale, y: bar.minY, width: max((span.end - span.start) * scale - 1.5, 1), height: bar.height)
                    inner.fill(Path(part), with: .color(Color(hex: 0x3A2C54)))
                    let name = inner.resolve(Text(span.chord.name(in: open.analysis.key, german: german)).font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.muted))
                    if name.measure(in: size).width + 8 < part.width { inner.draw(name, at: CGPoint(x: part.minX + 5, y: part.midY), anchor: .leading) }
                }
                inner.fill(Path(CGRect(x: 0, y: bar.minY, width: now * scale, height: bar.height)), with: .color(Palette.accent.opacity(0.35)))
                let head = CGRect(x: min(max(now * scale - 1.5, 0), size.width - 3), y: 0, width: 3, height: size.height)
                context.fill(Path(roundedRect: head.insetBy(dx: -2, dy: 0), cornerRadius: 3), with: .color(Palette.background))
                context.fill(Path(roundedRect: head, cornerRadius: 1.5), with: .color(Palette.text))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek($0.location.x / geo.size.width * open.piece.duration) })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(clock(now))
        .accessibilityAdjustableAction { player.seek(player.position + ($0 == .increment ? 5 : -5)) }
    }
}

/// Every chord with a way to play it.
struct ChordSheet: View {
    let title: String
    let summary: [(chord: Chord, count: Int)]
    let key: MusicalKey
    @Binding var expanded: Bool
    /// The chord shown large on the stage.
    @Binding var enlarged: Chord?
    /// Whether the chord of the moment changes, and scrolls into view if it should.
    let moving: Bool
    var follows = false
    let current: () -> Chord?
    @AppStorage(Prefs.german) private var german = false
    static let cardsHeight = 142.0

    var body: some View {
        VStack(spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text(title).font(.system(size: 11, weight: .bold)).tracking(1.1)
                    Text(summary.isEmpty ? (follows ? "None yet" : "None found") : summary.count == 1 ? "1 chord" : "\(summary.count) chords")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    Spacer(minLength: 0)
                    if expanded { hand(Self.left, "Left hand"); hand(Self.right, "Right hand") }
                }
                .lineLimit(1)
                .padding(.horizontal, 16).frame(height: 42).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                TimelineView(.animation(minimumInterval: 1 / 10, paused: !moving)) { _ in
                    let current = current()
                    let cards = HStack(spacing: 10) {
                        ForEach(summary, id: \.chord) { item in card(item.chord, item.count, current: item.chord == current) }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                    if renderingArt { Color.clear.overlay(alignment: .topLeading) { cards.fixedSize() }.clipped() }
                    else {
                        ScrollViewReader { scroll in
                            ScrollView(.horizontal) { cards }.scrollIndicators(.automatic)
                                .onChange(of: current) { if follows, let current { withAnimation { scroll.scrollTo(current) } } }
                        }
                    }
                }
                .frame(height: Self.cardsHeight, alignment: .top)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0x1F1729)))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line))
    }

    static let left = Color(hex: 0xB9A6EC), right = Color(hex: 0x8B70D6)

    private func hand(_ color: Color, _ name: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(name).font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
    }

    private func card(_ chord: Chord, _ count: Int, current: Bool) -> some View {
        let names = chord.handNames(in: key, german: german), large = chord == enlarged
        let bass = names.left.1, tones = names.right.map(\.1).joined(separator: " ")
        return Button { enlarged = large ? nil : chord } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(chord.name(in: key, german: german)).font(.system(size: 17, weight: .heavy))
                    Text(chord.roman(in: key)).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.muted)
                    Spacer(minLength: 0)
                    Text("\(count)×").font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                Canvas { context, size in
                    let keys = Keyboard(48, 71)
                    var lit = Dictionary(uniqueKeysWithValues: names.right.map { ($0.0, Self.right) })
                    lit[names.left.0] = Self.left
                    keys.draw(in: context, CGRect(origin: .zero, size: size), lit: lit)
                    // Black keys are too narrow for a name; the line below has them all.
                    for (pitch, name) in [names.left] + names.right where Keyboard.isWhite(pitch) {
                        let place = keys.note(pitch, width: size.width)
                        context.draw(Text(name).font(.system(size: 8.5, weight: .heavy)).foregroundStyle(Palette.background),
                                     at: CGPoint(x: place.x + place.width / 2, y: size.height * 0.85))
                    }
                }
                .frame(height: 52).clipShape(RoundedRectangle(cornerRadius: 4))
                Text("LH \(bass)  ·  RH \(tones)").font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            .lineLimit(1)
            .padding(10).frame(width: 196)
            .background(RoundedRectangle(cornerRadius: 12).fill(large ? Palette.line : Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(current ? Palette.accent : Palette.line, lineWidth: current ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(chord.name(in: key, german: german)), \(count) times, left hand \(bass), right hand \(tones)")
        .help(large ? "Close the large view" : "Show it large")
    }
}

/// Recorded and imported pieces, newest first.
struct Sidebar: View {
    @ObservedObject var library = Library.shared
    @AppStorage(Prefs.german) private var german = false
    static let width = 270.0

    var body: some View {
        let pieces = library.available
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("LIBRARY").font(.system(size: 11, weight: .bold)).tracking(1.1)
                Spacer()
                Text(pieces.count == 1 ? "1 piece" : "\(pieces.count) pieces").font(.system(size: 12))
            }
            .foregroundStyle(Palette.muted).padding(.horizontal, 4)
            if pieces.isEmpty {
                Text("Pieces you convert or record show up here.").font(.system(size: 13)).foregroundStyle(Palette.muted).padding(.horizontal, 4)
            }
            ScrollView { LazyVStack(spacing: 4) { ForEach(pieces) { row($0) } } }
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 16)
        .frame(width: Self.width)
        .background(Color(hex: 0x1D1628))
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.divider).frame(width: 1) }
    }

    private func row(_ piece: Piece) -> some View {
        let current = library.open?.piece.id == piece.id, tint = piece.live ? Palette.accent : Palette.teal
        return Button { library.select(piece) } label: {
            HStack(spacing: 10) {
                Image(systemName: piece.live ? "waveform" : "music.note").font(.system(size: 14, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 32, height: 32).background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.18)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(piece.name).font(.system(size: 13, weight: .bold)).truncationMode(.middle)
                    Text("\(clock(piece.duration)) · \(noteCount(piece.notes)) · \(piece.live ? "Live" : "File")")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
                Text(piece.key.short(german: german)).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line))
            }
            .lineLimit(1)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(current ? Palette.divider : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(current ? Palette.outline : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
        .help(piece.name)
        .contextMenu { PieceActions(piece: piece) }
    }
}

/// The menu of a piece, in the sidebar and behind the three dots.
struct PieceActions: View {
    let piece: Piece

    var body: some View {
        Group {
            Button { Library.shared.renaming = piece } label: { Label("Rename…", systemImage: "pencil") }
            Button { exportFile(piece.midiURL) } label: { Label("Save MIDI File…", systemImage: "square.and.arrow.down") }
            Button { exportFile(piece.audioURL) } label: { Label("Save Recording…", systemImage: "waveform") }
                .disabled(!FileManager.default.fileExists(atPath: piece.audio))
            Button { NSWorkspace.shared.activateFileViewerSelecting([piece.midiURL]) } label: { Label("Show in Finder", systemImage: "folder") }
            if Library.shared.open?.piece.id == piece.id {
                Button { Library.shared.exporting = true } label: { Label("Export Lead Sheet…", systemImage: "square.and.arrow.up") }
            }
            if let app = NSWorkspace.shared.urlForApplication(toOpen: piece.midiURL) {
                Button { NSWorkspace.shared.open(piece.midiURL) } label: {
                    Label { Text("Open MIDI in \(app.deletingPathExtension().lastPathComponent)") } icon: { Image(nsImage: icon(app)) }
                }
            }
            Button { Converter.shared.convertAgain(piece) } label: { Label("Convert Again", systemImage: "arrow.clockwise") }
                .disabled(!FileManager.default.fileExists(atPath: piece.audio))
            Divider()
            Button(role: .destructive) { Library.shared.deleting = piece } label: { Label("Delete…", systemImage: "trash") }
        }
        .labelStyle(.titleAndIcon)
    }

    private func icon(_ app: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}

/// Asks where to save a copy of one of the library's files.
@MainActor func exportFile(_ file: URL) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = file.lastPathComponent
    if let type = UTType(filenameExtension: file.pathExtension) { panel.allowedContentTypes = [type] }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { try Data(contentsOf: file, options: .mappedIfSafe).write(to: url, options: .atomic) }
    catch { Library.shared.problem = "“\(file.lastPathComponent)” could not be saved: \(error.localizedDescription)" }
}

/// Asks for a new name, and before deleting.
struct PieceQuestions: ViewModifier {
    @ObservedObject var library = Library.shared
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: library.renaming) { _, piece in if let piece { name = piece.name } }
            .alert("Rename Piece", isPresented: shown(\.renaming), presenting: library.renaming) { piece in
                TextField("Name", text: $name)
                Button("Rename") { library.rename(piece, to: name) }
                Button("Cancel", role: .cancel) {}
            } message: { piece in
                Text(library.ownsRecording(piece) ? "The recording and the MIDI file get this name." : "The MIDI file gets this name. The recording keeps its own, another piece uses it too.")
            }
            .alert("Delete “\(library.deleting?.name ?? "")”?", isPresented: shown(\.deleting), presenting: library.deleting) { piece in
                Button("Move to Trash", role: .destructive) { library.delete(piece) }
                Button("Cancel", role: .cancel) {}
            } message: { piece in
                Text(library.ownsRecording(piece) ? "The MIDI file and the app’s copy of the recording move to the Trash. Files you imported stay where they are." : "The MIDI file moves to the Trash. The recording stays, another piece uses it too.")
            }
    }

    private func shown(_ path: ReferenceWritableKeyPath<Library, Piece?>) -> Binding<Bool> {
        Binding(get: { library[keyPath: path] != nil }, set: { if !$0 { library[keyPath: path] = nil } })
    }
}

/// One chord as large as the stage, for reading it at the piano.
struct ChordDetail: View {
    @Binding var chord: Chord?
    let all: [(chord: Chord, count: Int)]
    let key: MusicalKey
    /// Goes to the next place where the chord is played, if there is one to go to.
    var goTo: ((Chord) -> Void)?
    /// Whether the music is running, and when the chord of the moment began.
    let moving: Bool
    let current: () -> (chord: Chord, start: Double)?
    @AppStorage(Prefs.german) private var german = false

    var body: some View {
        ZStack { detail }
            .task(id: moving) {
                // While the music runs, every new chord takes the place of the one shown. One
                // picked by hand stays until then.
                guard moving else { return }
                var last: Double?
                while !Task.isCancelled {
                    if let now = current(), now.start != last {
                        last = now.start
                        if chord != nil, chord != now.chord { chord = now.chord }
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
    }

    private func step(_ by: Int) {
        guard !all.isEmpty else { return }
        let index = all.firstIndex { $0.chord == chord } ?? (by > 0 ? -1 : 0)
        chord = all[(index + by + all.count) % all.count].chord
    }

    @ViewBuilder private var detail: some View {
        if let chord {
            let names = chord.handNames(in: key, german: german)
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(chord.name(in: key, german: german)).font(.system(size: 40, weight: .heavy))
                        Text(chord.roman(in: key)).font(.system(size: 18, weight: .bold)).foregroundStyle(Palette.muted)
                        if let count = all.first(where: { $0.chord == chord })?.count {
                            Text("\(count)×").font(.system(size: 14)).foregroundStyle(Palette.muted)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    if let goTo {
                        Button("Go to Chord") { goTo(chord) }.buttonStyle(PillButton(filled: false))
                            .help("Go to the next place where it is played")
                    }
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(IconButton()).keyboardShortcut(.leftArrow, modifiers: []).accessibilityLabel("Previous chord")
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(IconButton()).keyboardShortcut(.rightArrow, modifiers: []).accessibilityLabel("Next chord")
                    Button { self.chord = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButton()).keyboardShortcut(.cancelAction).accessibilityLabel("Close")
                }
                Canvas { context, size in
                    let keys = Keyboard(48, 71)
                    var lit = Dictionary(uniqueKeysWithValues: names.right.map { ($0.0, ChordSheet.right) })
                    lit[names.left.0] = ChordSheet.left
                    keys.draw(in: context, CGRect(origin: .zero, size: size), lit: lit)
                    for (pitch, name) in [names.left] + names.right {
                        let place = keys.note(pitch, width: size.width), white = Keyboard.isWhite(pitch)
                        context.draw(Text(name).font(.system(size: white ? 20 : 15, weight: .heavy)).foregroundStyle(Palette.background),
                                     at: CGPoint(x: place.x + place.width / 2, y: white ? size.height - 22 : size.height * 0.6 - 18))
                    }
                }
                .frame(maxHeight: 320).clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
                HStack(spacing: 24) {
                    hand(ChordSheet.left, "Left hand", names.left.1)
                    hand(ChordSheet.right, "Right hand", names.right.map(\.1).joined(separator: "  "))
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.panel)
        }
    }

    private func hand(_ color: Color, _ title: String, _ notes: String) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 13, height: 13)
            Text(title).foregroundStyle(Palette.muted)
            Text(notes).fontWeight(.heavy)
        }
        .font(.system(size: 16)).lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// The chords of the open piece, below the stage and large on it.
struct PieceChords: View {
    let open: OpenPiece
    @Binding var expanded: Bool
    @Binding var enlarged: Chord?
    @ObservedObject var player = Player.shared

    var body: some View {
        ChordSheet(title: "CHORDS IN THIS PIECE", summary: open.analysis.summary, key: open.analysis.key,
                   expanded: $expanded, enlarged: $enlarged, moving: player.playing) { open.analysis.chord(at: player.position)?.chord }
    }
}

struct PieceChordDetail: View {
    let open: OpenPiece
    @Binding var chord: Chord?
    @ObservedObject var player = Player.shared

    var body: some View {
        ChordDetail(chord: $chord, all: open.analysis.summary, key: open.analysis.key, goTo: open.goToNext, moving: player.playing) {
            open.analysis.chord(at: player.position).map { ($0.chord, $0.start) }
        }
    }
}

/// The same for what is being heard.
struct LiveChords: View {
    @ObservedObject var harmony: LiveHarmony
    let meter: LiveMeter
    @Binding var expanded: Bool
    @Binding var enlarged: Chord?

    var body: some View {
        ChordSheet(title: "CHORDS SO FAR", summary: harmony.summary, key: harmony.key, expanded: $expanded, enlarged: $enlarged,
                   moving: true, follows: true) { harmony.chord(at: meter.snapshot().time) }
    }
}

struct LiveChordDetail: View {
    @ObservedObject var harmony: LiveHarmony
    let meter: LiveMeter
    @Binding var chord: Chord?

    var body: some View {
        ChordDetail(chord: $chord, all: harmony.summary, key: harmony.key, moving: true) {
            harmony.span(at: meter.snapshot().time).map { ($0.chord, $0.start) }
        }
    }
}

extension OpenPiece {
    @MainActor func goToNext(_ chord: Chord) {
        let starts = analysis.chords.filter { $0.chord == chord }.map(\.start)
        if let next = starts.first(where: { $0 > Player.shared.position + 0.05 }) ?? starts.first { Player.shared.seek(next) }
    }
}

extension Chord {
    /// The keys of the simple position with their names, the right hand from low to high.
    func handNames(in key: MusicalKey, german: Bool) -> (left: (Int, String), right: [(Int, String)]) {
        let right = zip(quality.intervals.map { 60 + (root + $0) % 12 }, tones(in: key, german: german)).map { ($0, $1) }.sorted { $0.0 < $1.0 }
        return ((grip.left, bassName(in: key, german: german)), right)
    }
}

/// Audio inputs and open apps to record from.
struct SourceList: View {
    let done: () -> Void
    @ObservedObject var recorder = LiveRecorder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            heading("AUDIO INPUTS")
            if recorder.inputs.isEmpty { hint("No audio inputs found.") }
            ForEach(recorder.inputs) { device in
                SourceRow(name: device.name, note: device.isDefault ? "Default" : nil, playing: false, chosen: recorder.source?.id == device.uid) {
                    Image(systemName: "mic").font(.system(size: 13)).foregroundStyle(Palette.muted)
                } action: { recorder.choose(.input(device)); done() }
            }
            if #available(macOS 14.2, *) {
                Divider().padding(.vertical, 6)
                heading("OPEN APPS")
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(recorder.apps) { app in
                            SourceRow(name: app.name, note: app.playing ? "Playing" : nil, playing: app.playing, chosen: recorder.source?.id == app.id) {
                                if let icon = app.icon { Image(nsImage: icon).resizable() }
                            } action: { recorder.choose(.app(app)); done() }
                        }
                    }
                }
                .frame(height: min(CGFloat(recorder.apps.count) * 34, 240))
                Divider().padding(.vertical, 6)
                hint("The app keeps playing on your speakers. Solo piano only, and only record what you are allowed to copy.")
            }
        }
        .padding(10).frame(width: 300)
        .foregroundStyle(Palette.text)
        .background(Palette.panel)
        .preferredColorScheme(.dark)
        .task {
            // Which apps are playing changes while the list is open.
            while !Task.isCancelled {
                recorder.refreshSources()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).tracking(1.1).foregroundStyle(Palette.muted).padding(.horizontal, 8).padding(.vertical, 4)
    }
    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.bottom, 4)
    }
}

private struct SourceRow<Icon: View>: View {
    let name: String, note: String?, playing: Bool, chosen: Bool
    @ViewBuilder let icon: Icon
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                icon.frame(width: 20, height: 20)
                Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let note {
                    if playing { Circle().fill(Palette.teal).frame(width: 7, height: 7) }
                    Text(note).font(.system(size: 12)).foregroundStyle(playing ? Palette.teal : Palette.muted)
                }
                if chosen { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.accent) }
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7).fill(hovering || chosen ? Palette.line : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .onHover { hovering = $0 }
    }
}

/// The icon of the chosen app, or a microphone for an audio input.
struct SourceIcon: View {
    let source: LiveRecorder.Source
    var size = 20.0

    var body: some View {
        if case .app(let app) = source, let icon = app.icon {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "mic.fill").font(.system(size: size * 0.7)).frame(width: size, height: size)
        }
    }
}

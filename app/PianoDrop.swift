import SwiftUI
import UniformTypeIdentifiers

struct Job: Identifiable {
    enum State {
        case waiting, running(Double), failed(String)
    }
    var id = UUID()
    /// The chosen file, then the app's own copy of it.
    var audio: URL
    var live = false
    /// The file still has to be copied into the library.
    var foreign = false
    /// Converting a piece from the library once more is always free.
    var again = false
    /// A new live recording is cut to the music; everything else is left alone.
    var fresh = false
    var state: State = .waiting
}

@MainActor
final class Converter: ObservableObject {
    static let shared = Converter()
    /// Runs convert.py and listen.py, see converter.c.
    nonisolated static let program = Bundle.main.bundleURL.appending(path: "Contents/MacOS/PianoDropConverter")
    @Published var jobs: [Job] = []
    /// The job shown in the middle of the window while no piece is open.
    @Published var featured: UUID?
    private var process: Process?
    private var current: UUID?
    private var buffer = Data()
    private var result: (midi: URL, from: Double, to: Double)?

    /// Converts files the user chose or dropped. What the free conversions don't cover waits for the purchase.
    func add(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        let open = jobs.filter { if case .failed = $0.state { false } else { !$0.again } }.count
        let count = Store.shared.unlocked ? files.count : min(files.count, max(Store.shared.left - open, 0))
        // Files from the open panel can only be read after this.
        for file in files { _ = file.startAccessingSecurityScopedResource() }
        queue(files.prefix(count).map { Job(audio: $0, foreign: true) })
        if count < files.count { Store.shared.offer(for: Array(files.dropFirst(count))) }
    }

    /// Converts a recording the app has just made.
    func add(recording url: URL) { queue([Job(audio: url, live: true, fresh: true)]) }

    func convertAgain(_ piece: Piece) { queue([Job(audio: piece.audioURL, live: piece.live, again: true)]) }

    private func queue(_ new: [Job]) {
        guard !new.isEmpty else { return }
        jobs.removeAll { if case .failed = $0.state { true } else { false } }
        jobs += new
        Library.shared.close()
        startNext()
    }

    func dismiss(_ id: UUID) {
        jobs.removeAll { $0.id == id }
        if featured == id { featured = nil }
    }

    /// Ends the conversion when the app quits. The copy of an imported file would only take up space.
    func stop() {
        process?.terminate()
        if let job = jobs.first(where: { $0.id == current }), case .running = job.state { discard(job) }
    }

    private func discard(_ job: Job) {
        guard !job.live, !job.foreign, !job.again else { return }
        try? FileManager.default.removeItem(at: job.audio)
    }

    private func set(_ id: UUID?, _ state: Job.State) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].state = state }
    }

    private func startNext() {
        guard current == nil, let job = jobs.first(where: {
            if case .waiting = $0.state { true } else { false }
        }) else { return }
        current = job.id
        buffer = Data()
        result = nil
        featured = job.id
        set(job.id, .running(0))

        guard job.foreign else { return convert(job) }
        Task {
            let source = job.audio
            let copy = await Task.detached { Result { try Library.takeIn(source) } }.value
            source.stopAccessingSecurityScopedResource()
            switch copy {
            case .success(let url):
                guard let i = jobs.firstIndex(where: { $0.id == job.id }) else { return }
                jobs[i].audio = url
                jobs[i].foreign = false
                convert(jobs[i])
            case .failure(let error):
                set(job.id, .failed(error.localizedDescription))
                next()
            }
        }
    }

    private func next() {
        process = nil
        current = nil
        startNext()
    }

    private func convert(_ job: Job) {
        let p = Process()
        p.executableURL = Self.program
        p.arguments = ["convert.py"] + Prefs.converterOptions + ["--", job.audio.path]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            set(job.id, .failed(error.localizedDescription))
            discard(job)
            return next()
        }
        process = p
        // Read to the end off the main thread, then report the exit.
        DispatchQueue.global().async {
            while case let data = out.fileHandleForReading.availableData, !data.isEmpty {
                DispatchQueue.main.async { self.read(data) }
            }
            p.waitUntilExit()
            DispatchQueue.main.async { self.finished() }
        }
    }

    private func read(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[..<end], as: UTF8.self)
            buffer = Data(buffer[(end + 1)...])
            let f = line.components(separatedBy: "\t")
            switch f[0] {
            case "PROGRESS" where f.count == 2: set(current, .running(Double(f[1]) ?? 0))
            case "DONE" where f.count == 5: result = (URL(filePath: f[1]), Double(f[3]) ?? 0, Double(f[4]) ?? 0)
            case "ERROR" where f.count == 3: set(current, .failed(message(f[2])))
            default: break
            }
        }
    }

    private func finished() {
        guard let result, let job = jobs.first(where: { $0.id == current }) else {
            if let job = jobs.first(where: { $0.id == current }) {
                if case .running = job.state { set(current, .failed("The conversion stopped unexpectedly.")) }
                discard(job)
            }
            return next()
        }
        let trim = Prefs.on(Prefs.trim), markers = Prefs.on(Prefs.markers)
        Task {
            do {
                let piece = try await Library.finish(audio: job.audio, midi: result.midi, live: job.live, cutting: job.fresh && trim,
                                                     from: result.from, to: result.to, markers: markers)
                Library.shared.add(piece)
                if !job.again { Store.shared.count() }
                dismiss(job.id)
                // Show it, unless more is coming or another piece was opened in the meantime.
                let more = jobs.contains { if case .waiting = $0.state { true } else { false } }
                if !more, Library.shared.open == nil, !LiveRecorder.shared.live { Library.shared.select(piece) }
            } catch { set(job.id, .failed(error.localizedDescription)) }
            next()
        }
    }

    private func message(_ reason: String) -> String {
        switch reason {
        case "unreadable": "This is not a readable audio file."
        case "empty": "The recording is empty."
        case "no-notes": "No piano notes found."
        case "not-writable": "No permission to write to this folder."
        default: reason
        }
    }
}

enum Palette {
    static let background = Color(hex: 0x1A1424)
    static let panel = Color(hex: 0x251C33)
    static let line = Color(hex: 0x3A2E4D)
    static let divider = Color(hex: 0x33284A)
    static let text = Color(hex: 0xF6EBDD)
    static let muted = Color(hex: 0xCDBFE3)
    static let accent = Color(hex: 0xF2A7B8)
    static let peach = Color(hex: 0xF7C59F)
    static let teal = Color(hex: 0x6EC6B8)
    static let outline = Color(hex: 0x5E4C7A)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct PillButton: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(filled ? Palette.background : Palette.text)
            .padding(.horizontal, 16).frame(height: 36)
            .background(Capsule().fill(filled ? Palette.accent : .clear))
            .overlay(Capsule().strokeBorder(filled ? .clear : Palette.outline))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

func noteCount(_ n: Int) -> String { n == 1 ? "1 note" : "\(n) notes" }

/// The line above the stage: the open piece, a prompt, progress or an error.
struct StatusBar: View {
    let job: Job?
    let open: OpenPiece?
    @Binding var sidebar: Bool
    let choose: () -> Void
    @State private var sources = false
    @ObservedObject var recorder = LiveRecorder.shared
    @ObservedObject var library = Library.shared
    @AppStorage(Prefs.german) private var german = false

    var body: some View {
        HStack(spacing: 10) {
            Button { sidebar.toggle() } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(IconButton(active: sidebar))
                .help(sidebar ? "Hide library" : "Show library")
                .accessibilityLabel(sidebar ? "Hide library" : "Show library")
            if let started = recorder.started {
                TimelineView(.periodic(from: started, by: 0.5)) { now in
                    let quiet = now.date.timeIntervalSince(started) >= 3 && !recorder.paused && recorder.silent
                    let blink = Int(now.date.timeIntervalSince(started) * 2) / 2 % 2 == 0
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Image(systemName: recorder.paused ? "pause.fill" : recorder.recording ? "circle.fill" : "ear").font(.system(size: recorder.recording ? 11 : 15, weight: .semibold))
                                .foregroundStyle(recorder.recording ? Palette.accent : Palette.teal)
                                .opacity(blink || !recorder.recording || recorder.paused ? 1 : 0.35)
                                .animation(.easeInOut(duration: 0.5), value: blink)
                                .accessibilityHidden(true)
                            title(recorder.recording ? "\(recorder.paused ? "Paused" : "Recording") \(clock(recorder.seconds))" : "Listening").monospacedDigit()
                        }
                        detail(quiet ? "No sound from \(recorder.deviceName) yet." : recorder.recording ? "From \(recorder.deviceName). Solo piano only." : "Nothing is saved. Solo piano only.")
                    }
                    .padding(.leading, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if recorder.recording {
                    if let source = recorder.source { SourceIcon(source: source, size: 28).help(source.name).accessibilityLabel(source.name) }
                    Button { recorder.togglePause() } label: {
                        Label(recorder.paused ? "Resume" : "Pause", systemImage: recorder.paused ? "record.circle" : "pause.fill")
                    }
                    .buttonStyle(PillButton(filled: false)).keyboardShortcut(.space, modifiers: []).help("Space bar")
                    Button("Stop & Convert") {
                        if let url = recorder.stop() { Converter.shared.add(recording: url) }
                    }
                    .buttonStyle(PillButton())
                    .keyboardShortcut(.return, modifiers: [])
                    Button { recorder.cancel(); recorder.listen() } label: { Image(systemName: "trash") }.buttonStyle(IconButton())
                        .help("Discard this recording").accessibilityLabel("Discard")
                } else {
                    sourceButton
                    Button { recorder.harmony.restart(at: recorder.meter.snapshot().time) } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(IconButton()).help("Start over with key and chords, for the next piece").accessibilityLabel("Start over")
                    Button { _ = recorder.stop(); recorder.source = nil } label: { Label("Stop", systemImage: "stop.fill") }.buttonStyle(PillButton(filled: false))
                        .keyboardShortcut(.space, modifiers: []).help("Space bar")
                    Button { recorder.record() } label: { Label("Record", systemImage: "circle.fill") }
                        .buttonStyle(PillButton()).help("Record from here on")
                }
            } else if let problem = recorder.problem ?? library.problem {
                VStack(alignment: .leading, spacing: 2) {
                    title("That didn’t work")
                    Text(problem).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("OK") { recorder.problem = nil; library.problem = nil }.buttonStyle(PillButton())
            } else if let open {
                text(open.piece.name, "\(open.piece.live ? "Recorded" : "Imported") \(day(open.piece.date)) · \(noteCount(open.piece.notes)) · \(open.analysis.key.name(german: german))")
                    .contentShape(Rectangle())
                    // Drag the finished MIDI file straight into Logic or the Finder.
                    .onDrag { NSItemProvider(contentsOf: open.piece.midiURL) ?? NSItemProvider() }
                    .help("Drag this into your music software to use the MIDI file")
                Button { exportFile(open.piece.midiURL) } label: { Image(systemName: "square.and.arrow.down") }.buttonStyle(IconButton())
                    .help("Save the MIDI file…").accessibilityLabel("Save the MIDI file")
                buttons
                Menu { PieceActions(piece: open.piece) } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(IconButton()).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("More")
            } else { switch job?.state {
            case nil, .waiting:
                text("Drop a piano recording", "Solo piano only. Audio file in, MIDI file out.")
                buttons
            case .running(let part):
                VStack(spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        title("Converting…")
                        Spacer(minLength: 0)
                        detail(job!.audio.lastPathComponent)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.line)
                            Capsule().fill(Palette.accent).frame(width: max(6, geo.size.width * part))
                                .animation(.easeOut(duration: 0.4), value: part)
                        }
                    }
                    .frame(height: 6)
                    .accessibilityElement()
                    .accessibilityLabel("Progress")
                    .accessibilityValue("\(Int(part * 100)) percent")
                }
                .padding(.leading, 4)
            case .failed(let reason):
                text("That didn’t work", "\(job!.audio.lastPathComponent): \(reason)")
                Button("OK") { Converter.shared.dismiss(job!.id) }.buttonStyle(PillButton())
            } }
        }
        .frame(height: 48)
    }

    @ViewBuilder private var buttons: some View {
        Button(action: choose) { Label("Choose File", systemImage: "doc.badge.plus") }.buttonStyle(PillButton())
        sourceButton
        if let source = recorder.source {
            Button { recorder.listen() } label: { Label("Listen", systemImage: "ear") }
                .buttonStyle(PillButton(filled: false))
                .help("Show live what \(source.name) plays")
        }
    }

    /// Choosing a source shows at once what it plays.
    private var sourceButton: some View {
        Button { sources.toggle() } label: {
            if let source = recorder.source {
                HStack(spacing: 7) {
                    SourceIcon(source: source)
                    Text(source.name).lineLimit(1).truncationMode(.tail).frame(maxWidth: 84).fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.muted)
                }
            } else { Label("Live Input", systemImage: "waveform") }
        }
        .buttonStyle(PillButton(filled: false))
        .help(recorder.source == nil ? "Choose an audio input or an open app to listen to or record" : "Choose another source")
        .popover(isPresented: $sources, arrowEdge: .bottom) { SourceList { sources = false } }
    }

    private func day(_ date: Date) -> String {
        let english = Locale(identifier: "en_GB"), time = date.formatted(.dateTime.hour().minute().locale(english))
        if Calendar.current.isDateInToday(date) { return "today, \(time)" }
        if Calendar.current.isDateInYesterday(date) { return "yesterday, \(time)" }
        return date.formatted(.dateTime.day().month().year().locale(english))
    }

    private func text(_ heading: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title(heading)
            detail(line)
        }
        .padding(.leading, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 19, weight: .heavy)).lineLimit(1).truncationMode(.middle)
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.tail)
    }
}

/// One line per file that is waiting, being converted in the background or has failed.
struct JobRow: View {
    let job: Job

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(failure == nil ? Palette.muted : Palette.accent).frame(width: 9, height: 9).accessibilityHidden(true)
            Text(job.audio.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(status).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1)
            if failure != nil {
                Button { Converter.shared.dismiss(job.id) } label: {
                    Image(systemName: "xmark").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16).frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
    }

    private var failure: String? { if case .failed(let reason) = job.state { reason } else { nil } }
    private var status: String {
        switch job.state {
        case .waiting: "Waiting"
        case .running(let part): "Listening… \(Int(part * 100)) %"
        case .failed(let reason): reason
        }
    }
}

/// Set while the README pictures are drawn: scrolling areas can't be drawn off screen.
@MainActor var renderingArt = false

struct ContentView: View {
    @ObservedObject var converter = Converter.shared
    @ObservedObject var recorder = LiveRecorder.shared
    @ObservedObject var library = Library.shared
    @ObservedObject var store = Store.shared
    @State private var targeted = false
    @State private var choosing = false
    /// Kept between launches like the window's size, which includes the library.
    @AppStorage(Prefs.library) private var sidebar = false
    @AppStorage(Prefs.chords) private var sheet = true
    @AppStorage(Prefs.largeChord) private var largeChord = false
    @AppStorage(Prefs.score) private var score = false
    // Changing it changes the smallest height of the window.
    @AppStorage(Prefs.scoreSize) private var scoreSize = 1.0
    @AppStorage(Prefs.libraryWidth) private var libraryWidth = Sidebar.width
    @ObservedObject private var player = Player.shared
    @State private var enlarged: Chord?
    @State private var arrangement = artArrangement

    static let smallestWidth = 900.0

    private var open: OpenPiece? { recorder.live ? nil : library.open }
    private var featured: Job? { converter.jobs.first { $0.id == converter.featured } }
    private var others: [Job] { converter.jobs.filter { open != nil || recorder.live || $0.id != converter.featured } }
    private var busy: Bool { if case .running = featured?.state { true } else { false } }

    var body: some View {
        VStack(spacing: 0) {
            Text("Piano Drop").font(.system(size: 13, weight: .bold)).tracking(0.8)
                .frame(maxWidth: .infinity).frame(height: 32)
                .overlay(alignment: .trailing) { if !renderingArt { gear } }
            Rectangle().fill(Palette.divider).frame(height: 1)
            HStack(spacing: 0) {
                if sidebar && !renderingArt { Sidebar() }
                main.padding(16)
            }
        }
        .foregroundStyle(Palette.text)
        .background(Palette.background)
        .ignoresSafeArea()
        .frame(minWidth: Self.smallestWidth + (sidebar ? libraryWidth : 0), minHeight: smallestHeight)
        .preferredColorScheme(.dark)
        .dropDestination(for: URL.self) { urls, _ in
            converter.add(urls)
            return !urls.isEmpty
        } isTargeted: { targeted = $0 }
        .modifier(PieceQuestions())
        .sheet(isPresented: $library.exporting) { LeadSheetExport() }
        .sheet(isPresented: $store.offering, onDismiss: { store.answered() }) { Offer() }
        .onChange(of: library.open?.piece.id) { enlarged = nil }
        // The handles are on the stage with the falling notes.
        .onChange(of: library.trimming != nil) { _, trimming in if trimming { arrangement = false; enlarged = nil } }
        .onChange(of: arrangement) { if arrangement { library.trimming = nil } }
        .onChange(of: score) { if let open { resizeWindow(height: (score ? 1 : -1) * (ScoreStrip.height(open, rest: heightBesideScore) + 12)) } }
        .onChange(of: player.practising) { if open != nil { resizeWindow(height: (player.practising ? 1 : -1) * (PracticeBar.height + 12)) } }
        .onChange(of: recorder.live) { enlarged = nil }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { converter.add(urls) }
        }
    }

    /// Everything that is shown needs its place, as far as the screen has it.
    private var smallestHeight: Double {
        var height = heightWithoutScore
        if let open, score { height += ScoreStrip.height(open, rest: height) }
        return min(height, (NSScreen.main?.visibleFrame.height ?? 900) - 10)
    }

    /// The same without the notes on staves. Next to them, the rest only gets what it cannot do without.
    private var heightWithoutScore: Double { score ? heightBesideScore : usualHeight }
    private var usualHeight: Double {
        (sheet && (open != nil || recorder.live) ? largeChord ? 800 : 740 : 600) + practice
    }
    private var heightBesideScore: Double {
        (open == nil ? usualHeight : 700 + (largeChord ? ChordBand.height - HarmonyBar.height : 0) - (sheet ? 0 : ChordSheet.cardsHeight) + practice)
    }
    private var practice: Double { open != nil && player.practising ? PracticeBar.height + 12 : 0 }

    private var gear: some View {
        SettingsLink { Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(Palette.muted).frame(width: 40, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain).padding(.trailing, 6)
            .help("Settings").accessibilityLabel("Settings")
    }

    private var main: some View {
        VStack(spacing: 12) {
            StatusBar(job: featured, open: open, sidebar: Binding(get: { sidebar }, set: { show in
                sidebar = show
                resizeWindow(width: show ? libraryWidth : -libraryWidth)
            }), choose: { choosing = true })
            if let open {
                Transport(open: open, arrangement: $arrangement)
                if player.practising { PracticeBar(open: open) }
                if score { ScoreStrip(open: open, rest: heightBesideScore) }
            }
            Group {
                if let open, arrangement { ArrangementStage(open: open, shown: $arrangement) }
                else if let open { PieceStage(open: open, keyboard: .full) }
                else if recorder.live {
                    LiveStage(meter: recorder.meter, listener: recorder.listener, harmony: recorder.harmony, keyboard: .full, recording: recorder.recording)
                }
                else { SpectrumStage(busy: busy) }
            }
            .overlay {
                if let open { PieceChordDetail(open: open, chord: $enlarged) }
                else if recorder.live { LiveChordDetail(harmony: recorder.harmony, meter: recorder.meter, chord: $enlarged) }
            }
            .frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
            .background(Palette.panel)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(targeted ? Palette.accent : Palette.line, lineWidth: targeted ? 3 : 1))
            if let open { PieceChords(open: open, expanded: expanded, enlarged: $enlarged) }
            else if recorder.live { LiveChords(harmony: recorder.harmony, meter: recorder.meter, expanded: expanded, enlarged: $enlarged) }
            if !others.isEmpty {
                let rows = VStack(spacing: 8) { ForEach(others) { JobRow(job: $0) } }
                if others.count > 2 { ScrollView { rows }.frame(height: 92) } else { rows }
            }
        }
    }

    /// Whether the chord cards are shown, with the window growing by their height.
    private var expanded: Binding<Bool> {
        Binding(get: { sheet }, set: { show in
            sheet = show
            if !show { enlarged = nil }
            resizeWindow(height: show ? ChordSheet.cardsHeight : -ChordSheet.cardsHeight)
        })
    }
}

/// Grows or shrinks the window by this much, within the screen and with its top left corner in place.
@MainActor func resizeWindow(width: Double = 0, height: Double = 0, animate: Bool = true) {
    guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
          !window.styleMask.contains(.fullScreen), let screen = window.screen?.visibleFrame else { return }
    var frame = window.frame
    frame.size.width = min(max(frame.width + width, ContentView.smallestWidth), screen.width)
    let tall = min(max(frame.height + height, 600), screen.height)
    frame.origin.y += frame.height - tall
    frame.size.height = tall
    frame.origin.x = min(frame.minX, screen.maxX - frame.width)
    frame.origin.y = max(frame.minY, screen.minY)
    // After SwiftUI has applied the new smallest size.
    DispatchQueue.main.async { window.setFrame(frame, display: true, animate: animate) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Runs before files dropped on the app icon arrive, which need both.
    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.register()
        guard !CommandLine.arguments.contains("--readme-art") else { return }
        Library.shared.load()
        Store.shared.start()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        closeTogether()
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--readme-art"), flag + 1 < args.count else { return }
        do { try renderReadmeArt(to: URL(filePath: args[flag + 1])) } catch { print(error); exit(1) }
        exit(0)
    }

    /// The chord window goes with the main window, or the app would run on without it.
    private func closeTogether() {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                if (note.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true { ChordWindow.shared.close() }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) { Converter.shared.add(urls) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        Converter.shared.stop()
        _ = LiveRecorder.shared.stop()  // keeps what was recorded so far
    }
}

@main
struct PianoDropApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @AppStorage(Prefs.largeChord) private var largeChord = false
    @ObservedObject private var chordWindow = ChordWindow.shared

    var body: some Scene {
        Window("Piano Drop", id: "main") { ContentView() }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1180, height: 760)
            .commands {
                CommandGroup(before: .toolbar) {
                    Toggle("Large Chord", isOn: $largeChord).keyboardShortcut("l")
                    Toggle("Chord Window", isOn: Binding(get: { chordWindow.shown }, set: { _ in chordWindow.toggle() }))
                        .keyboardShortcut("l", modifiers: [.command, .shift])
                    Divider()
                }
                CommandGroup(replacing: .help) { AcknowledgementsButton() }
            }
        Window("Acknowledgements", id: "licenses") { Acknowledgements() }
            .defaultSize(width: 640, height: 560)
        Settings { SettingsView() }
    }
}

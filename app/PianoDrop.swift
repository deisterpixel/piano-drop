import SwiftUI
import UniformTypeIdentifiers

struct Job: Identifiable {
    enum State {
        case waiting, running(Double), done(URL, Int), failed(String)
    }
    var id = UUID()
    let audio: URL
    var state: State = .waiting
}

@MainActor
final class Converter: ObservableObject {
    static let shared = Converter()
    @Published var jobs: [Job] = []
    /// The job shown in the middle of the window; nil shows the drop prompt.
    @Published var featured: UUID?
    private var process: Process?
    private var current: UUID?
    private var buffer = Data()

    func add(_ urls: [URL]) {
        jobs += urls.filter(\.isFileURL).map { Job(audio: $0) }
        startNext()
    }

    func stop() { process?.terminate() }

    private func set(_ id: UUID?, _ state: Job.State) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].state = state }
    }

    private func startNext() {
        guard process == nil, let job = jobs.first(where: {
            if case .waiting = $0.state { true } else { false }
        }) else { return }
        current = job.id
        buffer = Data()
        featured = job.id
        set(job.id, .running(0))

        let resources = Bundle.main.resourceURL!
        let p = Process()
        p.executableURL = resources.appending(path: "python/bin/python3")
        p.arguments = ["-I", "-B", resources.appending(path: "app/convert.py").path, job.audio.path]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            set(job.id, .failed(error.localizedDescription))
            startNext()
            return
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
            case "DONE" where f.count == 3: set(current, .done(URL(filePath: f[1]), Int(f[2]) ?? 0))
            case "ERROR" where f.count == 3: set(current, .failed(message(f[2])))
            default: break
            }
        }
    }

    private func finished() {
        if let job = jobs.first(where: { $0.id == current }), case .running = job.state {
            set(current, .failed("The conversion stopped unexpectedly."))
        }
        process = nil
        startNext()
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

/// The sound turning into notes, top to bottom: the waveform, the pitches in it,
/// and notes falling from those pitches onto their keys, which light up.
struct SpectrumStage: View {
    let busy: Bool
    /// Set while recording: the stage then shows the real input.
    var live: LiveMeter? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = Clock()

    /// Keeps its own time, so a change of speed never makes anything jump.
    final class Clock {
        var time = 40.0, speed = 1.0, last: Date?
        // Live view: smoothed pitch levels and the notes they let fall.
        var bars = [Double](repeating: 0, count: SpectrumStage.keys)
        var lastDrop = [Double](repeating: 0, count: SpectrumStage.keys)
        var drops: [(key: Int, born: Double, length: Double)] = []
        func advance(to now: Date, busy: Bool) {
            let step = min(now.timeIntervalSince(last ?? now), 0.1)
            last = now
            speed += ((busy ? 3 : 1) - speed) * min(step * 3, 1)
            time += step * speed
        }
    }

    static let keys = 21
    static let waveHeight = 72.0, pitchHeight = 58.0, keyboardHeight = 58.0
    private static let hits = [1, 3, 4, 6, 8, 10, 11, 13, 15, 17, 18, 20]

    var body: some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
                Canvas { context, size in
                    clock.advance(to: timeline.date, busy: busy)
                    draw(context, size)
                }
            }
            label("AUDIO").offset(x: 10, y: 8)
            label("PITCHES").offset(x: 10, y: Self.waveHeight + 8)
            label("MIDI NOTES").offset(x: 10, y: Self.waveHeight + Self.pitchHeight + 10)
        }
        .accessibilityHidden(true)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).tracking(1.1).foregroundStyle(Palette.muted)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(Palette.panel))
    }

    static func color(_ key: Int) -> Color {
        key < 9 ? Palette.teal : key % 3 == 0 ? Palette.peach : Palette.accent
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let t = clock.time, width = size.width
        let key = width / Double(Self.keys)

        // Waveform, scrolling to the left.
        var wave = Path()
        let snapshot = live?.snapshot()
        if let samples = snapshot?.samples, !samples.isEmpty {
            let peak = samples.reduce(0) { max($0, abs($1)) }
            let gain = 30 / Double(max(peak, 0.02))
            for x in stride(from: 0.0, through: width, by: 1) {
                let i = min(Int(x / width * Double(samples.count)), samples.count - 1)
                let point = CGPoint(x: x, y: Self.waveHeight / 2 - Double(samples[i]) * gain)
                if x == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
            }
        }
        else { for x in stride(from: 0.0, through: width, by: 2) {
            let u = x + t * 80
            let envelope = 0.25 + 0.75 * abs(sin(u / 640 * .pi * 3)) * (0.7 + 0.3 * sin(u / 640 * .pi * 10))
            let point = CGPoint(x: x, y: Self.waveHeight / 2 + 30 * envelope * sin(u / 640 * .pi * 2 * 47))
            if x == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
        } }
        context.stroke(wave, with: .color(Palette.text.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        context.stroke(Path { $0.move(to: CGPoint(x: 0, y: Self.waveHeight)); $0.addLine(to: CGPoint(x: width, y: Self.waveHeight)) },
                       with: .color(Palette.line), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        // Pitches: one bar above every key.
        let floor = Self.waveHeight + Self.pitchHeight
        let bar = (width - 4 - 3 * Double(Self.keys - 1)) / Double(Self.keys)
        var pitches = context
        pitches.opacity = 0.75
        for i in 0..<Self.keys {
            let height: Double
            if let levels = snapshot?.levels {
                clock.bars[i] = max(levels[i], clock.bars[i] * 0.9)
                height = 3 + 52 * clock.bars[i]
            } else {
                let level = 0.3 + 0.7 * (0.5 + 0.5 * sin(t * (2.2 + Double(i % 4) * 0.5) + Double(i) * 1.3))
                height = (24 + Double(i * 37 % 34)) * level
            }
            let rect = CGRect(x: 2 + Double(i) * (bar + 3), y: floor - height, width: bar, height: height)
            pitches.fill(Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: 3, topTrailing: 3)),
                         with: .color(Self.color(i)))
        }
        context.fill(Path(CGRect(x: 0, y: floor, width: width, height: 2)), with: .color(Palette.accent.opacity(0.45)))

        // Notes falling from the pitches onto the keys.
        let keysTop = size.height - Self.keyboardHeight
        let zone = keysTop - floor - 2
        var lit: [Int: Color] = [:]
        var notes = context
        notes.clip(to: Path(CGRect(x: 0, y: floor + 2, width: width, height: max(zone, 0))))
        var falling: [(column: Int, length: Double, phase: Double)]
        if snapshot != nil {
            // Strong pitches drop a note onto their key.
            for k in 0..<Self.keys where clock.bars[k] > 0.45 && t - clock.lastDrop[k] > 0.35 {
                clock.lastDrop[k] = t
                clock.drops.append((k, t, 18 + 30 * clock.bars[k]))
            }
            clock.drops.removeAll { t - $0.born > 2.6 }
            falling = clock.drops.map { ($0.key, $0.length, (t - $0.born) / 2.6) }
        } else {
            falling = Self.hits.enumerated().map { j, column in
                (column, 24 + Double(j * 13 % 34),
                 (t / (4.2 + Double(j % 3) * 0.6) + Double(j) * 0.37).truncatingRemainder(dividingBy: 1))
            }
        }
        for (column, length, phase) in falling {
            let top = floor + 2 - length + phase * (zone + 60)
            if top + length >= keysTop, top < keysTop { lit[column] = Self.color(column) }
            notes.opacity = min(phase / 0.08, 1)
            let rect = CGRect(x: Double(column) * key + key * 0.08, y: top, width: key * 0.88, height: length)
            notes.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(Self.color(column)))
        }

        // Keyboard.
        for k in 0..<Self.keys {
            let rect = CGRect(x: Double(k) * key, y: keysTop, width: key - 1, height: Self.keyboardHeight)
            context.fill(Path(rect), with: .color(lit[k] ?? Palette.text))
        }
        for k in 1..<Self.keys where ![0, 3].contains(k % 7) {
            let rect = CGRect(x: Double(k) * key - key * 0.3, y: keysTop, width: key * 0.6, height: 34)
            context.fill(Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(bottomLeading: 3, bottomTrailing: 3)),
                         with: .color(Palette.background))
        }
        context.fill(Path(CGRect(x: 0, y: keysTop, width: width, height: 3)), with: .color(Palette.accent))
    }
}

struct PillButton: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(filled ? Palette.background : Palette.text)
            .padding(.horizontal, 18).frame(height: 40)
            .background(Capsule().fill(filled ? Palette.accent : .clear))
            .overlay(Capsule().strokeBorder(filled ? .clear : Palette.outline))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

func noteCount(_ n: Int) -> String { n == 1 ? "1 note" : "\(n) notes" }

extension View {
    /// Lets people drag a finished MIDI file straight into Logic or the Finder.
    @ViewBuilder func draggable(midiOf job: Job?) -> some View {
        if case .done(let midi, _) = job?.state {
            onDrag { NSItemProvider(contentsOf: midi) ?? NSItemProvider() }
        } else { self }
    }
}

/// The line above the stage: prompt, progress, result or error.
struct StatusBar: View {
    let job: Job?
    let choose: () -> Void
    let reset: () -> Void
    @ObservedObject var recorder = LiveRecorder.shared

    var body: some View {
        HStack(spacing: 12) {
            if let started = recorder.started {
                TimelineView(.periodic(from: started, by: 1)) { now in
                    let seconds = max(Int(now.date.timeIntervalSince(started)), 0)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Circle().fill(Palette.accent).frame(width: 10, height: 10)
                                .opacity(seconds % 2 == 0 ? 1 : 0.35)
                                .animation(.easeInOut(duration: 0.5), value: seconds)
                                .accessibilityHidden(true)
                            title(String(format: "Recording %d:%02d", seconds / 60, seconds % 60))
                        }
                        detail("From \(recorder.deviceName). Solo piano only.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Stop & Convert") {
                    if let url = recorder.stop() { Converter.shared.add([url]) }
                }
                .buttonStyle(PillButton())
                .keyboardShortcut(.return, modifiers: [])
                Button("Discard") { recorder.cancel() }.buttonStyle(PillButton(filled: false))
            } else if let problem = recorder.problem {
                text("Can’t record", problem)
                Button("OK") { recorder.problem = nil }.buttonStyle(PillButton())
            } else { switch job?.state {
            case nil, .waiting:
                text("Drop a piano recording", "Solo piano only. Audio file in, MIDI file out.")
                Button("Choose File", action: choose).buttonStyle(PillButton())
                liveMenu
            case .running(let part):
                VStack(spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        title("Listening…")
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
            case .done(let midi, let count):
                text("\(noteCount(count)) found", "\(midi.lastPathComponent) is next to your recording.")
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([midi]) }
                    .buttonStyle(PillButton())
                Button("Another", action: reset).buttonStyle(PillButton(filled: false))
            case .failed(let reason):
                text("That didn’t work", "\(job!.audio.lastPathComponent): \(reason)")
                Button("Try Another File", action: reset).buttonStyle(PillButton())
            } }
        }
        .frame(height: 56)
        .draggable(midiOf: job)
    }

    /// Lists the audio inputs; picking one starts recording from it.
    private var liveMenu: some View {
        Menu {
            Section("Record from") {
                ForEach(recorder.inputs) { device in
                    Button(device.isDefault ? "\(device.name) (default)" : device.name) { recorder.start(device) }
                }
            }
            if recorder.inputs.isEmpty { Text("No audio inputs found") }
        } label: {
            Label("Record Live", systemImage: "waveform")
        }
        .menuStyle(.button)
        .buttonStyle(PillButton(filled: false))
        .menuIndicator(.hidden)
        .fixedSize()
        .onAppear { recorder.refreshInputs() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recorder.refreshInputs()
        }
        .help("Record from an audio input, such as an interface or a virtual device")
    }

    private func text(_ heading: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title(heading)
            detail(line)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 19, weight: .heavy)).lineLimit(1)
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
    }
}

/// One line per earlier or waiting file.
struct JobRow: View {
    let job: Job

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(dot).frame(width: 9, height: 9).accessibilityHidden(true)
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(status).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1)
            if case .done(let midi, _) = job.state {
                Button { NSWorkspace.shared.activateFileViewerSelecting([midi]) } label: {
                    Image(systemName: "folder").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show in Finder")
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 16).frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
        .contentShape(Rectangle())
        .draggable(midiOf: job)
    }

    private var name: String {
        if case .done(let midi, _) = job.state { midi.lastPathComponent } else { job.audio.lastPathComponent }
    }

    private var status: String {
        switch job.state {
        case .waiting: "Waiting"
        case .running: "Listening…"
        case .done(_, let count): noteCount(count)
        case .failed(let reason): reason
        }
    }

    private var dot: Color {
        switch job.state {
        case .waiting, .running: Palette.muted
        case .done: Palette.teal
        case .failed: Palette.accent
        }
    }
}

struct ContentView: View {
    @ObservedObject var converter = Converter.shared
    @State private var targeted = false
    @State private var choosing = false

    private var featured: Job? { converter.jobs.first { $0.id == converter.featured } }
    private var others: [Job] { converter.jobs.reversed().filter { $0.id != converter.featured } }
    @ObservedObject var recorder = LiveRecorder.shared
    private var busy: Bool { if case .running = featured?.state { true } else { false } }

    var body: some View {
        VStack(spacing: 0) {
            Text("Piano Drop").font(.system(size: 13, weight: .bold)).tracking(0.8)
                .frame(maxWidth: .infinity).frame(height: 32)
            Rectangle().fill(Palette.divider).frame(height: 1)
            VStack(spacing: 12) {
                StatusBar(job: featured, choose: { choosing = true }, reset: { converter.featured = nil })
                SpectrumStage(busy: busy && !recorder.recording, live: recorder.recording ? recorder.meter : nil)
                    .frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
                    .background(Palette.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(targeted ? Palette.accent : Palette.line, lineWidth: targeted ? 3 : 1))
                if !others.isEmpty {
                    let rows = VStack(spacing: 8) { ForEach(others) { JobRow(job: $0) } }
                    if others.count > 2 { ScrollView { rows }.frame(height: 100) } else { rows }
                }
            }
            .padding(16)
        }
        .foregroundStyle(Palette.text)
        .background(Palette.background)
        .ignoresSafeArea()
        .frame(minWidth: 560, minHeight: 520)
        .preferredColorScheme(.dark)
        .dropDestination(for: URL.self) { urls, _ in
            converter.add(urls)
            return !urls.isEmpty
        } isTargeted: { targeted = $0 }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { converter.add(urls) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--readme-art"), flag + 1 < args.count else { return }
        do { try renderReadmeArt(to: URL(filePath: args[flag + 1])) } catch { print(error); exit(1) }
        exit(0)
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

    var body: some Scene {
        Window("Piano Drop", id: "main") { ContentView() }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 640, height: 580)
    }
}

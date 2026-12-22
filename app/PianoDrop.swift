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
    static let background = Color(hex: 0x12141C)
    static let panel = Color(hex: 0x181B27)
    static let line = Color(hex: 0x2A2F45)
    static let text = Color(hex: 0xF4F1EA)
    static let muted = Color(hex: 0xB9BED0)
    static let orange = Color(hex: 0xF2643A)
    static let amber = Color(hex: 0xF7B267)
    static let blue = Color(hex: 0x7AA2F7)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// Note bars falling onto a keyboard. A key lights up while a bar passes it.
struct FallingNotes: View {
    let busy: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = Clock()

    /// Keeps its own time, so a change of speed never makes the bars jump.
    final class Clock {
        var time = 40.0, speed = 1.0, last: Date?
        func advance(to now: Date, busy: Bool) {
            let step = min(now.timeIntervalSince(last ?? now), 0.1)
            last = now
            speed += ((busy ? 3.2 : 1) - speed) * min(step * 3, 1)
            time += step * speed
        }
    }

    private static let keys = 21
    private static let keyboard = 58.0
    private static let bars: [(key: Int, length: Double, speed: Double, offset: Double)] = (0..<20).map { i in
        ((i * 8 + 3) % keys, 34 + Double(i * 37 % 80), 46 + Double(i * 13 % 5) * 9, Double(i * 211 % 700))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                clock.advance(to: timeline.date, busy: busy)
                draw(context, size)
            }
        }
        .accessibilityHidden(true)
    }

    private func color(_ key: Int, _ index: Int) -> Color {
        key < 9 ? Palette.blue : index % 3 == 0 ? Palette.amber : Palette.orange
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let floor = size.height - Self.keyboard
        let key = size.width / Double(Self.keys)
        var lit: [Int: Color] = [:]

        var sky = context
        sky.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: floor)))
        for (i, bar) in Self.bars.enumerated() {
            let span = floor + bar.length + 60
            let bottom = (clock.time * bar.speed + bar.offset).truncatingRemainder(dividingBy: span)
            let rect = CGRect(x: Double(bar.key) * key + 2, y: bottom - bar.length, width: key - 4, height: bar.length)
            if bottom >= floor, rect.minY < floor { lit[bar.key] = color(bar.key, i) }
            sky.opacity = busy ? 0.95 : 0.6
            sky.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(color(bar.key, i)))
        }

        for k in 0..<Self.keys {
            let rect = CGRect(x: Double(k) * key, y: floor, width: key - 1, height: Self.keyboard)
            context.fill(Path(rect), with: .color(lit[k] ?? Palette.text))
        }
        for k in 1..<Self.keys where ![0, 3].contains(k % 7) {
            let rect = CGRect(x: Double(k) * key - key * 0.31, y: floor, width: key * 0.6, height: 34)
            context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Palette.background))
        }
        context.fill(Path(CGRect(x: 0, y: floor - 3, width: size.width, height: 3)), with: .color(Palette.orange))
    }
}

struct PillButton: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(filled ? Palette.background : Palette.text)
            .padding(.horizontal, 20).frame(height: 40)
            .background(Capsule().fill(filled ? Palette.orange : .clear))
            .overlay(Capsule().strokeBorder(filled ? .clear : Color(hex: 0x4A5070)))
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

/// The card in the middle: prompt, progress, result or error.
struct Card: View {
    let job: Job?
    let choose: () -> Void
    let reset: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            switch job?.state {
            case nil, .waiting:
                title("Drop a piano recording")
                detail("WAV, MP3 or M4A in, MIDI file out.")
                Button("Choose File", action: choose).buttonStyle(PillButton())
            case .running(let part):
                title("Listening…")
                detail(job!.audio.lastPathComponent)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.line)
                        Capsule().fill(Palette.orange).frame(width: max(8, geo.size.width * part))
                            .animation(.easeOut(duration: 0.4), value: part)
                    }
                }
                .frame(height: 8)
                .accessibilityElement()
                .accessibilityLabel("Progress")
                .accessibilityValue("\(Int(part * 100)) percent")
            case .done(let midi, let count):
                Image(systemName: "checkmark").font(.system(size: 19, weight: .heavy))
                    .foregroundStyle(Palette.background)
                    .frame(width: 42, height: 42).background(Circle().fill(Palette.orange))
                    .accessibilityHidden(true)
                title("\(noteCount(count)) found")
                detail("\(midi.lastPathComponent) is next to your recording.")
                HStack(spacing: 10) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([midi]) }
                        .buttonStyle(PillButton())
                    Button("Convert Another", action: reset).buttonStyle(PillButton(filled: false))
                }
            case .failed(let reason):
                title("That didn’t work")
                detail(job!.audio.lastPathComponent)
                detail(reason)
                Button("Try Another File", action: reset).buttonStyle(PillButton())
            }
        }
        .padding(24)
        .frame(width: 390)
        .background(RoundedRectangle(cornerRadius: 14).fill(Palette.background.opacity(0.9)))
        .draggable(midiOf: job)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 20, weight: .bold)).fontWidth(.expanded).multilineTextAlignment(.center)
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).foregroundStyle(Palette.muted)
            .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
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
        case .done: Palette.blue
        case .failed: Palette.orange
        }
    }
}

struct ContentView: View {
    @ObservedObject var converter = Converter.shared
    @State private var targeted = false
    @State private var choosing = false

    private var featured: Job? { converter.jobs.first { $0.id == converter.featured } }
    private var others: [Job] { converter.jobs.reversed().filter { $0.id != converter.featured } }
    private var busy: Bool { if case .running = featured?.state { true } else { false } }

    var body: some View {
        VStack(spacing: 0) {
            Text("Piano Drop").font(.system(size: 13, weight: .semibold)).fontWidth(.expanded)
                .frame(maxWidth: .infinity).frame(height: 32)
            Rectangle().fill(Palette.line).frame(height: 1)
            VStack(spacing: 12) {
                ZStack {
                    FallingNotes(busy: busy)
                    Card(job: featured, choose: { choosing = true }, reset: { converter.featured = nil })
                        .padding(.bottom, 58)
                }
                .frame(maxWidth: .infinity, minHeight: 330, maxHeight: .infinity)
                .background(Palette.panel)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(targeted ? Palette.orange : Palette.line, lineWidth: targeted ? 3 : 1))
                if !others.isEmpty {
                    let rows = VStack(spacing: 8) { ForEach(others) { JobRow(job: $0) } }
                    if others.count > 2 { ScrollView { rows }.frame(height: 100) } else { rows }
                }
            }
            .padding(20)
        }
        .foregroundStyle(Palette.text)
        .background(Palette.background)
        .ignoresSafeArea()
        .frame(minWidth: 520, minHeight: 540)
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
    func applicationWillTerminate(_ notification: Notification) { Converter.shared.stop() }
}

@main
struct PianoDropApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("Piano Drop", id: "main") { ContentView() }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 640, height: 560)
    }
}

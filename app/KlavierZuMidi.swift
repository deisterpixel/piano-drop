import SwiftUI
import UniformTypeIdentifiers

/// German on German Macs, English everywhere else.
func t(_ de: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("de") == true ? de : en
}

struct Job: Identifiable {
    enum State {
        case waiting, running(Double), done(URL, Int), failed(String)
    }
    let id = UUID()
    let audio: URL
    var state: State = .waiting
}

@MainActor
final class Converter: ObservableObject {
    static let shared = Converter()
    @Published var jobs: [Job] = []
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
            set(current, .failed(t("Die Umwandlung ist abgebrochen.", "The conversion stopped unexpectedly.")))
        }
        process = nil
        startNext()
    }

    private func message(_ reason: String) -> String {
        switch reason {
        case "unreadable": t("Das ist keine lesbare Audiodatei.", "This is not a readable audio file.")
        case "empty": t("Die Aufnahme ist leer.", "The recording is empty.")
        case "no-notes": t("Keine Klaviertöne gefunden.", "No piano notes found.")
        case "not-writable": t("Ich darf in diesen Ordner nicht schreiben.", "No permission to write to this folder.")
        default: reason
        }
    }
}

struct JobRow: View {
    let job: Job

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(job.audio.lastPathComponent).lineLimit(1).truncationMode(.middle)
                switch job.state {
                case .waiting:
                    note(t("Wartet", "Waiting"))
                case .running(let part):
                    if part == 0 { ProgressView().progressViewStyle(.linear) } else { ProgressView(value: part) }
                case .done(let midi, let count):
                    note("\(midi.lastPathComponent), \(count) " + t("Töne", "notes"))
                case .failed(let text):
                    Text(text).font(.callout).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 0)
            if case .done(let midi, _) = job.state {
                Button(t("Im Finder zeigen", "Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([midi])
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onDrag {
            if case .done(let midi, _) = job.state { return NSItemProvider(contentsOf: midi) ?? NSItemProvider() }
            return NSItemProvider()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
    }
}

struct ContentView: View {
    @ObservedObject var converter = Converter.shared
    @State private var targeted = false
    @State private var choosing = false

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                Image(systemName: "pianokeys").font(.system(size: 40)).foregroundStyle(.secondary)
                Text(t("Klavieraufnahme hierher ziehen", "Drop a piano recording here")).font(.title3)
                Button(t("Datei auswählen …", "Choose File…")) { choosing = true }
            }
            .frame(maxWidth: .infinity, minHeight: 190, maxHeight: converter.jobs.isEmpty ? .infinity : 190)
            .background(RoundedRectangle(cornerRadius: 12).fill(targeted ? Color.accentColor.opacity(0.15) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(targeted ? Color.accentColor : .secondary.opacity(0.4),
                              style: StrokeStyle(lineWidth: 1.5, dash: [6])))

            if !converter.jobs.isEmpty {
                List(converter.jobs.reversed()) { JobRow(job: $0) }.listStyle(.plain)
            }
        }
        .padding(20)
        .frame(minWidth: 440, minHeight: 320)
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
    func application(_ application: NSApplication, open urls: [URL]) { Converter.shared.add(urls) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { Converter.shared.stop() }
}

@main
struct KlavierZuMidiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("Klavier zu MIDI", id: "main") { ContentView() }
            .defaultSize(width: 480, height: 420)
    }
}

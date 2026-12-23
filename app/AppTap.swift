import AppKit
import AVFoundation
import CoreAudio

// Recording the sound of one open app with a Core Audio process tap (macOS 14.2 or later).
// The technique comes from OSX Patchbay by the same author.

/// An open app whose sound can be recorded.
struct AudioApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    let playing: Bool

    static func all() -> [AudioApp] {
        guard #available(macOS 14.2, *) else { return [] }
        let running = visible()
        let processes = AudioProcesses.byApp(running)
        var seen = Set<String>()
        return running.compactMap { app in
            guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return AudioApp(id: id, name: app.localizedName ?? id, icon: app.icon,
                            playing: processes[id]?.contains(where: \.playing) ?? false)
        }
        .sorted { $0.playing != $1.playing ? $0.playing : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func visible() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0 != .current
        }
    }
}

struct AudioError: LocalizedError {
    let step: String, status: OSStatus
    var errorDescription: String? { "\(step) (error \(status))" }
    static func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw AudioError(step: step, status: status) }
    }
}

private func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}

private func audioValue<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T {
    var address = globalAddress(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
    return status == noErr ? value : initial
}

/// Audio processes and the visible app they belong to. Browsers play sound through
/// helper processes, so comparing process IDs is not enough.
@available(macOS 14.2, *)
enum AudioProcesses {
    struct Entry { let object: AudioObjectID; let playing: Bool }

    static func byApp(_ apps: [NSRunningApplication]) -> [String: [Entry]] {
        var byPid: [pid_t: String] = [:]
        for app in apps { byPid[app.processIdentifier] = app.bundleIdentifier }
        var result: [String: [Entry]] = [:]
        for object in objects() {
            let pid: pid_t = audioValue(object, kAudioProcessPropertyPID, -1)
            guard pid > 0, let owner = owner(of: pid, bundle: bundleID(object), byPid: byPid, apps: apps) else { continue }
            let playing: UInt32 = audioValue(object, kAudioProcessPropertyIsRunningOutput, 0)
            result[owner, default: []].append(Entry(object: object, playing: playing != 0))
        }
        return result
    }

    private static func objects() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = globalAddress(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func bundleID(_ object: AudioObjectID) -> String {
        var address = globalAddress(kAudioProcessPropertyBundleID), size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard withUnsafeMutablePointer(to: &value, { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }

    /// Helpers either lie inside the app, or are named after it, or are the system's web engine.
    private static func owner(of pid: pid_t, bundle: String, byPid: [pid_t: String], apps: [NSRunningApplication]) -> String? {
        if let id = byPid[pid] { return id }
        var buffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(cString: buffer)
            if let app = apps.first(where: { $0.bundleURL.map { path.hasPrefix($0.path + "/") } ?? false }) { return app.bundleIdentifier }
        }
        let named = apps.compactMap(\.bundleIdentifier).filter { bundle.hasPrefix($0 + ".") }
        if let id = named.max(by: { $0.count < $1.count }) { return id }
        // Web pages in Safari play through WebKit, which belongs to the system. Other apps with web
        // views share it, and macOS has no public way to tell them apart.
        let safari = "com.apple.Safari"
        return bundle.hasPrefix("com.apple.WebKit.") && apps.contains { $0.bundleIdentifier == safari } ? safari : nil
    }
}

/// Taps every audio process of one app and passes the sound on, until stopped.
@available(macOS 14.2, *)
final class AppTap {
    private let description: CATapDescription
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "pianodrop.tap", qos: .userInteractive)
    private var watcher: Timer?
    private var processes: [AudioObjectID]

    /// `receiver` gets the sample rate and returns the block that takes the sound.
    init(app: AudioApp, receiver: (Double) throws -> AVAudioNodeTapBlock) throws {
        processes = Self.processes(of: app.id)
        description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Piano Drop"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        do {
            try AudioError.check(AudioHardwareCreateProcessTap(description, &tap), "The app’s sound is not available")
            let config: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Piano Drop",
                kAudioAggregateDeviceUIDKey: "io.github.deisterpixel.piano-drop." + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                                   kAudioSubTapDriftCompensationKey: true] as [String: Any]],
            ]
            try AudioError.check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device), "The audio device could not be created")
            var rate: Float64 = audioValue(device, kAudioDevicePropertyNominalSampleRate, 0)
            if rate <= 0 { rate = audioValue(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()).mSampleRate }
            guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
                throw AudioError(step: "The audio format is unknown", status: -1)
            }
            let receive = try receiver(rate)
            try AudioError.check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, queue) { _, input, time, _, _ in
                let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                guard let last = buffers.last, last.mNumberChannels > 0, let data = last.mData?.assumingMemoryBound(to: Float.self) else { return }
                let channels = Int(last.mNumberChannels), frames = Int(last.mDataByteSize) / 4 / channels
                guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                      let out = pcm.floatChannelData else { return }
                pcm.frameLength = AVAudioFrameCount(frames)
                for f in 0..<frames {
                    out[0][f] = data[f * channels]
                    out[1][f] = data[f * channels + min(1, channels - 1)]
                }
                receive(pcm, AVAudioTime(hostTime: time.pointee.mHostTime))
            }, "The app’s sound could not be read")
            try AudioError.check(AudioDeviceStart(device, ioProc), "The app’s sound could not be started")
        } catch {
            stop()
            throw error
        }
        // Apps open and close audio processes while playing, for example per browser tab.
        watcher = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update(app.id) }
    }

    deinit { stop() }

    private static func processes(of id: String) -> [AudioObjectID] {
        (AudioProcesses.byApp(AudioApp.visible())[id] ?? []).map(\.object).sorted()
    }

    private func update(_ id: String) {
        let next = Self.processes(of: id)
        guard next != processes, !next.isEmpty else { return }
        description.processes = next
        var address = globalAddress(kAudioTapPropertyDescription), ref = Unmanaged.passUnretained(description)
        if AudioObjectSetPropertyData(tap, &address, 0, nil, UInt32(MemoryLayout<Unmanaged<CATapDescription>>.size), &ref) == noErr {
            processes = next
        }
    }

    func stop() {
        watcher?.invalidate()
        watcher = nil
        if let ioProc {
            AudioDeviceStop(device, ioProc)
            AudioDeviceDestroyIOProcID(device, ioProc)
            self.ioProc = nil
        }
        queue.sync {}  // let the last block finish
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device); device = AudioObjectID(kAudioObjectUnknown) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap); tap = AudioObjectID(kAudioObjectUnknown) }
    }
}

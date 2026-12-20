// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import AVFoundation
import SwiftUI

/// The Sampler while it's open: its engine (shared with the sound's thread through AudioCore), what's selected, the
/// recording, Auto-sample, the sounds folder and the kit kept between runs (in the app's Documents, which the Files
/// app shows: On My iPad > FM-1 Big Screen > Sampler).
@MainActor
final class SamplerModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case pad = "Pad", steps = "Steps", mixer = "Mixer", effects = "Effects", record = "Record & Kit"
        var id: String { rawValue }
    }

    let core = AudioCore.shared
    let hub = AudioHub.shared
    let engine: SamplerEngine

    @Published var sel = 0 { didSet { let s = sel; core.locked { core.selected = s } } }
    @Published var tab: Tab = .pad { didSet { if tab == .record { listen() } } }
    @Published private(set) var message: String?
    @Published var keys: SamplerEngine.Keys {
        didSet { let k = keys; core.locked { core.keys = k }; UserDefaults.standard.set(k.rawValue, forKey: "sampler_keys") }
    }
    @Published var recBars = 0
    @Published private(set) var recTimed: (from: Int, bars: Int)?
    @Published private(set) var recordingFree = false
    @Published var autoLo = 36
    @Published var autoHi = 84
    @Published var autoEvery = 3
    @Published var autoHold = 1.5
    @Published var autoTail = 0.8
    @Published var autoVel = 100
    @Published private(set) var autoRunning = false
    @Published private(set) var autoAt = 0
    @Published private(set) var autoOf = 0
    @Published private(set) var autoMsg = ""
    @Published private(set) var files: [URL] = []

    /// The FM-1 (from the Mirror): send it a note, the channel of its selected track, is it there.
    var fm1Send: @Sendable ([UInt8]) -> Void = { _ in }
    var fm1Channel: () -> UInt8 = { 0 }
    var hasFm1: () -> Bool = { false }

    private var autoPad = 0
    private var autoCancel: CancelFlag?
    private var poll: Timer?
    private var messageAt = Date.distantPast

    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var isOn: Bool { lock.lock(); defer { lock.unlock() }; return on }
        func set() { lock.lock(); on = true; lock.unlock() }
    }

    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Sampler")
    }
    static var kitFolder: URL { folder.appendingPathComponent("kit") }
    static var soundsFolder: URL { folder.appendingPathComponent("sounds") }

    init() {
        keys = SamplerEngine.Keys(rawValue: UserDefaults.standard.object(forKey: "sampler_keys") as? Int ?? 2) ?? .thisPad
        engine = SamplerEngine(rate: 48000)
        if !SamplerFiles.loadKit(engine, from: SamplerModel.kitFolder) {
            engine.pads = SamplerKit.factory()
        }
    }

    // ---- open / close

    func open() {
        let e = engine, s = sel, k = keys
        core.locked {
            core.sampler = e
            core.selected = s
            core.keys = k
        }
        refreshFiles()
        Task { await hub.sampler(open: true, listens: tab == .record) }
        poll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func close() {
        autoCancel?.set()
        poll?.invalidate()
        poll = nil
        if core.locked({ core.recOn }) { _ = core.recStop() }
        saveKit()
        core.locked { core.sampler = nil }
        Task { await hub.sampler(open: false, listens: false) }
    }

    /// The Record & Kit section: the FM-1's USB sound comes in (asked for once, when it's first needed).
    func listen() {
        Task { await hub.sampler(open: true, listens: true) }
    }

    func say(_ s: String) {
        message = s
        messageAt = Date()
    }

    // ---- the engine, safely

    func with<T>(_ body: (SamplerEngine) -> T) -> T {
        let e = engine
        return core.locked { body(e) }
    }

    /// A binding to one of the engine's values (a pad's level, the tempo...).
    func bind<T>(_ kp: ReferenceWritableKeyPath<SamplerEngine, T>) -> Binding<T> {
        Binding(get: { [engine, core] in core.locked { engine[keyPath: kp] } },
                set: { [weak self, engine, core] v in
                    self?.objectWillChange.send()
                    core.locked { engine[keyPath: kp] = v }
                })
    }

    func bindDouble(_ kp: ReferenceWritableKeyPath<SamplerEngine, Int>) -> Binding<Double> {
        let b = bind(kp)
        return Binding(get: { Double(b.wrappedValue) }, set: { b.wrappedValue = Int($0.rounded()) })
    }

    func change(_ body: (SamplerEngine) -> Void) {
        objectWillChange.send()
        with(body)
    }

    func press(_ p: Int, note: Int? = nil, slice: Int? = nil, vel: Float) { with { $0.press(p, note: note, slice: slice, vel: vel) } }
    func unpress(_ p: Int, note: Int? = nil) { with { $0.unpress(p, note: note) } }

    func playStop() {
        change { e in if e.playing { e.stop() } else { e.play() } }
    }

    func pickPattern(_ p: Int) {
        change { e in
            e.nextPattern = p
            if !e.playing { e.pattern = p }
        }
    }

    /// A step tapped: on, then an accent, then off.
    func tapStep(_ p: Int, _ s: Int) {
        sel = p
        change { e in
            let pat = e.pattern
            let st = e.pads[p].seq[pat][s]
            let slices = max(e.pads[p].slices, 1)
            if !st.on {
                e.pads[p].seq[pat][s] = SamplerStep(on: true, accent: false, val: e.pads[p].mode == .slice ? s * slices / SamplerPad.steps : st.val)
            } else if !st.accent {
                e.pads[p].seq[pat][s].accent = true
            } else {
                e.pads[p].seq[pat][s] = SamplerStep(on: false, accent: false, val: st.val)
            }
        }
    }

    // ---- what the screen shows, 30 times a second

    struct Snapshot {
        struct PadLook { var name: String; var mode: SamplerMode; var hasSound: Bool; var muted: Bool; var lit: Bool; var waiting: Bool }
        var pads: [PadLook]
        var seq: [[SamplerStep]]          // this pattern, pad by pad
        var cur: Int?
        var pattern: Int
        var nextPattern: Int
        var playing: Bool
        var peak: Float
        var inPeak: Float
    }

    func snapshot() -> Snapshot {
        let e = engine
        return core.locked {
            let solo = e.pads.contains { $0.solo }
            let looks = e.pads.indices.map { i in
                let p = e.pads[i]
                return Snapshot.PadLook(name: p.name, mode: p.mode, hasSound: p.hasSound, muted: p.mute || (solo && !p.solo),
                                        lit: e.lit(i), waiting: e.waiting(i))
            }
            return Snapshot(pads: looks, seq: e.pads.map { $0.seq[e.pattern] }, cur: e.cur, pattern: e.pattern,
                            nextPattern: e.nextPattern, playing: e.playing, peak: e.peak, inPeak: core.inPeak)
        }
    }

    // ---- recording, Auto-sample, polled

    private func tick() {
        if let m = message, Date().timeIntervalSince(messageAt) > 6, m == message { message = nil }
        // a timed recording: start on its bar, stop after its bars
        if let t = recTimed {
            let now = with { $0.bars }
            let on = core.locked { core.recOn }
            if !on && now >= t.from && now < t.from + t.bars {
                core.recStart()
            } else if on && now >= t.from + t.bars {
                finishRecording(bars: t.bars)
            }
        }
    }

    var recording: Bool { recordingFree || recTimed != nil }

    func recordButton() {
        if recording {
            let on = core.locked { core.recOn }
            finishRecording(bars: on ? recTimed?.bars : nil)
        } else if recBars > 0 {
            let from = with { e -> Int in e.play(); return e.bars + 1 }
            recTimed = (from, recBars)
        } else {
            core.recStart()
            recordingFree = true
        }
    }

    private func finishRecording(bars: Int?) {
        let (l, r, rate) = core.recStop()
        let wasTimed = recTimed != nil
        recTimed = nil
        recordingFree = false
        if wasTimed && bars == nil { return }                  // stopped before its bar came
        let s = bars != nil ? SamplerSample(l: l, r: r, rate: rate) : SamplerFiles.trimmed(l, r, rate: rate, max: 600)
        guard let s, s.count > Int(rate * 0.05), s.peak > 0.004 else {
            say("Nothing heard from the FM-1: play it while recording")
            return
        }
        try? FileManager.default.createDirectory(at: SamplerModel.soundsFolder, withIntermediateDirectories: true)
        let name = "rec-\(Int(Date().timeIntervalSince1970)).wav"
        try? SamplerFiles.writeWav(SamplerModel.soundsFolder.appendingPathComponent(name), s)
        let p = sel
        change { e in
            e.pads[p].sample = s
            e.pads[p].zones = []
            e.pads[p].start = 0
            e.pads[p].end = 1
            e.pads[p].name = "REC \(p + 1)"
            if let b = bars {
                e.pads[p].mode = .loop
                e.pads[p].beats = b * 4
            } else if e.pads[p].mode == .loop {
                e.pads[p].mode = .oneShot
            }
        }
        refreshFiles()
        say(String(format: "Recorded into pad %d: %.1f s", p + 1, s.seconds))
    }

    var autoNotes: [Int] { Array(stride(from: autoLo, through: autoHi, by: max(autoEvery, 1))) }

    /// Plays the FM-1's selected track note by note and records each one into the selected pad: then that pad plays
    /// the FM-1's sound up and down the keyboard.
    func startAuto() {
        let notes = autoNotes
        guard !notes.isEmpty, !autoRunning else { return }
        let cancel = CancelFlag()
        autoCancel = cancel
        autoPad = sel
        autoRunning = true
        autoAt = 0
        autoOf = notes.count
        let send = fm1Send, ch = fm1Channel(), vel = UInt8(min(max(autoVel, 1), 127))
        let hold = autoHold, tail = autoTail
        let core = self.core
        // (on the main actor: it only waits between notes, and the recording is taken under AudioCore's lock)
        Task { [weak self] in
            var zones: [(note: Int, sample: SamplerSample)] = []
            var last = ""
            for (k, n) in notes.enumerated() {
                if cancel.isOn { break }
                let msg = "Sampling \(SamplerFiles.noteName(n)) (\(k + 1) of \(notes.count))"
                self?.autoAt = k
                self?.autoMsg = msg
                core.recStart()
                send([0x90 | ch, UInt8(n), vel])
                try? await Task.sleep(nanoseconds: UInt64(hold * 1e9))
                send([0x80 | ch, UInt8(n), 0])
                try? await Task.sleep(nanoseconds: UInt64(tail * 1e9))
                let (l, r, rate) = core.recStop()
                if let s = SamplerFiles.trimmed(l, r, rate: rate, max: Float(hold + tail)) {
                    zones.append((n, s))
                } else {
                    last = "No sound came back from the FM-1 at \(SamplerFiles.noteName(n))"
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            send([0xB0 | ch, 123, 0])                                     // all notes off
            let got = zones, why = last
            self?.autoDone(got, why)
        }
    }

    func stopAuto() { autoCancel?.set() }

    private func autoDone(_ zones: [(note: Int, sample: SamplerSample)], _ why: String) {
        autoRunning = false
        autoAt = autoOf
        guard !zones.isEmpty else {
            say(why.isEmpty ? "Auto-sample stopped" : why)
            return
        }
        let p = autoPad, n = zones.count
        change { e in
            e.pads[p].sample = zones[n / 2].sample
            e.pads[p].root = zones[n / 2].note
            e.pads[p].zones = zones
            e.pads[p].mode = .keys
            e.pads[p].name = "FM-1 KEYS"
            e.pads[p].start = 0
            e.pads[p].end = 1
            e.pads[p].release = 0.4
        }
        sel = p
        say("Pad \(p + 1): \(n) notes from the FM-1. Play it from your keyboard.")
        saveKit()
    }

    // ---- the kit and the sounds folder

    func saveKit(announce: Bool = false) {
        let state = with { $0.state }
        do {
            try SamplerFiles.saveKit(state, to: SamplerModel.kitFolder)
            if announce { say("Kit saved") }
        } catch {
            say("The kit wasn't saved: \(error.localizedDescription)")
        }
    }

    func factoryKit() {
        let pads = SamplerKit.factory()
        change { e in
            e.stop()
            e.pads = pads
            e.bpm = 100
        }
        say("The factory kit")
    }

    func refreshFiles() {
        let d = SamplerModel.soundsFolder
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let all = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
        files = all.filter { ["wav", "aif", "aiff", "caf", "m4a", "mp3"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// A sound file into the selected pad (WAV as the desktop app reads it; other kinds through AVAudioFile).
    func load(_ url: URL) {
        let s: SamplerSample
        do {
            s = try SamplerModel.read(url)
        } catch {
            say("\(error)")
            return
        }
        let name = String(url.deletingPathExtension().lastPathComponent.uppercased().prefix(10))
        let p = sel
        change { e in
            e.pads[p].sample = s
            e.pads[p].zones = []
            e.pads[p].name = name
            e.pads[p].start = 0
            e.pads[p].end = 1
            if e.pads[p].mode == .keys { e.pads[p].root = 60 }
        }
        say("Loaded into pad \(p + 1)")
    }

    /// A file picked in the Files app: kept in the sounds folder, then into the selected pad.
    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let to = SamplerModel.soundsFolder.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.createDirectory(at: SamplerModel.soundsFolder, withIntermediateDirectories: true)
        if to.standardizedFileURL != url.standardizedFileURL {
            try? FileManager.default.removeItem(at: to)
            try? FileManager.default.copyItem(at: url, to: to)
        }
        load(FileManager.default.fileExists(atPath: to.path) ? to : url)
        refreshFiles()
    }

    func savePadWav() {
        let p = sel
        guard let (name, s) = with({ e in e.pads[p].sample.map { (e.pads[p].name, $0) } }) else {
            say("Pad \(p + 1) is empty")
            return
        }
        let clean = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let url = SamplerModel.soundsFolder.appendingPathComponent((clean.isEmpty ? "pad\(p + 1)" : clean) + ".wav")
        do {
            try FileManager.default.createDirectory(at: SamplerModel.soundsFolder, withIntermediateDirectories: true)
            try SamplerFiles.writeWav(url, s)
            refreshFiles()
            say("Saved \(url.lastPathComponent) in Files: FM-1 Big Screen > Sampler > sounds")
        } catch {
            say("Not saved: \(error.localizedDescription)")
        }
    }

    static func read(_ url: URL) throws -> SamplerSample {
        if url.pathExtension.lowercased() == "wav", let s = try? SamplerFiles.readWav(url) { return s }
        let f = try AVAudioFile(forReading: url)
        let fmt = f.processingFormat
        let frames = AVAudioFrameCount(min(f.length, AVAudioFramePosition(fmt.sampleRate * 600)))
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) else {
            throw SamplerFiles.Failure.message("No sound in the file")
        }
        try f.read(into: buf, frameCount: frames)
        guard let ch = buf.floatChannelData else { throw SamplerFiles.Failure.message("This file's kind isn't read here") }
        let n = Int(buf.frameLength)
        let l = Array(UnsafeBufferPointer(start: ch[0], count: n))
        let r = fmt.channelCount > 1 ? Array(UnsafeBufferPointer(start: ch[1], count: n)) : l
        return SamplerSample(l: l, r: r, rate: Float(fmt.sampleRate))
    }
}

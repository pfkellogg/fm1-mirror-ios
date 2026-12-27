// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import AVFoundation
import SlotsCore
import SwiftUI

/// What the slot code says (slots/src/lib.rs, `state`), read at each change.
struct SlotState: Decodable, Equatable {
    struct Param: Decodable, Equatable { var n: String; var v: Double; var lo: Double; var hi: Double; var k: Double; var u: String }
    struct Switch: Decodable, Equatable { var n: String; var on: Bool }
    struct Made: Decodable, Equatable { var name: String; var says: String; var keys: Int; var rate: Int; var holds: Bool; var takes: Int; var kit: Bool }
    var slot: Int?
    var job: Double?
    var writing = false
    var says = ""
    var bad = false, blank = false, broken = false, orig = false, earlier = false, saved = true, original = true, other = false
    var songs: [String] = []
    var song = 0
    var ring = false, tuneful = false, tune = false, playing = false, plain = false
    var ready: UInt64 = 0, rack: UInt64 = 0
    var look = 0
    var v: [Int] = []
    var back = false, taj = false, none = true
    var params: [Param] = []
    var switches: [Switch] = []
    var juno = 0
    var rec: Double?
    var most = 0.0
    var made: Made?
}

/// What never changes: the knobs, the ready-made effects, the Studio Effects and guitars.
struct SlotFixed: Decodable {
    struct Knob: Decodable { var n: String; var lo: Int; var hi: Int; var at: Int; var tip: String }
    var knobs: [Knob], ready: [String], music: Int, rack: [String], studio: Int
}

/// The Slot Editor's engine: SLOOP's four sample slots read, changed, heard and saved. The work is the desktop app's own
/// code (slots/, Frameworks/Slots.xcframework). One thread does all of it; the page sends presses with act() and gets
/// the state back on the main thread. What a slot was at first is kept in this app's folder, so Undo always works.
final class SlotsEngine: ObservableObject, @unchecked Sendable {
    @MainActor @Published private(set) var s = SlotState()
    @MainActor @Published private(set) var shape: [Float] = []
    /// The four slots as the FM-1 names them; nil: not known (no FM-1, or no slots in its firmware).
    @MainActor @Published private(set) var names: [(name: String, recordings: Int)]?
    @MainActor @Published private(set) var usable = false
    @MainActor @Published private(set) var bringing = false
    @MainActor @Published var problem: String?

    static let fixed: SlotFixed = {
        let p = slots_fixed()!
        defer { slots_free(p) }
        return try! JSONDecoder().decode(SlotFixed.self, from: Data(String(cString: p).utf8))
    }()

    private let bridge: Bridge
    private let lock = NSCondition()
    private var todo: [() -> Void] = []
    /// Turns of the same knob waiting: only the newest is done (a slider sends many).
    private var turns: [(what: String, a: Int, b: Int)] = []
    private var running = false
    private var namesAt = Date.distantPast
    private var ended = DispatchSemaphore(value: 0)

    init(bridge: Bridge) { self.bridge = bridge }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("slots")
    }

    // ---- the page opens and closes

    @MainActor func open() {
        guard !running else { return }
        running = true
        try? FileManager.default.createDirectory(at: SlotsEngine.folder, withIntermediateDirectories: true)
        slots_start(SlotsEngine.folder.path)
        slots_act("close", 0, 0)
        SlotsEngine.listener = { [weak self] m in self?.heard(m) }
        Task { await AudioHub.shared.slots(open: true, listens: false) }
        let t = Thread { [weak self] in self?.work() }
        t.name = "FM-1 slots"
        t.stackSize = 4 << 20
        t.qualityOfService = .userInitiated
        t.start()
    }

    @MainActor func close() {
        guard running else { return }
        lock.lock(); running = false; lock.signal(); lock.unlock()
        ended.wait()                                            // (a step of its work: a moment)
        SlotsEngine.listener = nil
        Task { await AudioHub.shared.slots(open: false, listens: false) }
    }

    // ---- what the page asks for

    private func add(_ f: @escaping () -> Void) { lock.lock(); todo.append(f); lock.signal(); lock.unlock() }
    func act(_ what: String, _ a: Int = 0, _ b: Int = 0) { add { slots_act(what, Int32(a), Int32(b)) } }
    func turn(_ what: String, _ a: Int, _ b: Int) {
        lock.lock()
        if let i = turns.firstIndex(where: { $0.what == what && $0.a == a }) { turns[i].b = b } else { turns.append((what, a, b)) }
        lock.signal()
        lock.unlock()
    }

    // ---- what the FM-1 says (CoreMIDI's thread)

    nonisolated(unsafe) private static var listener: (([UInt8]) -> Void)?
    /// A SysEx from the FM-1: the editor's, or none of its business.
    static func take(_ m: [UInt8]) {
        guard m.count >= 7, m[0] == 0xF0, m[1] == 0x7D, m[2] == 0x46, m[3] == 0x4C else { return }
        listener?(m)
    }
    private func heard(_ m: [UInt8]) {
        m.withUnsafeBufferPointer { slots_heard($0.baseAddress, $0.count) }
        guard m[4] == 15 else { return }
        // SLOOP's USER_LIST: how many, a slot's KB, then recordings, name, KB of each
        var out: [(name: String, recordings: Int)] = []
        var i = 7
        let end = m.count - 1
        for _ in 0..<Int(m[5]) {
            guard i < end else { return }
            let recs = Int(m[i])
            i += 1
            let z = i
            while i < end && m[i] != 0 { i += 1 }
            out.append((String(decoding: m[z..<i], as: UTF8.self), recs))
            i += 2                                              // (the 0, the KB)
        }
        guard out.count >= 4 else { return }
        lock.lock(); namesAt = .distantFuture; lock.unlock()
        let found = out
        Task { @MainActor in self.names = found }
    }

    // ---- the thread

    private func work() {
        var last = "", busy = false, writing = false, was = false
        var message = [UInt8](repeating: 0, count: 4096)
        while true {
            lock.lock()
            if todo.isEmpty && turns.isEmpty && running { lock.wait(until: Date().addingTimeInterval(busy ? 0.002 : 0.04)) }
            let does = todo, knobs = turns, on = running
            todo = []
            turns = []
            let asked = namesAt
            lock.unlock()
            if !on { break }
            for f in does { f() }
            for k in knobs { slots_act(k.what, Int32(k.a), Int32(k.b)) }
            let usb = bridge.byCable
            if usb != was {
                was = usb
                lock.lock(); namesAt = .distantPast; lock.unlock()
                Task { @MainActor in self.usable = usb; if !usb { self.names = nil } }
            } else if usb && !busy && Date().timeIntervalSince(asked) > 1.5 {
                lock.lock(); namesAt = Date(); lock.unlock()
                bridge.sysex([0xF0, 0x7D, 0x46, 0x4C, 15, 0xF7])
            }
            if !usb { slots_act("gone", 0, 0) }                 // (only a transfer minds)
            let n = slots_tick(&message, message.count)
            if n > 0 { bridge.sysex(Array(message[0..<n])) }
            let p = slots_state()!
            let text = String(cString: p)
            slots_free(p)
            if text == last { continue }
            last = text
            guard let now = try? JSONDecoder().decode(SlotState.self, from: Data(text.utf8)) else { continue }
            busy = now.job != nil
            if writing && !(busy && now.writing) { lock.lock(); namesAt = .distantPast; lock.unlock() }   // (its name may be another)
            writing = busy && now.writing
            var bars: [Float]?
            if !busy {
                var b = [Float](repeating: 0, count: 240)
                let k = slots_shape(&b, 240)
                bars = Array(b[0..<k])
            }
            let shown = bars
            Task { @MainActor in
                let recorded = self.s.rec != nil && now.rec == nil
                self.s = now
                if let shown { self.shape = shown }
                if recorded { await AudioHub.shared.slots(open: true, listens: false) }
            }
        }
        slots_act("stop", 0, 0)
        ended.signal()
    }

    // ---- another sound for the slot

    /// Files read off the main thread, then made to fit. Each: its key, the file.
    @MainActor private func bring(_ name: String, kit: Bool, keys: Int, _ files: @escaping () throws -> [(Int, [Float], Float)]) {
        act("stop")
        bringing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let takes = (try? files()) ?? []                    // (nothing came: the editor says so)
            self.add {
                for t in takes { t.1.withUnsafeBufferPointer { slots_take(Int32(t.0), $0.baseAddress, $0.count, t.2) } }
                slots_bring(name, kit, Int32(keys))
                Task { @MainActor in self.bringing = false }
            }
        }
    }

    /// One of the sounds in the app (Resources/SlotSounds: name-key.m4a).
    @MainActor func bringOwn(_ id: String, name: String, kit: Bool, keys: Int) {
        bring(name, kit: kit, keys: keys) {
            let all = Bundle.main.urls(forResourcesWithExtension: "m4a", subdirectory: nil) ?? []
            return try all.filter { $0.lastPathComponent.hasPrefix(id + "-") }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { u in
                let key = Int(u.deletingPathExtension().lastPathComponent.dropFirst(id.count + 1)) ?? 60
                let (x, rate) = try SlotsEngine.mono(u, most: 60)
                return (key, x, rate)
            }
        }
    }

    @MainActor func bringFile(_ url: URL) {
        bring(url.deletingPathExtension().lastPathComponent, kit: false, keys: 1) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let (x, rate) = try SlotsEngine.mono(url, most: 60)
            return [(60, x, rate)]
        }
    }

    static func mono(_ url: URL, most: Double) throws -> ([Float], Float) {
        let f = try AVAudioFile(forReading: url)
        let fmt = f.processingFormat
        let n = AVAudioFrameCount(min(Double(f.length), fmt.sampleRate * most))
        guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n) else { return ([], 44100) }
        try f.read(into: b, frameCount: n)
        guard let ch = b.floatChannelData else { return ([], 44100) }
        let count = Int(fmt.channelCount)
        let x = (0..<Int(b.frameLength)).map { i in (0..<count).reduce(Float(0)) { $0 + ch[$1][i] } / Float(count) }
        return (x, Float(fmt.sampleRate))
    }

    // ---- the FM-1 recorded: all its tracks together

    @MainActor func record() async {
        act("stop")
        await AudioHub.shared.slots(open: true, listens: true)
        guard AudioHub.shared.hearsFm1 else {
            problem = AudioHub.shared.inputProblem ?? AudioHub.noFm1Sound
            await AudioHub.shared.slots(open: true, listens: false)
            return
        }
        slots_input(UInt32(AudioCore.shared.recRate))
        act("rec")
    }
}

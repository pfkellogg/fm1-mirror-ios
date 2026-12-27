// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
#if DEBUG
import CoreMIDI
import Foundation

/// Test builds only. The simulator can't see USB or Bluetooth MIDI devices, so:
///   -demo        plays a recording of a real FM-1's Big Screen messages (Resources/Demo/erik37.syx: Erik37 + Big
///                Screen) straight into the mirror, then an A minor 7 chord.
///   -demo-midi   the same through CoreMIDI: a pretend FM-1 ("FM1 Demo", a virtual source and destination) that the
///                app has to find, say hello to and read (the UMP parser), and a pretend keyboard ("Demo Keys") that
///                plays a C major chord, for the keyboard bridge.
@MainActor
enum Demo {
    private static var client = MIDIClientRef()
    nonisolated(unsafe) private static var fm1Out = MIDIEndpointRef()       // what the pretend FM-1 sends
    private static var fm1In = MIDIEndpointRef()        // what reaches it (hellos, the keyboard's notes)
    nonisolated(unsafe) private static var keys = MIDIEndpointRef()
    static let demoSlots = DemoSlots()     // its four slots, answering as SLOOP does
    nonisolated(unsafe) static var heardByFm1: [UInt32] = []   // UMP words that reached the pretend FM-1

    static func start(_ mirror: Mirror) {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-demo") || args.contains("-demo-midi"),
              let url = Bundle.main.url(forResource: "erik37", withExtension: "syx"),
              let data = try? Data(contentsOf: url) else { return }
        let bytes = [UInt8](data)
        var messages: [[UInt8]] = []
        var start = 0
        for (i, b) in bytes.enumerated() where b == 0xF7 {
            messages.append(Array(bytes[start...i]))
            start = i + 1
        }
        if args.contains("-demo-midi") { throughMidi(messages) } else { direct(mirror, messages) }
    }

    private static func direct(_ mirror: Mirror, _ messages: [[UInt8]]) {
        mirror.demoBegin()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var parsed = Receiver.Parsed()
            for (k, m) in messages.enumerated() {
                parsed.sysex.append(m)
                if k % 200 == 199 { mirror.demoTake(parsed); parsed = Receiver.Parsed(); try? await Task.sleep(nanoseconds: 20_000_000) }
            }
            mirror.demoTake(parsed)
            try? await Task.sleep(nanoseconds: 800_000_000)
            var chord = Receiver.Parsed()
            chord.notes = [(57, 100), (60, 100), (64, 100), (67, 100)]
            mirror.demoTake(chord)
        }
    }

    private static func throughMidi(_ messages: [[UInt8]]) {
        let a = MIDIClientCreateWithBlock("FM1 Demo" as CFString, &client, nil)
        let b = MIDISourceCreateWithProtocol(client, "FM1 Demo" as CFString, ._1_0, &fm1Out)
        let c = MIDIDestinationCreateWithProtocol(client, "FM1 Demo" as CFString, ._1_0, &fm1In) { list, _ in
            for m in demoSlots.reader.parse(list).sysex { if let a = demoSlots.answer(m) { sendBig(fm1Out, a) } }
            for p in list.unsafeSequence() {
                let n = Int(p.pointee.wordCount)
                let off = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words)!
                let w = UnsafeBufferPointer(start: (UnsafeRawPointer(p) + off).assumingMemoryBound(to: UInt32.self), count: n)
                heardByFm1.append(contentsOf: w)
            }
        }
        let d = MIDISourceCreateWithProtocol(client, "Demo Keys" as CFString, ._1_0, &keys)
        print("demo-midi: client \(a) fm1 \(b) \(c) keys \(d)")
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            for (k, m) in messages.enumerated() {
                send(fm1Out, m)
                if k % 50 == 49 { usleep(3_000) }
            }
            print("demo-midi: sent \(messages.count) messages; the FM-1 heard \(heardByFm1.count) words")
            usleep(800_000)
            for n in [48, 60, 64, 67] { send(keys, [0x90, UInt8(n), 90]) }   // the keyboard: C major
            usleep(500_000)
            let notes = heardByFm1.filter { $0 >> 28 == 0x2 && ($0 >> 16) & 0xF0 == 0x90 }.map { ($0 >> 8) & 0x7F }
            print("demo-midi: notes the FM-1 got from the keyboard: \(notes)")
        }
    }

    /// A long message (a slot's data) out of a virtual source.
    nonisolated private static func sendBig(_ source: MIDIEndpointRef, _ m: [UInt8]) {
        let room = m.count + 1024
        let raw = UnsafeMutableRawPointer.allocate(byteCount: room, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: MIDIPacketList.self)
        var packet = MIDIPacketListInit(list)
        for at in stride(from: 0, to: m.count, by: 200) {
            let part = Array(m[at..<min(at + 200, m.count)])
            packet = MIDIPacketListAdd(list, room, packet, 0, part.count, part)
        }
        MIDIReceived(source, list)
    }

    /// Bytes out of a virtual source, as the old packet list (CoreMIDI turns it into UMP for the reader).
    nonisolated private static func send(_ source: MIDIEndpointRef, _ m: [UInt8]) {
        var list = MIDIPacketList()
        let packet = MIDIPacketListInit(&list)
        _ = m.withUnsafeBufferPointer { buf in
            MIDIPacketListAdd(&list, MemoryLayout<MIDIPacketList>.size, packet, 0, buf.count, buf.baseAddress!)
        }
        MIDIReceived(source, &list)
    }
}

/// The pretend FM-1's four slots: list, names, read, begin, write, end, erase.
final class DemoSlots: @unchecked Sendable {
    let reader = Receiver()
    private var slot = [[UInt8]](repeating: [], count: 4), coming: [UInt8] = []

    func answer(_ m: [UInt8]) -> [UInt8]? {
        guard m.count > 5, m[1] == 0x7D, m[2] == 0x46, m[3] == 0x4C else { return nil }
        let b = Array(m[5..<(m.count - 1)])
        let s = Int(b.first ?? 0)
        var o: [UInt8] = [m[4]]
        switch m[4] {
        case 15:
            o += [4, 80]
            for d in slot {
                o.append(d.isEmpty ? 0 : d[6])
                if !d.isEmpty { o += d[8..<16].prefix { $0 != 0 }.map { $0 & 127 } }
                o += [0, UInt8(d.count / 1024)]
            }
        case 34:
            o += [0, 4]
            for (i, d) in slot.enumerated() { o += [UInt8(32 + i)] + five(d.count) + five(Int(crc(d))) }
        case 35:
            let off = (0..<5).reduce(0) { $0 | Int(b[1 + $1]) << (7 * $1) }, n = Int(b[6]) | Int(b[7]) << 7
            o += [b[0], 0] + five(off) + [b[6], b[7]] + pack(Array(slot[s - 32][off..<(off + n)]))
        case 11: slot[s] = []; coming = [UInt8](repeating: 0xFF, count: 512); o += [b[0], 0]
        case 12:
            let off = Int(b[1]) | Int(b[2]) << 7 | Int(b[3]) << 14, d = unpack(Array(b[4...]))
            if coming.count < off + d.count { coming += [UInt8](repeating: 0xFF, count: off + d.count - coming.count) }
            coming.replaceSubrange(off..<(off + d.count), with: d)
            o += b[0..<4] + [0]
        case 13: let h = unpack(Array(b[1...])); coming.replaceSubrange(0..<h.count, with: h); slot[s] = coming; o += [b[0], 0]
        case 14: slot[s] = []; o += [b[0], 0]
        default: return nil
        }
        return [0xF0, 0x7D, 0x46, 0x4C] + o + [0xF7]
    }

    private func five(_ v: Int) -> [UInt8] { (0..<5).map { UInt8(v >> (7 * $0) & 127) } }
    private func pack(_ d: [UInt8]) -> [UInt8] {
        stride(from: 0, to: d.count, by: 7).flatMap { i -> [UInt8] in
            let g = d[i..<min(i + 7, d.count)]
            return [g.enumerated().reduce(UInt8(0)) { $0 | ($1.element >> 7) << UInt8($1.offset) }] + g.map { $0 & 127 }
        }
    }
    private func unpack(_ d: [UInt8]) -> [UInt8] {
        stride(from: 0, to: d.count, by: 8).flatMap { i in d[(i + 1)..<min(i + 8, d.count)].enumerated().map { $1 | (d[i] >> UInt8($0) & 1) << 7 } }
    }
    private func crc(_ d: [UInt8]) -> UInt32 {
        ~d.reduce(~UInt32(0)) { c, x in (0..<8).reduce(c ^ UInt32(x)) { a, _ in a & 1 == 1 ? a >> 1 ^ 0xEDB8_8320 : a >> 1 } }
    }
}

/// -slots-walk: the Slot Editor used by itself, start to finish, and what it says printed (tools: simctl's screenshots).
@MainActor enum SlotsDemo {
    static func walk(_ e: SlotsEngine) async {
        guard ProcessInfo.processInfo.arguments.contains("-slots-walk") else { return }
        func until(_ what: String, _ ok: () -> Bool) async {
            for _ in 0..<300 { if ok() { print("walk: ok: \(what)"); return }; try? await Task.sleep(nanoseconds: 100_000_000) }
            print("walk: NEVER: \(what) (\(e.s.says))")
        }
        func rest(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        await until("the four names") { e.names?.count == 4 && e.usable }
        e.act("open", 1)
        await until("slot 2 opened, empty") { e.s.slot == 1 && e.s.job == nil && e.s.blank }
        for (id, name, kit) in [("piano", "AIK GRAND", false), ("bird", "BIRDS", true), ("sitar", "Sitar", false)] {
            e.bringOwn(id, name: name, kit: kit, keys: kit ? 8 : 35)
            await until("\(name) made to fit") { e.s.made?.name == name && !e.bringing }
            print("walk:", e.s.made?.says ?? "", e.s.songs)
        }
        let f = SlotsEngine.fixed
        for t in ["Reggae", "Arena"] { e.act("try", f.ready.firstIndex(of: t)!) }
        e.act("pick", f.rack.firstIndex(of: "Tube")! + 1)
        e.act("play")
        await until("it plays") { e.s.playing && e.s.look > 0 }
        await rest(4)
        print("walk: the loudest it played: \(AudioHub.loudest)")
        e.act("save")
        await until("saving") { e.s.writing }
        let began = Date()
        await until("saved and checked") { e.s.saved && e.s.job == nil && !e.s.bad }
        print("walk: saving took \(Date().timeIntervalSince(began)) s")
        await until("its name on the FM-1") { e.names?[1].name.uppercased() == "SITAR" }
        print("walk:", e.s.says)
        await rest(4)
        e.act("undo")
        await until("empty again") { e.names?[1].recordings == 0 && e.s.job == nil }
        print("walk:", e.s.says)
        print("walk: done")
    }
}
#endif

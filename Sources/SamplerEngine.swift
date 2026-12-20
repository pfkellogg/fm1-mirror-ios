// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
//
// The Sampler's sound (the desktop app's sampler.rs, the same numbers): 16 pads, each playing a sample four ways:
// One-shot (plays it through), Loop (a clip that loops in time with the tempo, starting on the bar), Slice (cut into
// equal pieces, each its own note or step) and Keys (played up and down the keyboard; Auto-sample fills it from the
// FM-1, note by note). A 16-step sequencer (four patterns, swing, accents, step recording), a mixer (level, pan, mute,
// solo, echo and room for each pad), a ping-pong echo and a room, a metronome, the factory kit made in code, WAV
// files and the kit kept between runs. Foundation only: no screen, no audio device (the tests run it as it is).
import Foundation

enum SamplerMode: String, CaseIterable, Identifiable {
    case oneShot = "oneshot", loop = "loop", slice = "slice", keys = "keys"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .oneShot: return "One-shot"
        case .loop: return "Loop"
        case .slice: return "Slice"
        case .keys: return "Keys"
        }
    }
    var tip: String {
        switch self {
        case .oneShot: return "Plays it through once"
        case .loop: return "Loops in time with the tempo; press to start or stop it on the next bar"
        case .slice: return "Cut into equal slices: each step or key plays one"
        case .keys: return "Played up and down the keyboard (Auto-sample fills it from the FM-1)"
        }
    }
}

/// A sound: left and right, at its own rate.
final class SamplerSample {
    let l: [Float]
    let r: [Float]
    let rate: Float
    init(l: [Float], r: [Float], rate: Float) { self.l = l; self.r = r; self.rate = rate }
    convenience init(mono: [Float], rate: Float) { self.init(l: mono, r: mono, rate: rate) }
    var count: Int { l.count }
    var seconds: Float { Float(count) / max(rate, 1) }

    @inline(__always) func at(_ pos: Double) -> (Float, Float) {
        let n = l.count
        if n < 2 || pos < 0 { return (0, 0) }
        let i = Int(pos)
        if i + 1 >= n { return (0, 0) }
        let f = Float(pos - Double(i))
        return (l[i] + (l[i + 1] - l[i]) * f, r[i] + (r[i + 1] - r[i]) * f)
    }

    var peak: Float {
        var m: Float = 0
        for x in l { m = max(m, abs(x)) }
        for x in r { m = max(m, abs(x)) }
        return m
    }
}

struct SamplerStep: Equatable {
    var on = false
    var accent = false
    /// Slice: which slice. Keys: semitones from the pad's root.
    var val = 0
}

struct SamplerPad {
    static let steps = 16
    static let patterns = 4

    var name: String
    var sample: SamplerSample?
    var mode: SamplerMode = .oneShot
    var level: Float = 0.8
    var pan: Float = 0
    var pitch: Float = 0
    var start: Float = 0
    var end: Float = 1
    var slices = 8
    var beats = 8
    var root = 60
    var attack: Float = 0
    var release: Float = 0.25
    var cutoff: Float = 1
    var reso: Float = 0
    var reverse = false
    var choke = 0
    var echo: Float = 0
    var room: Float = 0
    var mute = false
    var solo = false
    /// Keys: sounds at their own notes (Auto-sample's), the nearest one plays.
    var zones: [(note: Int, sample: SamplerSample)] = []
    var seq = [[SamplerStep]](repeating: [SamplerStep](repeating: SamplerStep(), count: SamplerPad.steps), count: SamplerPad.patterns)

    init(_ n: Int) { name = "PAD \(n + 1)" }
    var hasSound: Bool { sample != nil || !zones.isEmpty }
}

/// The room (four combs and two all-passes a side, Freeverb's way).
struct SamplerRoom {
    private var combs: [[Float]]
    private var combAt: [Int]
    private var combStore: [Float]
    private var alls: [[Float]]
    private var allAt: [Int]

    init(rate: Float) {
        let k = rate / 44100
        combs = [1116, 1188, 1277, 1356, 1139, 1211, 1300, 1379].enumerated().map { i, n in
            [Float](repeating: 0, count: max(8, Int((Float(n) + (i >= 4 ? 23 : 0)) * k)))
        }
        combAt = [Int](repeating: 0, count: 8)
        combStore = [Float](repeating: 0, count: 8)
        alls = [556, 441, 579, 464].map { [Float](repeating: 0, count: max(1, Int(Float($0) * k))) }
        allAt = [Int](repeating: 0, count: 4)
    }

    mutating func run(_ x: Float, size: Float) -> (Float, Float) {
        let fb = 0.7 + 0.27 * size
        let damp: Float = 0.3
        var out: (Float, Float) = (0, 0)
        for i in 0..<8 {
            let at = combAt[i]
            let y = combs[i][at]
            combStore[i] = y * (1 - damp) + combStore[i] * damp
            combs[i][at] = x + combStore[i] * fb
            combAt[i] = (at + 1) % combs[i].count
            if i < 4 { out.0 += y } else { out.1 += y }
        }
        for i in 0..<4 {
            let at = allAt[i]
            let b = alls[i][at]
            let o = i < 2 ? out.0 : out.1
            let y = -o + b
            alls[i][at] = o + b * 0.5
            allAt[i] = (at + 1) % alls[i].count
            if i < 2 { out.0 = y } else { out.1 = y }
        }
        return (out.0 * 0.12, out.1 * 0.12)
    }
}

@inline(__always) func samplerRelCoef(_ secs: Float, _ rate: Float) -> Float {
    expf(-6.9 / (max(secs, 0.003) * rate))
}

final class SamplerEngine {
    static let pads = 16
    static let voicesMax = 24

    struct Voice {
        var pad: Int
        var note: Int
        var smp: SamplerSample
        var pos: Double
        var inc: Double
        var begin: Double
        var end: Double
        var looping: Bool
        var reverse: Bool
        var env: Float = 0
        var att: Float
        var rel: Float = 0
        var releasing = false
        var gated: Bool
        var gateLeft: Int?
        var gain: Float
        var svfA: (Float, Float) = (0, 0)
        var svfB: (Float, Float) = (0, 0)
        var dead = false
    }

    private(set) var rate: Float
    var pads: [SamplerPad]
    private(set) var voices: [Voice] = []
    var bpm: Float = 100
    var swing: Float = 0
    private(set) var playing = false
    var pattern = 0
    var nextPattern = 0
    private var step = 0
    private(set) var cur: Int?
    private var toNext: Double = 0
    private(set) var bars = 0
    private(set) var clipOn = [Bool](repeating: false, count: SamplerEngine.pads)
    private(set) var clipQ = [Bool?](repeating: nil, count: SamplerEngine.pads)
    private(set) var hitAt = [Int](repeating: Int.min / 2, count: SamplerEngine.pads)
    private(set) var clock = 0
    var metronome = false
    private var click: (left: Int, hz: Float, ph: Float) = (0, 0, 0)
    var recSteps = false
    var echoBeats: Float = 0.75
    var echoFb: Float = 0.4
    var echoLevel: Float = 0.6
    var roomSize: Float = 0.6
    var roomLevel: Float = 0.7
    var master: Float = 0.8
    private(set) var peak: Float = 0
    private var echoL: [Float]
    private var echoR: [Float]
    private var echoAt = 0
    private var echoDamp: (Float, Float) = (0, 0)
    private var room: SamplerRoom
    private var heard = [Float](repeating: 0, count: SamplerEngine.pads)
    private var panL = [Float](repeating: 0, count: SamplerEngine.pads)
    private var panR = [Float](repeating: 0, count: SamplerEngine.pads)
    private var sendE = [Float](repeating: 0, count: SamplerEngine.pads)
    private var sendR = [Float](repeating: 0, count: SamplerEngine.pads)
    private var fG = [Float](repeating: 1, count: SamplerEngine.pads)
    private var fK = [Float](repeating: 2, count: SamplerEngine.pads)
    private var fOn = [Bool](repeating: false, count: SamplerEngine.pads)

    init(rate: Float) {
        self.rate = rate
        pads = (0..<SamplerEngine.pads).map { SamplerPad($0) }
        voices.reserveCapacity(SamplerEngine.voicesMax + 8)
        echoL = [Float](repeating: 0, count: Int(rate * 3))
        echoR = [Float](repeating: 0, count: Int(rate * 3))
        room = SamplerRoom(rate: rate)
    }

    var audible: Bool { !voices.isEmpty }

    /// The kit as it is now (to save it off the sound's thread: the sounds themselves are shared, never copied).
    var state: SamplerKitState {
        SamplerKitState(pads: pads, bpm: bpm, swing: swing, echoBeats: echoBeats, echoFb: echoFb, echoLevel: echoLevel,
                        roomSize: roomSize, roomLevel: roomLevel, master: master, metronome: metronome)
    }

    /// The iPad's sound changed rate (an input came or went): the same kit and steps, the sounds stopped.
    func setRate(_ r: Float) {
        guard r > 0, r != rate else { return }
        rate = r
        voices.removeAll()
        echoL = [Float](repeating: 0, count: Int(r * 3))
        echoR = [Float](repeating: 0, count: Int(r * 3))
        echoAt = 0
        room = SamplerRoom(rate: r)
        if playing { toNext = 0 }
    }

    private var stepLen: Double { 60.0 / Double(min(max(bpm, 30), 300)) / 4.0 * Double(rate) }

    /// A clip's speed: its whole length lasts `beats` beats at the tempo.
    func clipInc(_ p: Int) -> Double {
        let pad = pads[p]
        guard let s = pad.sample else { return 1 }
        let region = Double(max(pad.end - pad.start, 0.001)) * Double(s.count)
        let want = Double(max(pad.beats, 1)) * 60.0 / Double(min(max(bpm, 30), 300)) * Double(rate)
        return region / want
    }

    func play() {
        if !playing { playing = true; step = 0; toNext = 0 }
    }

    func stop() {
        playing = false
        cur = nil
        for p in 0..<SamplerEngine.pads where clipOn[p] { releasePad(p, 0.02) }
        clipOn = [Bool](repeating: false, count: SamplerEngine.pads)
        clipQ = [Bool?](repeating: nil, count: SamplerEngine.pads)
    }

    /// Is a pad lit now (just hit, or its loop playing), or blinking (its loop waits for the bar)?
    func lit(_ p: Int) -> Bool { clock - hitAt[p] < Int(rate * 0.14) || clipOn[p] }
    func waiting(_ p: Int) -> Bool { clipQ[p] != nil && (clock / max(Int(rate) / 4, 1)) % 2 == 0 }

    /// A pad pressed (on screen, or a MIDI note): `note` for Keys (and pitched One-shot), `slice` for Slice.
    func press(_ p: Int, note: Int? = nil, slice: Int? = nil, vel: Float) {
        guard p >= 0, p < SamplerEngine.pads, pads[p].hasSound else { return }
        if pads[p].mode == .loop {
            let queuedOther = clipQ[p].map { $0 != clipOn[p] } ?? false
            let want = !(clipOn[p] != queuedOther)
            if playing {
                clipQ[p] = want == clipOn[p] ? nil : want
            } else if want {
                play()
                clipQ[p] = true
            }
            return
        }
        let root = pads[p].root
        let note = note ?? root
        if recSteps && playing {
            let at = toNext < stepLen / 2 ? step : (cur ?? 0)
            let val: Int
            switch pads[p].mode {
            case .keys: val = min(max(note - root, -48), 48)
            case .slice: val = slice ?? 0
            default: val = 0
            }
            pads[p].seq[pattern][at] = SamplerStep(on: true, accent: vel > 0.85, val: val)
            if at == step { return }        // it's played by the step itself in a moment: not twice
        }
        trigger(p, note: note, slice: slice, vel: vel, gate: nil)
    }

    func unpress(_ p: Int, note: Int? = nil) {
        guard p >= 0, p < SamplerEngine.pads else { return }
        let note = note ?? pads[p].root
        let rel = samplerRelCoef(pads[p].release, rate)
        for i in voices.indices where voices[i].pad == p && voices[i].note == note && voices[i].gated && !voices[i].releasing {
            voices[i].releasing = true
            voices[i].rel = rel
        }
    }

    private func releasePad(_ p: Int, _ secs: Float) {
        let rel = samplerRelCoef(secs, rate)
        for i in voices.indices where voices[i].pad == p {
            voices[i].releasing = true
            voices[i].rel = rel
        }
    }

    private func trigger(_ p: Int, note: Int, slice: Int?, vel: Float, gate: Int?) {
        let pad = pads[p]
        let smp: SamplerSample, semis: Float
        if pad.mode == .keys, let z = pad.zones.min(by: { abs($0.note - note) < abs($1.note - note) }) {
            smp = z.sample
            semis = Float(note - z.note) + pad.pitch
        } else if let s = pad.sample {
            let off: Float = (pad.mode == .keys || pad.mode == .oneShot) ? Float(note - pad.root) : 0
            smp = s
            semis = off + pad.pitch
        } else { return }
        let n = Double(smp.count)
        if n < 64 { return }
        var b = Double(min(pad.start, pad.end)) * n, e = Double(max(pad.end, pad.start)) * n
        if pad.mode == .keys && !pad.zones.isEmpty { b = 0; e = n }
        if e - b < 64 { e = min(b + 64, n) }
        if pad.mode == .slice, let k = slice {
            let cnt = max(pad.slices, 1)
            let w = (e - b) / Double(cnt)
            b += Double(((k % cnt) + cnt) % cnt) * w
            e = b + w
        }
        let looping = pad.mode == .loop
        let inc = looping ? clipInc(p) : Double(smp.rate) / Double(rate) * pow(2.0, Double(semis) / 12.0)
        if pad.choke > 0 {
            let rel = samplerRelCoef(0.01, rate)
            for i in voices.indices where voices[i].pad != p && pads[voices[i].pad].choke == pad.choke {
                voices[i].releasing = true
                voices[i].rel = rel
            }
        }
        if looping { releasePad(p, 0.01) }
        // the oldest gives way past 24 at once
        if voices.lazy.filter({ !$0.releasing }).count >= SamplerEngine.voicesMax,
           let i = voices.firstIndex(where: { !$0.releasing }) {
            voices[i].releasing = true
            voices[i].rel = samplerRelCoef(0.005, rate)
        }
        let att: Float = pad.attack <= 0.002 ? 1 / (0.002 * rate) : 1 / (pad.attack * rate)
        voices.append(Voice(pad: p, note: note, smp: smp, pos: pad.reverse ? e - 1 : b, inc: inc, begin: b, end: e,
                            looping: looping, reverse: pad.reverse, att: att, gated: pad.mode == .keys, gateLeft: gate,
                            gain: powf(min(max(vel, 0), 1), 1.4)))
        hitAt[p] = clock
    }

    private func tick() {
        let s = step
        if s == 0 {
            pattern = nextPattern
            bars += 1
            for p in 0..<SamplerEngine.pads {
                guard let q = clipQ[p] else { continue }
                clipQ[p] = nil
                if q {
                    clipOn[p] = true
                    trigger(p, note: pads[p].root, slice: nil, vel: 0.9, gate: nil)
                } else {
                    clipOn[p] = false
                    releasePad(p, 0.02)
                }
            }
        }
        cur = s
        let len = stepLen
        for p in 0..<SamplerEngine.pads {
            let st = pads[p].seq[pattern][s]
            if !st.on || pads[p].mode == .loop || !pads[p].hasSound { continue }
            let vel: Float = st.accent ? 1 : 0.72
            let root = pads[p].root
            switch pads[p].mode {
            case .keys: trigger(p, note: min(max(root + st.val, 0), 127), slice: nil, vel: vel, gate: Int(len * 0.9))
            case .slice: trigger(p, note: root, slice: max(st.val, 0), vel: vel, gate: nil)
            default: trigger(p, note: root, slice: nil, vel: vel, gate: nil)
            }
        }
        if metronome && s % 4 == 0 { click = (Int(rate * 0.03), s == 0 ? 2400 : 1500, 0) }
        let sw = s % 2 == 0 ? 1 + Double(swing) : 1 - Double(swing)
        toNext += len * sw
        step = (s + 1) % SamplerPad.steps
    }

    /// `frames` left/right samples into `outL` / `outR`.
    func render(_ frames: Int, _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>) {
        // per block: who's heard (mute / solo), each pad's gains, the filters' settings, the clips' speeds (kept
        // arrays: nothing is allocated on the sound's thread)
        let solo = pads.contains { $0.solo }
        for (i, p) in pads.enumerated() {
            heard[i] = (solo && !p.solo) || (!solo && p.mute) ? 0 : p.level
            let a = (min(max(p.pan, -1), 1) + 1) * Float.pi / 4
            panL[i] = cosf(a) * Float(2).squareRoot()
            panR[i] = sinf(a) * Float(2).squareRoot()
            sendE[i] = p.echo
            sendR[i] = p.room
            fOn[i] = p.cutoff < 0.995
            if fOn[i] {
                let fc = min(20 * powf(1000, p.cutoff), rate * 0.45)
                fG[i] = tanf(Float.pi * fc / rate)
                fK[i] = 2 - 1.9 * min(max(p.reso, 0), 1)
            }
        }
        for i in voices.indices where voices[i].looping && pads[voices[i].pad].mode == .loop {
            voices[i].inc = clipInc(voices[i].pad)
        }
        let echoLen = min(max(Int(60 / min(max(bpm, 30), 300) * echoBeats * rate), 16), echoL.count - 1)
        let fade = Double(0.003 * rate)
        let gateRel = samplerRelCoef(0.08, rate)
        var pk: Float = 0
        for i in 0..<frames {
            clock += 1
            if playing {
                toNext -= 1
                while toNext <= 0 && playing { tick() }
            }
            var dl: Float = 0, dr: Float = 0, es: Float = 0, rs: Float = 0
            func voice(_ v: inout Voice) {
                if v.dead { return }
                var (l, r) = v.smp.at(v.pos)
                // ends: a 3 ms fade so nothing clicks
                let left = v.looping ? Double.greatestFiniteMagnitude : v.reverse ? (v.pos - v.begin) / v.inc : (v.end - v.pos) / v.inc
                let edge: Float = left < fade ? Float(left / fade) : 1
                if v.releasing {
                    v.env *= v.rel
                    if v.env < 0.0005 { v.dead = true }
                } else if v.env < 1 {
                    v.env = min(v.env + v.att, 1)
                }
                if let g = v.gateLeft {
                    if g == 0 { v.gateLeft = nil; v.releasing = true; v.rel = gateRel } else { v.gateLeft = g - 1 }
                }
                if fOn[v.pad] {
                    let g = fG[v.pad], kq = fK[v.pad]
                    let a1 = 1 / (1 + g * (g + kq))
                    var v1 = a1 * (v.svfA.0 + g * (l - v.svfB.0))
                    var v2 = v.svfB.0 + g * v1
                    v.svfA.0 = 2 * v1 - v.svfA.0
                    v.svfB.0 = 2 * v2 - v.svfB.0
                    l = v2
                    v1 = a1 * (v.svfA.1 + g * (r - v.svfB.1))
                    v2 = v.svfB.1 + g * v1
                    v.svfA.1 = 2 * v1 - v.svfA.1
                    v.svfB.1 = 2 * v2 - v.svfB.1
                    r = v2
                }
                let amp = v.env * v.gain * edge * heard[v.pad]
                let ol = l * amp * panL[v.pad], or = r * amp * panR[v.pad]
                dl += ol
                dr += or
                let m = (ol + or) * 0.5
                es += m * sendE[v.pad]
                rs += m * sendR[v.pad]
                // move on
                if v.reverse {
                    v.pos -= v.inc
                    if v.pos <= v.begin { if v.looping { v.pos += v.end - v.begin } else { v.dead = true } }
                } else {
                    v.pos += v.inc
                    if v.pos >= v.end - 1 { if v.looping { v.pos -= v.end - v.begin } else { v.dead = true } }
                }
            }
            voices.withUnsafeMutableBufferPointer { vb in
                for k in 0..<vb.count { voice(&vb[k]) }
            }
            // the echo (ping-pong), its repeats a little darker each time
            let en = echoL.count
            let rd = (echoAt + en - echoLen) % en
            let el = echoL[rd], er = echoR[rd]
            echoDamp.0 += (er - echoDamp.0) * 0.35
            echoDamp.1 += (el - echoDamp.1) * 0.35
            echoL[echoAt] = es + echoDamp.0 * echoFb
            echoR[echoAt] = echoDamp.1 * echoFb
            echoAt = (echoAt + 1) % en
            let (ral, rar) = room.run(rs, size: roomSize)
            var l = dl + el * echoLevel + ral * roomLevel
            var r = dr + er * echoLevel + rar * roomLevel
            if click.left > 0 {
                let c = sinf(click.ph * 2 * Float.pi) * 0.25 * (Float(click.left) / (rate * 0.03))
                click.ph = (click.ph + click.hz / rate).truncatingRemainder(dividingBy: 1)
                click.left -= 1
                l += c
                r += c
            }
            l = tanhf(l * master)
            r = tanhf(r * master)
            pk = max(pk, abs(l), abs(r))
            outL[i] = l
            outR[i] = r
        }
        voices.removeAll { $0.dead }
        peak = max(peak, pk) * 0.9
    }

    // ---- MIDI: the FM-1's keys or a keyboard play the pads while the Sampler is open

    /// What MIDI keys play.
    enum Keys: Int { case off = 0, pads = 1, thisPad = 2 }

    /// A channel message (note on / off): with `.pads` (or anything on channel 10) C2..D#3 play pads 1..16; with
    /// `.thisPad` the selected pad plays up and down the keyboard.
    func midi(status: UInt8, note: Int, velocity: Int, keys: Keys, selected: Int) {
        let kind = status & 0xF0
        guard keys != .off, kind == 0x90 || kind == 0x80 else { return }
        let on = kind == 0x90 && velocity > 0
        let v = Float(velocity) / 127
        if keys == .pads || status & 0x0F == 9 {
            if (36..<52).contains(note) {
                if on { press(note - 36, vel: v) } else { unpress(note - 36) }
            }
            return
        }
        let p = min(max(selected, 0), SamplerEngine.pads - 1)
        switch pads[p].mode {
        case .slice:
            if on {
                let cnt = max(pads[p].slices, 1)
                press(p, slice: ((note - pads[p].root) % cnt + cnt) % cnt, vel: v)
            }
        case .loop:
            if on { press(p, vel: 1) }
        default:
            if on { press(p, note: note, vel: v) } else { unpress(p, note: note) }
        }
    }
}

struct SamplerKitState {
    var pads: [SamplerPad]
    var bpm: Float, swing: Float, echoBeats: Float, echoFb: Float, echoLevel: Float
    var roomSize: Float, roomLevel: Float, master: Float, metronome: Bool
}

// ---- the factory kit (made here, nothing to download)

enum SamplerKit {
    static let rate: Float = 44100

    private static func noise(_ seed: inout UInt32) -> Float {
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        return Float(Double(seed) / Double(UInt32.max)) * 2 - 1
    }

    private static func render(_ secs: Float, _ f: (Float, inout UInt32) -> Float) -> [Float] {
        let n = Int(secs * rate)
        var seed: UInt32 = 0x1234_5678
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n { out[i] = f(Float(i) / rate, &seed) }
        return out
    }

    static func kick() -> [Float] {
        var ph: Float = 0
        return render(0.6) { t, _ in
            let hz = 45 + 110 * expf(-t * 28)
            ph += hz / rate
            return tanhf(sinf(ph * 2 * .pi) * expf(-t * 6) * 1.4) * 0.9
        }
    }

    static func snare() -> [Float] {
        var lp: Float = 0, ph: Float = 0
        return render(0.35) { t, s in
            let n = noise(&s)
            lp += (n - lp) * 0.25
            ph += 185 / rate
            return (n - lp) * expf(-t * 16) * 0.7 + sinf(ph * 2 * .pi) * expf(-t * 30) * 0.5
        }
    }

    static func hat(_ len: Float) -> [Float] {
        var lp: Float = 0
        return render(len) { t, s in
            let n = noise(&s)
            lp += (n - lp) * 0.6
            return (n - lp) * expf(-t * 4 / len) * 0.55
        }
    }

    static func clap() -> [Float] {
        var b0: Float = 0, b1: Float = 0
        return render(0.4) { t, s in
            let n = noise(&s)
            b0 += (n - b0) * 0.3
            b1 += (b0 - b1) * 0.3
            let env = t < 0.03 ? expf(-t.truncatingRemainder(dividingBy: 0.01) * 300) : expf(-(t - 0.03) * 14)
            return (b0 - b1) * env * 1.6
        }
    }

    static func tom(_ hi: Float) -> [Float] {
        var ph: Float = 0
        return render(0.5) { t, _ in
            ph += (hi * 0.66 + hi * 0.5 * expf(-t * 18)) / rate
            return sinf(ph * 2 * .pi) * expf(-t * 7) * 0.8
        }
    }

    static func rim() -> [Float] {
        render(0.08) { t, s in (sinf(t * 1700 * 2 * .pi) * 0.6 + noise(&s) * 0.3) * expf(-t * 70) }
    }

    static func cowbell() -> [Float] {
        render(0.4) { t, _ in
            let sq = { (hz: Float) -> Float in (t * hz).truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : -1 }
            return (sq(540) + sq(800)) * 0.18 * expf(-t * 9)
        }
    }

    static func zap() -> [Float] {
        var ph: Float = 0
        return render(0.35) { t, _ in
            ph += (2400 * expf(-t * 14) + 80) / rate
            return sinf(ph * 2 * .pi) * expf(-t * 6) * 0.6
        }
    }

    /// A saw note (or chord), through a falling low pass.
    static func saws(_ hz: [Float], _ secs: Float, open: Float, att: Float) -> [Float] {
        var phs = [Float](repeating: 0, count: hz.count * 2)
        var lp0: Float = 0, lp1: Float = 0
        return render(secs) { t, _ in
            var x: Float = 0
            for (i, h) in hz.enumerated() {
                for d in 0..<2 {
                    phs[i * 2 + d] = (phs[i * 2 + d] + h * (1 + 0.004 * Float(d)) / rate).truncatingRemainder(dividingBy: 1)
                    x += phs[i * 2 + d] * 2 - 1
                }
            }
            x /= Float(hz.count * 2)
            let k = min(open * expf(-t * 3) + 0.03, 0.9)
            lp0 += (x - lp0) * k
            lp1 += (lp0 - lp1) * k
            let env = min(t / max(att, 0.002), 1) * (t > secs - 0.15 ? (secs - t) / 0.15 : 1)
            return lp1 * env * 0.9
        }
    }

    /// Two bars at 100 BPM from the kit's own drums: the Loop and Slice pads' sound.
    static func groove(_ k: [Float], _ s: [Float], _ h: [Float], _ o: [Float]) -> [Float] {
        let step = Int(60.0 / 100.0 / 4.0 * rate)
        var out = [Float](repeating: 0, count: step * 32)
        func put(_ x: [Float], _ at: Int, _ g: Float) {
            for (i, v) in x.enumerated() where at + i < out.count { out[at + i] += v * g }
        }
        for st in [0, 6, 10, 16, 22, 27] { put(k, st * step, 0.9) }
        for st in [4, 12, 20, 28, 31] { put(s, st * step, st == 31 ? 0.35 : 0.8) }
        for st in stride(from: 0, to: 32, by: 2) { put(st % 8 == 6 ? o : h, st * step, st % 4 == 0 ? 0.5 : 0.32) }
        return out
    }

    static func factory() -> [SamplerPad] {
        var pads = (0..<SamplerEngine.pads).map { SamplerPad($0) }
        let k = kick(), s = snare(), h = hat(0.06), o = hat(0.4)
        let g = groove(k, s, h, o)
        func set(_ i: Int, _ name: String, _ x: [Float]) {
            pads[i].name = name
            pads[i].sample = SamplerSample(mono: x, rate: rate)
        }
        set(0, "KICK", k); set(1, "SNARE", s); set(2, "CLAP", clap()); set(3, "CL HAT", h)
        set(4, "OP HAT", o); set(5, "TOM LO", tom(120)); set(6, "TOM HI", tom(200)); set(7, "RIM", rim())
        set(8, "COWBELL", cowbell()); set(9, "ZAP", zap())
        set(10, "BASS", saws([55], 0.9, open: 0.25, att: 0.003))
        set(11, "STAB", saws([220, 261.63, 329.63], 0.9, open: 0.5, att: 0.003))
        set(12, "PAD", saws([220, 261.63, 329.63, 392], 3.5, open: 0.06, att: 0.8))
        set(13, "LOOP", g); set(14, "SLICES", g)
        pads[3].choke = 1
        pads[4].choke = 1
        for p in [10, 11, 12] { pads[p].mode = .keys }
        pads[10].root = 33
        pads[11].root = 57
        pads[12].root = 57
        pads[12].release = 1.2
        pads[12].room = 0.4
        pads[11].echo = 0.3
        pads[13].mode = .loop
        pads[13].beats = 8
        pads[14].mode = .slice
        pads[14].slices = 16
        pads[14].root = 48
        pads[15].name = "EMPTY"
        pads[3].level = 0.6
        pads[4].level = 0.55
        // pattern A: a beat to start from; B: busier
        func on(_ p: Int, _ pat: Int, _ steps: [Int]) {
            for st in steps { pads[p].seq[pat][st] = SamplerStep(on: true, accent: st % 4 == 0, val: 0) }
        }
        on(0, 0, [0, 6, 8]); on(1, 0, [4, 12]); on(3, 0, [0, 2, 4, 6, 8, 10, 12]); on(4, 0, [14])
        on(0, 1, [0, 3, 6, 8, 11]); on(1, 1, [4, 12, 15]); on(2, 1, [12])
        on(3, 1, [0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13]); on(4, 1, [14])
        for (st, v) in [(0, 0), (3, 0), (6, 12), (10, 10), (14, 7)] {
            pads[10].seq[1][st] = SamplerStep(on: true, accent: st == 0, val: v)
        }
        return pads
    }
}

// ---- WAV files, recordings, the kit on disk

enum SamplerFiles {
    enum Failure: Error, CustomStringConvertible {
        case message(String)
        var description: String { if case .message(let m) = self { return m }; return "" }
    }

    static func readWav(_ url: URL) throws -> SamplerSample {
        let b = [UInt8](try Data(contentsOf: url))
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard b.count >= 12, b[0..<4] == [0x52, 0x49, 0x46, 0x46], b[8..<12] == [0x57, 0x41, 0x56, 0x45] else {
            throw Failure.message("Not a WAV file")
        }
        var fmt = 0, ch = 0, rate = 0, bits = 0
        var data: Range<Int>?
        var i = 12
        while i + 8 <= b.count {
            let id = String(bytes: b[i..<i + 4], encoding: .ascii) ?? ""
            let len = u32(i + 4)
            let body = (i + 8)..<min(i + 8 + len, b.count)
            if id == "fmt " && body.count >= 16 {
                let o = body.lowerBound
                fmt = u16(o); ch = u16(o + 2); rate = u32(o + 4); bits = u16(o + 14)
                if fmt == 0xFFFE && body.count >= 26 { fmt = u16(o + 24) }
            } else if id == "data" {
                data = body
            }
            i += 8 + len + (len & 1)
        }
        guard let data else { throw Failure.message("No sound in the file") }
        guard ch > 0, rate > 0 else { throw Failure.message("Broken WAV file") }
        let ok = [(3, 32), (1, 8), (1, 16), (1, 24), (1, 32)].contains { $0 == (fmt, bits) }
        guard ok else { throw Failure.message("This WAV's kind isn't read here (\(bits)-bit, format \(fmt))") }
        let bps = max(bits / 8, 1)
        let frames = data.count / (bps * ch)
        func read(_ k: Int) -> Float {
            let o = data.lowerBound + k * bps
            switch (fmt, bits) {
            case (3, 32): return Float(bitPattern: UInt32(u32(o)))
            case (1, 8): return (Float(b[o]) - 128) / 128
            case (1, 16): return Float(Int16(bitPattern: UInt16(u16(o)))) / 32768
            case (1, 24): return Float(Int32(bitPattern: UInt32(u16(o) << 8 | Int(b[o + 2]) << 24)) >> 8) / 8388608
            default: return Float(Int32(bitPattern: UInt32(u32(o)))) / 2147483648
            }
        }
        var l = [Float](), r = [Float]()
        l.reserveCapacity(frames); r.reserveCapacity(frames)
        for f in 0..<frames {
            l.append(read(f * ch))
            r.append(read(f * ch + (ch > 1 ? 1 : 0)))
        }
        return SamplerSample(l: l, r: r, rate: Float(rate))
    }

    /// Stereo 32-bit float, as the desktop app writes it.
    static func writeWav(_ url: URL, _ s: SamplerSample) throws {
        let n = s.count
        var b = [UInt8]()
        b.reserveCapacity(44 + n * 8)
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { b.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { b.append(contentsOf: $0) } }
        b.append(contentsOf: Array("RIFF".utf8)); put32(UInt32(36 + n * 8))
        b.append(contentsOf: Array("WAVEfmt ".utf8)); put32(16); put16(3); put16(2)
        put32(UInt32(s.rate)); put32(UInt32(s.rate) * 8); put16(8); put16(32)
        b.append(contentsOf: Array("data".utf8)); put32(UInt32(n * 8))
        for i in 0..<n { put32(s.l[i].bitPattern); put32(s.r[i].bitPattern) }
        try Data(b).write(to: url)
    }

    /// Leading quiet cut off (2 ms kept before the first sound), at most `max` seconds kept, the end cut where it
    /// falls quiet for good.
    static func trimmed(_ l: [Float], _ r: [Float], rate: Float, max most: Float) -> SamplerSample? {
        guard r.count >= l.count, let first = l.indices.first(where: { Swift.max(abs(l[$0]), abs(r[$0])) > 0.004 }) else { return nil }
        let from = Swift.max(first - Int(rate * 0.002), 0)
        var to = Swift.min(from + Int(rate * most), l.count)
        let last = (from..<to).reversed().first { Swift.max(abs(l[$0]), abs(r[$0])) > 0.0015 } ?? (to - 1)
        to = Swift.min(last + Int(rate * 0.05), to)
        return SamplerSample(l: Array(l[from..<to]), r: Array(r[from..<to]), rate: rate)
    }

    static func noteName(_ n: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return names[((n % 12) + 12) % 12] + String(n / 12 - 1)
    }

    /// The kit as files: kit.json (the desktop app's layout) and a WAV for each pad and Keys zone.
    static func saveKit(_ e: SamplerKitState, to dir: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var pads: [[String: Any]] = []
        for (i, p) in e.pads.enumerated() {
            var file: Any = NSNull()
            if let s = p.sample {
                let f = String(format: "pad%02d.wav", i + 1)
                try? writeWav(dir.appendingPathComponent(f), s)
                file = f
            }
            let zones: [[Any]] = p.zones.map { z in
                let f = String(format: "pad%02d_n%d.wav", i + 1, z.note)
                try? writeWav(dir.appendingPathComponent(f), z.sample)
                return [z.note, f]
            }
            let seq: [[[Any]]] = p.seq.map { $0.map { [$0.on, $0.accent, $0.val] } }
            pads.append(["name": p.name, "file": file, "mode": p.mode.rawValue, "level": p.level, "pan": p.pan,
                         "pitch": p.pitch, "start": p.start, "end": p.end, "slices": p.slices, "beats": p.beats,
                         "root": p.root, "attack": p.attack, "release": p.release, "cutoff": p.cutoff, "reso": p.reso,
                         "reverse": p.reverse, "choke": p.choke, "echo": p.echo, "room": p.room, "mute": p.mute,
                         "solo": p.solo, "zones": zones, "seq": seq])
        }
        let kit: [String: Any] = ["bpm": e.bpm, "swing": e.swing, "echo_beats": e.echoBeats, "echo_fb": e.echoFb,
                                  "echo_level": e.echoLevel, "room_size": e.roomSize, "room_level": e.roomLevel,
                                  "master": e.master, "metronome": e.metronome, "pads": pads]
        let json = try JSONSerialization.data(withJSONObject: kit, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: dir.appendingPathComponent("kit.json"))
    }

    /// The kit saved last time; false if there's none (the factory kit then).
    @discardableResult
    static func loadKit(_ e: SamplerEngine, from dir: URL) -> Bool {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("kit.json")),
              let k = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = k["pads"] as? [[String: Any]] else { return false }
        func f(_ v: [String: Any], _ key: String, _ def: Float) -> Float { (v[key] as? NSNumber)?.floatValue ?? def }
        func n(_ v: [String: Any], _ key: String, _ def: Int) -> Int { (v[key] as? NSNumber)?.intValue ?? def }
        e.bpm = f(k, "bpm", 100); e.swing = f(k, "swing", 0)
        e.echoBeats = f(k, "echo_beats", 0.75); e.echoFb = f(k, "echo_fb", 0.4); e.echoLevel = f(k, "echo_level", 0.6)
        e.roomSize = f(k, "room_size", 0.6); e.roomLevel = f(k, "room_level", 0.7); e.master = f(k, "master", 0.8)
        e.metronome = (k["metronome"] as? Bool) ?? false
        for (i, v) in list.prefix(SamplerEngine.pads).enumerated() {
            var p = SamplerPad(i)
            p.name = v["name"] as? String ?? ""
            p.sample = (v["file"] as? String).flatMap { try? readWav(dir.appendingPathComponent($0)) }
            p.mode = SamplerMode(rawValue: v["mode"] as? String ?? "") ?? .oneShot
            p.level = f(v, "level", 0.8); p.pan = f(v, "pan", 0); p.pitch = f(v, "pitch", 0)
            p.start = f(v, "start", 0); p.end = f(v, "end", 1)
            p.slices = min(max(n(v, "slices", 8), 1), 64); p.beats = min(max(n(v, "beats", 8), 1), 64)
            p.root = min(max(n(v, "root", 60), 0), 127)
            p.attack = f(v, "attack", 0); p.release = f(v, "release", 0.25)
            p.cutoff = f(v, "cutoff", 1); p.reso = f(v, "reso", 0)
            p.reverse = v["reverse"] as? Bool ?? false
            p.choke = min(max(n(v, "choke", 0), 0), 4)
            p.echo = f(v, "echo", 0); p.room = f(v, "room", 0)
            p.mute = v["mute"] as? Bool ?? false; p.solo = v["solo"] as? Bool ?? false
            for z in v["zones"] as? [[Any]] ?? [] {
                if z.count == 2, let note = (z[0] as? NSNumber)?.intValue, let file = z[1] as? String,
                   let s = try? readWav(dir.appendingPathComponent(file)) {
                    p.zones.append((min(max(note, 0), 127), s))
                }
            }
            for (pi, pat) in (v["seq"] as? [[[Any]]] ?? []).prefix(SamplerPad.patterns).enumerated() {
                for (si, s) in pat.prefix(SamplerPad.steps).enumerated() where s.count == 3 {
                    p.seq[pi][si] = SamplerStep(on: s[0] as? Bool ?? false, accent: s[1] as? Bool ?? false,
                                                val: min(max((s[2] as? NSNumber)?.intValue ?? 0, -64), 64))
                }
            }
            e.pads[i] = p
        }
        return true
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
//
// Leslie: the FM-1's sound through a spinning speaker, the 1960s organ sound (Hammond + Leslie 122). The desktop
// app's leslie.rs, the same numbers. A real Leslie splits the sound: the highs go up into a spinning horn, the lows
// down into a spinning drum. As each turns, the sound comes toward you and goes away: its pitch wavers (Doppler), it
// swells and fades, and it sweeps from left to right. Two speeds, Slow ("chorale") and Fast ("tremolo"), and the
// famous part: the switch between them, where the heavy drum takes seconds to catch up with the light horn.
// Foundation only (the tests run it as it is); AudioHub feeds it the FM-1's USB sound.
import Foundation

/// The switch and the sliders: Drive (how hard the Leslie's tube amp is pushed), Level (how loud), Width (how far it
/// sweeps left and right), in percent as the desktop app's.
struct LeslieSettings: Equatable {
    var fast = false
    var drive = 30
    var level = 110
    var width = 80
    static let defaults = LeslieSettings()
}

enum LeslieSpec {
    /// Turns a second: (slow, fast). A Leslie 122: horn ~0.8 / ~6.7, drum ~0.7 / ~5.8.
    static let hornHz: (Float, Float) = (0.83, 6.7)
    static let drumHz: (Float, Float) = (0.67, 5.8)
    /// How long each takes to change speed (seconds, speeding up / slowing down): the horn is light, the drum heavy.
    static let hornTime: (Float, Float) = (0.7, 1.2)
    static let drumTime: (Float, Float) = (3.5, 5.0)
    /// Where the highs and lows split (the Leslie's crossover).
    static let crossoverHz: Float = 800
}

/// A two-pole filter (RBJ biquad), for the crossover and the cabinet's colour.
struct LeslieBiquad {
    enum Kind { case lowPass, highPass, peak }
    private var b0: Float, b1: Float, b2: Float, a1: Float, a2: Float
    private var z0: Float = 0, z1: Float = 0

    init(rate: Float, _ kind: Kind, hz: Float, q: Float, db: Float = 0) {
        let w = 2 * Float.pi * hz / rate
        let cw = cosf(w), sw = sinf(w)
        let al = sw / (2 * q)
        let g = powf(10, db / 40)
        let c: (Float, Float, Float, Float, Float, Float)
        switch kind {
        case .lowPass: c = ((1 - cw) / 2, 1 - cw, (1 - cw) / 2, 1 + al, -2 * cw, 1 - al)
        case .highPass: c = ((1 + cw) / 2, -(1 + cw), (1 + cw) / 2, 1 + al, -2 * cw, 1 - al)
        case .peak: c = (1 + al * g, -2 * cw, 1 - al * g, 1 + al / g, -2 * cw, 1 - al / g)
        }
        b0 = c.0 / c.3; b1 = c.1 / c.3; b2 = c.2 / c.3; a1 = c.4 / c.3; a2 = c.5 / c.3
    }

    @inline(__always) mutating func run(_ x: Float) -> Float {
        let y = b0 * x + z0
        z0 = b1 * x - a1 * y + z1
        z1 = b2 * x - a2 * y
        return y
    }
}

/// One spinning part: its angle, its speed (which follows the switch slowly), and the delay line the microphones read
/// it from (each hears it at its own distance: the Doppler).
struct LeslieRotor {
    var angle: Float
    var hz: Float
    private var line: [Float]
    private var at = 0

    init(rate: Float, start: Float, hz: Float) {
        angle = start
        self.hz = hz
        line = [Float](repeating: 0, count: Int(rate * 0.012) + 4)
    }

    /// Speed toward `target` (one-pole: `time` seconds to get most of the way), then one step around.
    mutating func spin(rate: Float, target: Float, time: (Float, Float)) {
        let t = target > hz ? time.0 : time.1
        hz += (target - hz) * min(1 / (t * rate), 1)
        angle = (angle + hz / rate).truncatingRemainder(dividingBy: 1)
    }

    mutating func write(_ x: Float) {
        line[at] = x
        at = (at + 1) % line.count
    }

    /// The sound `ms` milliseconds ago (between samples: linear).
    func read(rate: Float, ms: Float) -> Float {
        let n = line.count
        let pos = Float(at) + 2 * Float(n) - 1 - ms * rate / 1000
        let i = Int(pos.rounded(.down))
        let f = pos - pos.rounded(.down)
        let a = line[i % n], b = line[(i + 1) % n]
        return a + (b - a) * f
    }

    /// What a microphone at `mic` (a fraction of a turn round the cabinet) hears: the mouth's sound from as far away as
    /// it is now (base +- depth ms: the pitch rises as it comes, falls as it goes), louder the more it points at the
    /// microphone (`beam`: how narrow its beam is), plus its sound off the cabinet's back wall (the throb).
    func mic(rate: Float, mic: Float, base: Float, depth: Float, beam: Float, floor: Float) -> Float {
        let a = (angle - mic) * 2 * Float.pi
        let c = cosf(a)
        let face = powf((1 + c) * 0.5, beam)
        let direct = read(rate: rate, ms: base - depth * c) * (floor + (1 - floor) * face)
        let back = read(rate: rate, ms: base + 1.6 - depth * 0.7 * cosf(a + 2.4)) * 0.16
        return direct + back
    }
}

/// The spinning speaker as it plays (at the FM-1's rate): mono in, left and right out.
struct LeslieCabinet {
    let rate: Float
    var settings: LeslieSettings
    /// The crossover (two two-pole filters each way: steep, as the Leslie's), and the colours: the horn's honk (its
    /// throat rings near 1.5 kHz, nothing much above 6 kHz) and the wooden box's thump (near 110 Hz).
    private var lo: (LeslieBiquad, LeslieBiquad)
    private var hi: (LeslieBiquad, LeslieBiquad)
    private var honk: LeslieBiquad
    private var hornTop: LeslieBiquad
    private var boxTone: LeslieBiquad
    private(set) var horn: LeslieRotor
    private(set) var drum: LeslieRotor

    init(rate: Float, settings: LeslieSettings) {
        self.rate = rate
        self.settings = settings
        let q = Float(0.5).squareRoot()
        let l = LeslieBiquad(rate: rate, .lowPass, hz: LeslieSpec.crossoverHz, q: q)
        let h = LeslieBiquad(rate: rate, .highPass, hz: LeslieSpec.crossoverHz, q: q)
        lo = (l, l)
        hi = (h, h)
        honk = LeslieBiquad(rate: rate, .peak, hz: 1500, q: 1.4, db: 6)
        hornTop = LeslieBiquad(rate: rate, .lowPass, hz: 5500, q: 0.9)
        boxTone = LeslieBiquad(rate: rate, .peak, hz: 110, q: 1.2, db: 3)
        let fast = settings.fast
        horn = LeslieRotor(rate: rate, start: 0, hz: fast ? LeslieSpec.hornHz.1 : LeslieSpec.hornHz.0)
        drum = LeslieRotor(rate: rate, start: 0.37, hz: fast ? LeslieSpec.drumHz.1 : LeslieSpec.drumHz.0)
    }

    /// How fast the horn and the drum turn now (turns a second).
    var speeds: (horn: Float, drum: Float) { (horn.hz, drum.hz) }

    /// One sample in, left and right out (before Level: the output applies it).
    mutating func next(_ input: Float) -> (Float, Float) {
        let fast = settings.fast
        // the tube amp: a little warm grit, pushed harder with Drive (the level stays about the same)
        let d = Float(min(max(settings.drive, 0), 100)) / 100
        let g = 1 + d * 6
        let x = tanhf(input * g) / g
        // the crossover: lows to the drum, highs to the horn (steep: each hears only its own)
        var l = lo.1.run(lo.0.run(x))
        var h = hi.1.run(hi.0.run(x))
        h = hornTop.run(honk.run(h))
        l = boxTone.run(l)
        horn.spin(rate: rate, target: fast ? LeslieSpec.hornHz.1 : LeslieSpec.hornHz.0, time: LeslieSpec.hornTime)
        drum.spin(rate: rate, target: fast ? LeslieSpec.drumHz.1 : LeslieSpec.drumHz.0, time: LeslieSpec.drumTime)
        horn.write(h)
        drum.write(l)
        // two microphones either side of the cabinet (Width: how far apart; none = one microphone in front).
        // The horn: about 0.45 ms nearer and farther (its mouth swings ~15 cm), a narrow beam; the drum's scoop: a
        // little Doppler and a wide beam (it's mostly the swell and fade you hear from it).
        let spread = 0.21 * Float(min(max(settings.width, 0), 100)) / 100
        func ear(_ m: Float) -> Float {
            horn.mic(rate: rate, mic: m, base: 4, depth: 0.45, beam: 1.6, floor: 0.18) * 1.15
                + drum.mic(rate: rate, mic: m, base: 4, depth: 0.25, beam: 0.8, floor: 0.45)
        }
        // (about as loud as the sound went in)
        return (ear(-spread) * 0.95, ear(spread) * 0.95)
    }
}

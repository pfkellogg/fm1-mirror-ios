// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
//
// The desktop app's tests (sampler.rs, leslie.rs, main.rs's screen keys), the same checks.
import XCTest

final class SamplerTests: XCTestCase {
    private func eng() -> SamplerEngine {
        let e = SamplerEngine(rate: 48000)
        e.pads = SamplerKit.factory()
        return e
    }

    private func run(_ e: SamplerEngine, _ secs: Float) -> [(Float, Float)] {
        let n = Int(e.rate * secs)
        var l = [Float](repeating: 0, count: n), r = [Float](repeating: 0, count: n)
        var at = 0
        while at < n {                                  // in blocks, as the sound's thread does
            let k = min(512, n - at)
            l.withUnsafeMutableBufferPointer { lb in
                r.withUnsafeMutableBufferPointer { rb in e.render(k, lb.baseAddress! + at, rb.baseAddress! + at) }
            }
            at += k
        }
        return Array(zip(l, r))
    }

    func testAPadPlaysAndEnds() {
        let e = eng()
        e.press(0, vel: 1)
        let out = run(e, 0.2)
        XCTAssertTrue(out.contains { abs($0.0) > 0.2 })
        _ = run(e, 1.0)
        XCTAssertFalse(e.audible, "the kick ended")
    }

    func testStepsPlayInTime() {
        let e = eng()
        e.bpm = 120
        e.play()
        // pattern A: kick on 1, 7, 9: at 120 BPM a step is 125 ms
        let out = run(e, 2.0)
        func top(_ b: Int) -> Float { out[b * 480..<(b + 1) * 480].map { abs($0.0) }.max() ?? 0 }
        let hits = (0..<out.count / 480).filter { b in top(b) > 0.3 && (b == 0 ? 0 : top(b - 1)) < 0.15 }
        XCTAssertTrue((hits.first ?? 99) <= 1, "\(hits)")
        XCTAssertEqual(e.bars, 2, "two bars in two seconds")
    }

    func testALoopFollowsTheTempo() {
        let e = eng()
        e.bpm = 100
        let a = e.clipInc(13)
        e.bpm = 150
        let b = e.clipInc(13)
        XCTAssertEqual(b / a, 1.5, accuracy: 0.001)
        // made at 100 BPM, 8 beats long: plays at its own speed (44.1 kHz on 48 kHz)
        XCTAssertEqual(a, 44100.0 / 48000.0, accuracy: 0.01)
    }

    func testKeysPlayHigherNotesFaster() {
        let e = eng()
        e.press(10, note: 33, vel: 1)
        let low = e.voices.last!.inc
        e.press(10, note: 45, vel: 1)
        let high = e.voices.last!.inc
        XCTAssertEqual(high / low, 2, accuracy: 0.001)
    }

    func testHatsChokeEachOther() {
        let e = eng()
        e.press(4, vel: 1)
        _ = run(e, 0.05)
        e.press(3, vel: 1)
        _ = run(e, 0.05)
        XCTAssertTrue(e.voices.allSatisfy { $0.pad != 4 }, "the open hat was cut off")
    }

    func testWavRoundTrip() throws {
        let s = SamplerSample(l: [0, 0.5, -0.5, 0.25], r: [0.1, 0.2, 0.3, 0.4], rate: 44100)
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("sampler_test.wav")
        try SamplerFiles.writeWav(f, s)
        let t = try SamplerFiles.readWav(f)
        XCTAssertEqual(t.l, s.l)
        XCTAssertEqual(t.r, s.r)
        XCTAssertEqual(t.rate, 44100)
    }

    func testManyVoicesNeverClipHard() {
        let e = eng()
        for p in 0..<13 { e.press(p, vel: 1) }
        let out = run(e, 0.5)
        XCTAssertTrue(out.allSatisfy { abs($0.0) <= 1 && abs($0.1) <= 1 })
    }

    // (new here) the kit kept between runs comes back as it was
    func testKitRoundTrip() throws {
        let e = eng()
        e.bpm = 123
        e.pads[2].mode = .slice
        e.pads[2].seq[3][5] = SamplerStep(on: true, accent: true, val: 4)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sampler_kit_test")
        try SamplerFiles.saveKit(e.state, to: dir)
        let f = SamplerEngine(rate: 48000)
        XCTAssertTrue(SamplerFiles.loadKit(f, from: dir))
        XCTAssertEqual(f.bpm, 123)
        XCTAssertEqual(f.pads[2].mode, .slice)
        XCTAssertEqual(f.pads[2].seq[3][5], SamplerStep(on: true, accent: true, val: 4))
        XCTAssertEqual(f.pads[0].sample?.count, e.pads[0].sample?.count)
        XCTAssertEqual(f.pads[13].mode, .loop)
    }

    // (new here) a loop starts on the next bar while playing
    func testALoopStartsOnTheBar() {
        let e = eng()
        for p in e.pads.indices { e.pads[p].seq[0] = [SamplerStep](repeating: SamplerStep(), count: 16) }
        e.bpm = 120
        e.play()
        _ = run(e, 0.3)                                 // into the first bar
        e.press(13, vel: 1)
        _ = run(e, 0.5)
        XCTAssertFalse(e.voices.contains { $0.pad == 13 }, "waits for the bar")
        _ = run(e, 1.3)                                 // past 2 s: the second bar began
        XCTAssertTrue(e.voices.contains { $0.pad == 13 }, "started on the bar")
    }

    // (new here) the keyboard plays the selected pad, or C2 to D#3 the pads
    func testKeysPlayTheSelectedPad() {
        let e = eng()
        e.midi(status: 0x90, note: 45, velocity: 100, keys: .thisPad, selected: 10)
        XCTAssertEqual(e.voices.last?.pad, 10)
        XCTAssertEqual(e.voices.last?.note, 45)
        e.midi(status: 0x90, note: 37, velocity: 100, keys: .pads, selected: 10)
        XCTAssertEqual(e.voices.last?.pad, 1)
        let before = e.voices.count
        e.midi(status: 0x90, note: 60, velocity: 100, keys: .off, selected: 0)
        XCTAssertEqual(e.voices.count, before)
    }
}

final class LeslieTests: XCTestCase {
    private func tone(_ c: inout LeslieCabinet, _ hz: Float, _ secs: Float) -> [(Float, Float)] {
        let n = Int(c.rate * secs)
        return (0..<n).map { i in c.next(0.3 * sinf(2 * .pi * hz * Float(i) / c.rate)) }
    }

    func testFastSweepsLeftAndRightAboutSevenTimesASecond() {
        var c = LeslieCabinet(rate: 48000, settings: LeslieSettings(fast: true))
        let out = tone(&c, 2000, 2)
        // the left-minus-right loudness in 10 ms blocks: count its swings
        let blocks = stride(from: 0, to: out.count, by: 480).map { b in out[b..<min(b + 480, out.count)].reduce(Float(0)) { $0 + abs($1.0) - abs($1.1) } }
        let crossings = zip(blocks, blocks.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        let hz = Float(crossings) / 2 / 2
        XCTAssertTrue(hz > 5.5 && hz < 8, "\(hz)")
    }

    func testTheDrumCatchesUpSlowerThanTheHorn() {
        var c = LeslieCabinet(rate: 48000, settings: LeslieSettings(fast: false))
        c.settings.fast = true
        _ = tone(&c, 440, 1)
        let (h, d) = c.speeds
        let hornWay = (h - LeslieSpec.hornHz.0) / (LeslieSpec.hornHz.1 - LeslieSpec.hornHz.0)
        let drumWay = (d - LeslieSpec.drumHz.0) / (LeslieSpec.drumHz.1 - LeslieSpec.drumHz.0)
        XCTAssertTrue(hornWay > 0.7 && drumWay < 0.4, "horn \(hornWay) drum \(drumWay)")
    }

    func testItStaysAboutAsLoudAsTheFm1() {
        var c = LeslieCabinet(rate: 48000, settings: LeslieSettings())
        let out = tone(&c, 440, 1)
        let peak = out.reduce(Float(0)) { max($0, abs($1.0), abs($1.1)) }
        XCTAssertTrue(peak > 0.15 && peak < 0.45, "\(peak)")
    }
}

final class TrackFollowTests: XCTestCase {
    func testFeluccaKeysFollowTheSelectedTrack() {
        XCTAssertEqual(TrackFollow.channel(choice: TrackFollow.selected, felucca: true), 16)
        XCTAssertEqual(TrackFollow.channel(choice: TrackFollow.selected, felucca: false), 1)
        XCTAssertEqual(TrackFollow.channel(choice: 2, felucca: true), 2)
        XCTAssertEqual(TrackFollow.channel(choice: 10, felucca: false), 10)
        XCTAssertTrue(TrackFollow.isFelucca(info: "FELUCCA SLOOP 2.8.5"))
        XCTAssertFalse(TrackFollow.isFelucca(info: "ERIK37"))
        XCTAssertFalse(TrackFollow.isFelucca(info: nil))
    }
}

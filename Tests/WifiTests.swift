// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
//
// The FM-1 over Wi-Fi: the desktop app's src/wifi.rs tests, the same checks, and a few more.
import XCTest

final class WifiTests: XCTestCase {
    private func feed(_ s: inout WifiStream, _ d: [UInt8], _ got: inout [[UInt8]]) -> WifiStream.Got {
        var out: [[UInt8]] = []
        let r = s.feed(d) { out.append($0) }
        got += out
        return r
    }

    func testPairingAnswers() {
        for st in UInt8(0)...2 {
            XCTAssertEqual(WifiWire.pairAnswer(Fm1Base.frame(WifiWire.pair, [st])), st)
        }
        XCTAssertNil(WifiWire.pairAnswer(Fm1Base.frame(0x50, [1])))           // (a hello: not a pairing answer)
        XCTAssertNil(WifiWire.pairAnswer([0, 0, 0xF0, 1, 0xF7]))               // (a numbered mirror datagram)
        XCTAssertNil(WifiWire.pairAnswer(Fm1Base.frame(WifiWire.pair, [1, 0])))   // (the code's frame, not an answer)
        var bad = Fm1Base.frame(WifiWire.pair, [1])
        bad[bad.count - 2] ^= 1                                                // (checksum spoiled)
        XCTAssertNil(WifiWire.pairAnswer(bad))
    }

    func testTheCodeGoesOutLittleEndian() {
        guard let (command, body) = Fm1Base.parse(WifiWire.code(4321)) else { return XCTFail("no frame") }
        XCTAssertEqual(command, 0x58)
        XCTAssertEqual(body, [0xE1, 0x10])                                     // (4321 = 0x10E1)
    }

    func testWholeMessagesAcrossDatagramsGapsAndRepeats() {
        var s = WifiStream()
        var got: [[UInt8]] = []
        XCTAssertEqual(feed(&s, [0, 0, 0xF0, 1, 2], &got), .fine)
        XCTAssertEqual(feed(&s, [1, 0, 3, 0xF7, 0xF0, 9], &got), .fine)
        XCTAssertEqual(feed(&s, [1, 0, 3, 0xF7], &got), .again)
        XCTAssertEqual(feed(&s, [3, 0, 8, 0xF7, 0xF0, 5, 0xF7], &got), .gap(1))   // (2 lost: the F0 9.. is gone)
        XCTAssertEqual(got, [[0xF0, 1, 2, 3, 0xF7], [0xF0, 5, 0xF7]])
        XCTAssertEqual(s.lost, 1)
        XCTAssertEqual(s.dups, 1)
    }

    func testAMessageAcrossThreeDatagrams() {
        var s = WifiStream()
        var got: [[UInt8]] = []
        _ = feed(&s, [7, 0, 0xF0, 1], &got)
        _ = feed(&s, [8, 0, 2, 3], &got)
        _ = feed(&s, [9, 0, 4, 0xF7, 0xF0, 6, 0xF7], &got)
        XCTAssertEqual(got, [[0xF0, 1, 2, 3, 4, 0xF7], [0xF0, 6, 0xF7]])
    }

    func testNumbersWrapAround() {
        var s = WifiStream()
        var got: [[UInt8]] = []
        XCTAssertEqual(feed(&s, [0xFF, 0xFF, 0xF0, 1], &got), .fine)
        XCTAssertEqual(feed(&s, [0, 0, 2, 0xF7], &got), .fine)
        XCTAssertEqual(feed(&s, [0xFF, 0xFF, 0xF0, 1], &got), .again)
        XCTAssertEqual(got, [[0xF0, 1, 2, 0xF7]])
    }

    func testTheFm1RestartedCountsFromZeroAgain() {
        var s = WifiStream()
        var got: [[UInt8]] = []
        _ = feed(&s, [0x30, 0x75, 0xF0, 1, 0xF7], &got)            // 30000
        s.reset()                                                  // (it asked to pair again)
        XCTAssertEqual(feed(&s, [0, 0, 0xF0, 2, 0xF7], &got), .fine)
        XCTAssertEqual(got, [[0xF0, 1, 0xF7], [0xF0, 2, 0xF7]])
        // no reset (a pairing answer missed): "copies" until it's plain the numbers started again
        var t = WifiStream()
        _ = feed(&t, [0x30, 0x75, 0xF0, 1, 0xF7], &got)
        var n = 0
        while feed(&t, [UInt8(n & 255), UInt8(n >> 8), 0xF0, 3, 0xF7], &got) == .again { n += 1 }
        XCTAssertEqual(n, 32)
        XCTAssertEqual(feed(&t, [UInt8((n + 1) & 255), UInt8((n + 1) >> 8), 0xF0, 4, 0xF7], &got), .fine)
    }

    func testAGapDropsOnlyThePartInHand() {
        var s = WifiStream()
        var got: [[UInt8]] = []
        _ = feed(&s, [0, 0, 0xF0, 1, 0xF7, 0xF0, 2], &got)
        XCTAssertEqual(feed(&s, [5, 0, 3, 0xF7, 0xF0, 4, 0xF7], &got), .gap(4))
        XCTAssertEqual(got, [[0xF0, 1, 0xF7], [0xF0, 4, 0xF7]])
    }

    func testWhatGoesOutTwice() {
        XCTAssertTrue(WifiWire.twice([0x80, 60, 0]))              // note off
        XCTAssertTrue(WifiWire.twice([0x91, 60, 0]))              // note on at 0
        XCTAssertFalse(WifiWire.twice([0x90, 60, 100]))
        XCTAssertTrue(WifiWire.twice([0xB0, 123, 0]))             // all notes off
        XCTAssertTrue(WifiWire.twice([0xB0, 120, 0]))             // all sound off
        XCTAssertFalse(WifiWire.twice([0xB0, 7, 100]))
        XCTAssertTrue(WifiWire.twice(Fm1Base.ask(2)))             // a short SysEx
        XCTAssertTrue(WifiWire.twice(WifiWire.code(1234)))
        XCTAssertFalse(WifiWire.twice([0xF0] + [UInt8](repeating: 1, count: 30) + [0xF7]))   // a long one
        XCTAssertFalse(WifiWire.twice([0]))                       // the keep-alive
    }

    func testKeysAsPlainMidi() {
        XCTAssertEqual(WifiWire.bytes(ump: 0x2093_3C64), [0x93, 60, 100])
        XCTAssertEqual(WifiWire.bytes(ump: 0x20C5_0700), [0xC5, 7])           // program change: two bytes
        XCTAssertNil(WifiWire.bytes(ump: 0x3001_0203))                        // (SysEx: not a key)
    }
}

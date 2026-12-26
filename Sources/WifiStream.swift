// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import Foundation

/// The FM-1 over Wi-Fi, the parts with no network in them (so the tests run them): the pairing answers, whole messages
/// out of the FM-1's numbered datagrams, and which messages go out twice. The same as the Android app's Fm1Wifi.java
/// and the desktop app's src/wifi.rs (fm1-base docs/wifi/REMOTE.md).
enum WifiWire {
    /// The pairing command (fm1-base device/wifi_remote.c WR_PAIR).
    static let pair = UInt8(0x58)

    /// A datagram that is a pairing answer (the only datagrams an FM-1 sends a device it hasn't paired): its status,
    /// 0 a code is shown (hold PLAY or send it), 1 paired, 2 wrong code. Nil for anything else.
    static func pairAnswer(_ d: [UInt8]) -> UInt8? {
        guard d.first == 0xF0, let (command, body) = Fm1Base.parse(d), command == pair, body.count == 1 else { return nil }
        return body[0]
    }

    /// The code the FM-1's screen shows (0..9999), as sent for pairing (little-endian).
    static func code(_ n: Int) -> [UInt8] { Fm1Base.frame(pair, [UInt8(n & 255), UInt8(n >> 8 & 255)]) }

    /// Sent twice: a note's release (note off, note on at 0, all notes / sound off: a lost one leaves a note on) and a
    /// short SysEx (the mirror's requests, the remote's presses, the code: the FM-1 does a remote seq once). Not the
    /// long ones (an update's blocks), not the keep-alive byte.
    static func twice(_ m: [UInt8]) -> Bool {
        guard m.count >= 2 else { return false }
        if m[0] == 0xF0 { return m.count <= 24 }
        switch m[0] & 0xF0 {
        case 0x80: return true
        case 0x90: return m.count >= 3 && m[2] == 0
        case 0xB0: return m[1] == 120 || m[1] == 123
        default: return false
        }
    }

    /// A MIDI 1.0 channel voice message (a Universal MIDI Packet word, type 2) as plain bytes, for a datagram.
    static func bytes(ump w: UInt32) -> [UInt8]? {
        guard w >> 28 == 0x2 else { return nil }
        let status = UInt8((w >> 16) & 0xFF), d1 = UInt8((w >> 8) & 0x7F), d2 = UInt8(w & 0x7F)
        guard status >= 0x80, status < 0xF0 else { return nil }
        let kind = status & 0xF0
        return kind == 0xC0 || kind == 0xD0 ? [status, d1] : [status, d1, d2]
    }
}

/// Whole messages from the FM-1's numbered datagrams: each starts with a 16-bit number (little-endian, one more each),
/// then its slice of the F0..F7 stream (a message may span two or more). A gap in the numbers: the message being put
/// together is dropped (the caller asks for the whole screen again); a number already had (the radio sent it again):
/// ignored.
struct WifiStream {
    enum Got: Equatable {
        case fine
        case gap(Int)       // this many datagrams missing before this one
        case again          // one already had
    }

    private var next: UInt16?
    private var sysex = SysexAssembler()
    /// Copies in a row: many means the FM-1 started counting again (it restarted), not the radio repeating itself.
    private var copies = 0

    /// Datagrams lost and had twice (for testing and the log).
    private(set) var lost = 0, dups = 0

    /// Starts counting again (the FM-1 restarted, or paired again: its numbers start over).
    mutating func reset() {
        next = nil
        copies = 0
        sysex.reset()
    }

    /// Feeds one datagram; whole messages go to `out`.
    mutating func feed(_ d: [UInt8], _ out: ([UInt8]) -> Void) -> Got {
        guard d.count >= 2 else { return .fine }
        let n = UInt16(d[0]) | UInt16(d[1]) << 8
        var got = Got.fine
        if let want = next {
            let ahead = n &- want
            if ahead >= 0x8000 && copies < 32 {
                copies += 1
                dups += 1
                return .again
            }
            if ahead != 0 && ahead < 0x8000 {
                lost += Int(ahead)
                sysex.reset()
                got = .gap(Int(ahead))
            } else if ahead >= 0x8000 {
                sysex.reset()                       // (counting from somewhere else now: what was in hand is spoiled)
                got = .gap(0)
            }
        }
        copies = 0
        next = n &+ 1
        sysex.feed(Array(d[2...]), out)
        return got
    }
}

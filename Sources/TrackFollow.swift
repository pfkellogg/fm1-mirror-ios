// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import Foundation

/// Which MIDI channel the keyboard plays the FM-1 on (as the desktop app's on-screen keys, 1.3.69).
///
/// A Felucca-family firmware (SLOOP, Felucca, Skiff, JIANT…) gives channel 1 to track 1 and plays any channel no track
/// owns on the track SELECTED on the FM-1 (GLO > MIDI > OTHER), as the FM-1's own keys and an outside keyboard do:
/// there "Selected track" sends on channel 16, so the keys follow the track picked on the FM-1. Every other firmware
/// listens on channel 1. Track 1, 2, 3 and Drums (channel 1, 2, 3, 10) stay as they were.
enum TrackFollow {
    /// The picker's "Selected track (follows the FM-1)".
    static let selected = 0

    /// `choice`: 0 = the selected track, else the channel picked (1-16). `felucca`: the firmware answered as a
    /// Felucca-family one ("FELUCCA SLOOP 2.8.5"...).
    static func channel(choice: Int, felucca: Bool) -> Int {
        if choice == selected { return felucca ? 16 : 1 }
        return min(max(choice, 1), 16)
    }

    /// The firmware's own answer to Codec.askInfo starts with FELUCCA on the whole family.
    static func isFelucca(info: String?) -> Bool { info?.hasPrefix("FELUCCA") ?? false }
}

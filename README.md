# FM-1 Big Screen for iPad and iPhone

*Formerly called FM-1 Mirror: same app, new name.*

☕ If this helps you make music, you can [buy me a coffee on Ko-fi](https://ko-fi.com/aikellogg).

The M-VAVE FM-1's tiny 1.54-inch screen, **big on an iPad or iPhone**, live, over USB or **Bluetooth**, with the
**spyglass**: the note or chord you play on the FM-1's keys, its pitch to one decimal, the notes on a grand staff, how
hard you hit the key, and the sound playing.

The iOS sibling of [FM-1 Big Screen](https://github.com/pfkellogg/fm1-mirror) (Mac, Windows, Linux) and
[FM-1 Big Screen + Spyglass](https://github.com/pfkellogg/fm1-mirror-spyglass-android) (Android), and the same messages.

<p><img src="docs/ipad.png" alt="FM-1 Big Screen on an iPad" height="420"> <img src="docs/iphone.png" alt="FM-1 Big Screen on an iPhone" height="420"></p>

One app for both iPad and iPhone.

**Not on the App Store yet.** It's free and open source: you can put it on your own iPad or iPhone with a Mac and
Xcode (see *Install it yourself, free*). Built and tested in Apple's simulator with a recording of a real FM-1; it
hasn't been tried with a real FM-1 on a real iPad or iPhone yet, so tell us how it goes (open an issue).

## New in 1.4.0: the Slot Editor

SLOOP keeps four sounds of your own in the FM-1, in four slots: USR1 to USR4 (USR means user). Now you can change them on an iPad or iPhone, with the same code as the Mac, Windows, Linux and Android apps.

<p><img src="docs/slots-ipad.png" alt="The Slot Editor on an iPad" height="420"> <img src="docs/slots-iphone.png" alt="The Slot Editor on an iPhone" height="420"></p>

1. Connect an FM-1 with [SLOOP](https://github.com/isod89/sloop-fm1) by its USB cable. (Not over Bluetooth or Wi-Fi yet.)
2. Tap **Slots** in the bar (the wave with a plus), then a slot.
3. Press play and tap effects, as many together as you like. You hear it on the iPad or iPhone at once; nothing is written yet. **Before** and **After** compare.
4. **Save in USR** puts it in the FM-1 and checks every bit. **Undo** brings back what was there, even another day, on the device that changed it.

- **Places:** Canyon, Cathedral, Taj Mahal, Arena, Small club, Woodstock, Under water, Old radio, Backwards.
- **Seventeen music styles**, one key plays the rhythm: Reggae, Reggaeton, Salsa, Tango, Bolero, Waltz, Disco, Rap, R&B, Soul, Jazz, Country, Honky-tonk, Rockabilly, Heavy metal, Chamber music, Opera.
- **Studio Effects and guitars**, with their sliders, and nine knobs.
- **Put another sound here:** the AIK Grand Piano, the Sitar, eight real birds (a key each), or a sound file of yours. The app makes it fit. They're in the app, no download (who made them: `Resources/SlotSounds/CREDITS.md`).
- **Record the FM-1:** all its tracks together become one sound in one slot.

**Tested in Apple's simulator only**, iPad and iPhone, with a simulated FM-1: a sound put in, changed, saved, checked and undone. Not tried yet on a real iPad or iPhone, nor recording a real FM-1 there. Save your FM-1's sounds first (a backup), and tell us how it goes (open an issue). Only on the computer for now: *Who plays together?*, *Play it on the FM-1* and the map of the FM-1's memory.

Thanks to isod89 for SLOOP.

## New in 1.2.0

Three things from the Mac, Windows and Linux app (1.3.69), now on iPad and iPhone too:

- **Keys follow the track you pick on the FM-1.** On SLOOP and the rest of the Felucca family (Felucca, Skiff, JIANT...), **Plays FM-1 track** now starts on **Selected track (follows the FM-1)**: your keyboard plays whichever track is selected on the FM-1 itself (it sends on channel 16, which those firmwares give to the selected track: GLO > MIDI > OTHER). Other firmware: channel 1, as before. Track 1, 2, 3 and Drums are still there.
- **Sampler** (the new button in the bar): 16 big pads, full screen over the app (the FM-1's screen never shrinks; Close brings it back). Each pad plays One-shot, Loop (in time with the tempo, starting on the bar), Slice (cut into equal pieces) or Keys (up and down the keyboard). A factory kit made in the app (drums, bass, stab, pad, a loop and its slices), 16 steps x 4 patterns (A to D, they change at the end of the bar) with swing, accents and step recording, a mixer (level, pan, mute, solo, echo and room for each pad), a ping-pong echo, a room, a click. **Record & Kit** records the FM-1's USB sound into a pad (free, or 1, 2 or 4 bars as a loop), and **Auto-sample** plays the FM-1's selected track note by note and records each note into a Keys pad, so that pad plays the FM-1's sound up and down your keyboard. The FM-1's keys and your keyboard play the selected pad (or C2 to D#3 play the 16 pads). The kit is kept for next time; your sounds are in the Files app (On My iPad > FM-1 Big Screen > Sampler > sounds): put WAV files there, or **Load a sound...**
- **Leslie** (the fan button): the FM-1's sound through a spinning speaker, the 1960s organ sound. Highs in a spinning horn, lows in a spinning drum, two microphones; **Slow / Fast**, the heavy drum catching up a few seconds after the horn; **Drive**, **Level**, **Width**, all remembered. It plays on the iPad's or iPhone's sound. Best heard alone: the FM-1's own output stays dry (plain) and hides the spin, so turn the FM-1's own output down.

Recording, Auto-sample and the Leslie need the FM-1's sound, which comes in over the **USB cable** (Bluetooth carries no sound); the app asks once to hear sound inputs. When the iPad or iPhone can't hear the FM-1, it says so and everything else keeps working. Built and tested in Apple's simulator (the sound engines have tests); not yet tried with a real FM-1 on a real iPad or iPhone.

## New in 1.1.1

Finds the FM-1 every time: if MIDI wasn't ready when the app opened, the app used to never find the FM-1 or your keyboard until it was closed and opened again. Now it tries again every second.

## What you need

- An FM-1 running a **Big Screen** firmware (see FM-1 Big Screen's README), or firmware built on Charles Vestal's fm1-base with its own mirror turned on (Polly, LOOM-8 0.13 to 0.18.2 and others; LOOM-8 0.19 and later has its mirror off), which the app understands too. The spyglass works with any firmware.
- **USB:** an iPad or iPhone with USB-C and a USB-C cable, or, with Lightning, Apple's *Lightning to USB 3 Camera
  Adapter* (the one with a charging port).
- **Bluetooth:** tap **Bluetooth** and connect the FM-1 (for example *FM1 Community_BLE*) on Apple's Bluetooth MIDI
  page. The FM-1 takes one Bluetooth connection at a time.
- For the spyglass to see the FM-1's own keys, turn on **KEY OUT** on the FM-1 (SEQ, page 6/8 MIDI TRACK, K4).
- **Wi-Fi** (test build): a firmware built with Wi-Fi, see *Over Wi-Fi* below.
- iOS / iPadOS 17 or newer.

## Using it

The screen and the spyglass sit side by side (landscape) or one above the other (portrait). The bar has
**Bluetooth**, **Keys** (a USB keyboard that plays the FM-1 through the iPad or iPhone, Auto takes the
first one there is; **Plays FM-1 track** picks the track selected on the FM-1 (new in 1.2.0), or Track 1, 2, 3 or Drums: on SLOOP that's channel 1, 2, 3 or 10, new in 1.1.0), **Sampler**, **Slots** (the Slot Editor, new in 1.4.0) and **Leslie** (new in 1.2.0), the **look** (Color, Bright color, Yellow on black, White on black, Black on white), **Smooth**
(4 times bigger with Lanczos and a light sharpening: smooth, crisp letters) and **Spyglass** (shows or hides it). The
spyglass follows the keyboard and the FM-1's own keys.

## Over Wi-Fi (iPhone and iPad, test build)

**New on the `wifi` branch, not released yet.** No cable and no router: the FM-1 makes its own Wi-Fi network, and the
iPad or iPhone joins it. It needs a firmware built with Wi-Fi. The first one is **BIG SCREEN CLASSICAL WI-FI 1.0**, a
test release: [download it here](https://github.com/pfkellogg/fm1-base-wifi/releases/tag/classical-wifi-1.0). It's
built on fm1-base by Charles Vestal, with the Wi-Fi of Henri David
([pull request #132](https://github.com/charlesvestal/fm1-base/pull/132)). Built and tested in Apple's simulator (the
pairing and the datagrams have tests); not yet tried with a real FM-1 on a real iPad or iPhone.

1. Switch the FM-1 on. For a minute, the bottom of its screen shows its network's name (**WI-FI FM1-** and four
   characters) and an 8-digit **PASSWORD**. Hold PLAY for 2 seconds to show them again.
2. On the iPad or iPhone, join that network with that password: **Settings › Wi-Fi**, or tap **Wi-Fi** in the app's
   bar and type them (iOS then asks once to **Join**; see below). iOS may say the network has no internet: that's
   right, stay on it. The first time, the app asks to find devices on your **local network**: tap **Allow**.
3. The FM-1 shows **WI-FI: HOLD PLAY** and the app says, big and out loud, **Hold PLAY on the FM-1 for 2 seconds**.
   Hold PLAY for 2 seconds: this iPad or iPhone is let in (a quick press still plays the music, so a stray device on
   the network can't take PLAY away mid-set). Until then the FM-1 takes nothing from it. (Or type the code shown
   under it in the app's box and tap **Connect**.)
4. A small **green light marked Wi-Fi** beside the FM-1's screen says the screen comes over Wi-Fi. A keyboard plugged
   into the iPad or iPhone plays the FM-1 over Wi-Fi too.

**A USB cable always wins over Wi-Fi:** plug the FM-1 in and the app moves over to the cable; unplug it and it goes
back to Wi-Fi. Switched off and on, the FM-1 forgets the devices it let in: iOS joins its network again by itself,
and the app asks you to hold PLAY again.

Every key release is sent twice, and the FM-1 lets go of every key if the app goes quiet for 3 seconds, so a lost
message can't leave a note ringing. The FM-1's own sound doesn't come over Wi-Fi, so recording into the Sampler and
the Leslie still need the USB cable.

**Joining from the app's Wi-Fi box** needs Apple's *Hotspot Configuration* capability, which only a paid Apple
Developer account can sign. A build made with a free Apple ID (see below) leaves it out: the box then says to join in
**Settings › Wi-Fi**, and everything else works the same. With a paid account, set `WIFI_JOIN_ENTITLEMENTS:
Resources/WifiJoin.entitlements` in `project.yml` and run `xcodegen generate` again.

## Install it yourself, free

You need a Mac with Xcode (free from the Mac App Store), your free Apple ID, and a USB cable to your iPad or iPhone.

1. Download the source from the [latest release](https://github.com/pfkellogg/fm1-mirror-ios/releases/latest) and unzip it.
2. In Terminal, in that folder: `brew install xcodegen`, then `xcodegen generate`, then `open FM1Mirror.xcodeproj`.
3. In Xcode: click the project, then **Signing & Capabilities**: pick your own Apple ID as the **Team**, and change
   the **Bundle Identifier** to something of your own (for example `com.yourname.fm1-big-screen`).
4. Plug in your iPad or iPhone, pick it at the top of Xcode, and press **Run** (▶). The first time, turn on
   **Developer Mode** on the iPad or iPhone (Settings, Privacy & Security), and trust your Apple ID there
   (Settings, General, VPN & Device Management).

With a free Apple ID the app works for **7 days**; then press Run again to renew it.

## Building

    brew install xcodegen
    xcodegen generate
    open FM1Mirror.xcodeproj

`project.yml` is the project; `Sources/` the app (SwiftUI, CoreMIDI, AVAudioEngine for the Sampler and the Leslie);
`Tests/` the sound engines' and Wi-Fi's tests (`xcodebuild test -scheme FM1Mirror -destination 'platform=iOS Simulator,name=iPhone 17'`).
Test builds open the Sampler at once with `-sampler` (`-sampler-play` starts the steps, `-sampler-tab Steps` picks a section). The simulator can't see USB or Bluetooth MIDI
devices, so test builds have two demos with a recording of a real FM-1 (Erik37 + Big Screen,
`Resources/Demo/erik37.syx`): `-demo` plays it straight into the mirror; `-demo-midi` makes a pretend FM-1 and a
pretend keyboard (virtual MIDI ports) so the whole CoreMIDI path runs, the keyboard bridge too. A look can be set
from the command line: `-look "Yellow on black"`. `tools/glyphs_to_swift.py` makes
`Sources/StaffGlyphs.swift` (Noto Music outlines, SIL OFL) from the Android app's StaffGlyphs.java.

The Slot Editor's core is the desktop app's Rust code (`slots/`), already built in `Frameworks/Slots.xcframework`, so
Xcode needs no Rust. After a change in `slots/`: `tools/build_slots.sh`. In test builds `-demo-midi -slots -slots-walk`
opens the Slot Editor with the pretend FM-1 and uses it from start to finish, printing each step; add
`-no-sound-device` if the simulator hangs with your Mac's sound box.

Not yet in this version: Big Knobs and Key Lights (in the desktop and Android apps), the waveform, and installing Big Screen.

## License

GPL-3.0 (see LICENSE), like the desktop and Android apps. Copyright (C) 2026 Patrick F. Kellogg (AIKellogg).
If you build on this code, keep it under the GPL, keep this copyright notice and share your source.
The music glyphs in `Sources/StaffGlyphs.swift` are outlines from Noto Music (SIL Open Font License).

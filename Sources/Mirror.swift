// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMIDI
import Foundation
import SwiftUI
import UIKit

/// The FM-1 over CoreMIDI (USB through a camera adapter or USB-C, or Bluetooth MIDI once paired: both look the same
/// here), or over its own Wi-Fi (Fm1Wifi: only while no FM-1 is on USB, USB always wins), its screen, the sound it
/// says it's playing, and the notes played on its own keys.
@MainActor
final class Mirror: ObservableObject {
    enum State: Equatable {
        case noFm1                  // nothing that looks like an FM-1
        case waiting(String)        // an FM-1, but no screen yet (the name of its port)
        case showing(String)
    }

    @Published private(set) var state: State = .noFm1
    @Published private(set) var image: CGImage?
    @Published private(set) var sound: String?
    @Published private(set) var firmware: String?
    /// What the spyglass shows: the notes (sorted), a chord's name, the last velocity; nil = nothing played yet.
    @Published private(set) var shownNotes: [Int]?
    @Published private(set) var shownChord: String?
    @Published private(set) var shownVelocity = 0

    @AppStorage("look") var lookName = Codec.Look.color.rawValue { didSet { redraw() } }
    @AppStorage("smooth") var smooth = true { didSet { redraw() } }
    /// The keyboard that plays the FM-1 through this app: "auto" (the first that isn't an FM-1), "off", or its name.
    @AppStorage("keys") var keysChoice = "auto" { didSet { scan(force: true) } }
    /// The FM-1 track the keyboard plays: 0 = the track selected on the FM-1 (new in 1.2.0: channel 16 on SLOOP and
    /// the rest of the Felucca family, channel 1 on other firmware, see TrackFollow), or its MIDI channel (on SLOOP
    /// channel 1, 2, 3 = tracks 1, 2, 3; 10 = the drums).
    @AppStorage("track") var trackChannel = TrackFollow.selected { didSet { followTrack() } }
    /// The firmware answered as one of the Felucca family (SLOOP, Felucca, Skiff, JIANT…).
    @Published private(set) var felucca = false
    /// Keyboards (MIDI sources that aren't an FM-1) and the one playing it now.
    @Published private(set) var keyboards: [String] = []
    @Published private(set) var keyboard: String?
    var look: Codec.Look { Codec.Look(rawValue: lookName) ?? .color }

    private var pixels = [UInt16](repeating: 0, count: Codec.size * Codec.size)
    private var dirty = false
    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var sources: [MIDIEndpointRef] = []
    private var keysSource: MIDIEndpointRef = 0
    /// The keyboard's way to the FM-1 (and the Sampler's Auto-sample notes): safe from any thread.
    let bridge = Bridge()
    private var destinations: [MIDIEndpointRef] = []
    private var portName = ""
    private var helloCount = 0
    /// Charles Vestal's mirror (Fm1Base: fm1-base firmware with mirror = true): it answered, so it's kept on.
    private var baseOn = false
    private var asked = false
    private var timer: Timer?
    private var frameTimer: Timer?
    private var held: [Int: Int] = [:]          // note -> velocity
    private var lastUp = Date.distantPast
    private var pairTimer: Timer?

    // ---- Wi-Fi

    /// The FM-1 over its own Wi-Fi, while this iPad or iPhone is on its network and no FM-1 is on USB.
    @Published private(set) var wifi: Fm1Wifi?
    /// The FM-1 wants this device let in (hold PLAY 2 s, or the code its screen shows); the last code was wrong.
    @Published private(set) var pairAsk = false
    @Published private(set) var pairWrong = false
    /// The pairing box is up (ContentView); "Not now" keeps it down a minute.
    @Published var pairShown = false
    /// The FM-1's network, as the person typed it in the Wi-Fi box (saved; iOS joins it again by itself).
    @AppStorage("wifiName") var wifiName = ""
    @AppStorage("wifiPassword") var wifiPassword = ""
    private var pairQuietUntil = Date.distantPast
    private var pairSaid = false
    private var wifiHeard = Date.distantPast
    private var wifiLookedAt = Date.distantPast
    private let voice = AVSpeechSynthesizer()
    /// The screen comes over Wi-Fi (the green lamp beside it).
    var overWifi: Bool { wifi != nil && state != .noFm1 }

    init() {
        connect()
        scan()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.frame() }
        }
    }

    /// The MIDI connection. Made again every second while it failed: CoreMIDI can refuse the first try,
    /// and before, the app then never found the FM-1 or the keys until it was restarted.
    private func connect() {
        guard MIDIClientCreateWithBlock("FM-1 Big Screen" as CFString, &client, { [weak self] _ in
            Task { @MainActor in self?.scan() }       // something was plugged in, paired or let go
        }) == noErr, client != 0 else { client = 0; return }
        let receiver = Receiver(), bridge = self.bridge
        MIDIOutputPortCreate(client, "to FM-1" as CFString, &outPort)
        bridge.outPort = outPort
        MIDIInputPortCreateWithProtocol(client, "from FM-1 and the keys" as CFString, ._1_0, &inPort) { list, refCon in
            let fromKeys = refCon == Mirror.keysTag
            if fromKeys { bridge.forward(list) }            // straight on to the FM-1, on CoreMIDI's thread
            Receiver.eachWord(list) { w in                  // and the Sampler's pads, while it's open
                guard w >> 28 == 0x2 else { return }
                let status = UInt8((w >> 16) & 0xFF)
                if status & 0xE0 == 0x80 { AudioCore.shared.midi(status: status, note: Int((w >> 8) & 0x7F), velocity: Int(w & 0x7F)) }
            }
            let parsed = fromKeys ? Receiver.notes(list) : receiver.parse(list)
            if parsed.sysex.isEmpty && parsed.notes.isEmpty { return }
            if !fromKeys { for m in parsed.sysex { SlotsEngine.take(m) } }   // the Slot Editor's answers, while it's open
            Task { @MainActor [weak self] in self?.take(parsed) }
        }
    }

    // ---- finding the FM-1

    private static func name(_ e: MIDIEndpointRef) -> String {
        var device = "", entity = "", endpoint = ""
        var s: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(e, kMIDIPropertyName, &s) == noErr, let v = s?.takeRetainedValue() { endpoint = v as String }
        var ent = MIDIEntityRef()
        if MIDIEndpointGetEntity(e, &ent) == noErr {
            if MIDIObjectGetStringProperty(ent, kMIDIPropertyName, &s) == noErr, let v = s?.takeRetainedValue() { entity = v as String }
            var dev = MIDIDeviceRef()
            if MIDIEntityGetDevice(ent, &dev) == noErr,
               MIDIObjectGetStringProperty(dev, kMIDIPropertyName, &s) == noErr, let v = s?.takeRetainedValue() {
                device = v as String
            }
        }
        return [device, entity, endpoint].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// This port is a Bluetooth one (too slow for the Slot Editor: a slot would take minutes).
    private static func overBluetooth(_ e: MIDIEndpointRef) -> Bool {
        var ent = MIDIEntityRef(), dev = MIDIDeviceRef()
        var s: Unmanaged<CFString>?
        guard MIDIEndpointGetEntity(e, &ent) == noErr, MIDIEntityGetDevice(ent, &dev) == noErr,
              MIDIObjectGetStringProperty(dev, kMIDIPropertyDriverOwner, &s) == noErr, let v = s?.takeRetainedValue() else { return false }
        return (v as String).localizedCaseInsensitiveContains("bluetooth")
    }

    /// Which source a message came from (MIDIPortConnectSource's refCon).
    nonisolated(unsafe) static let fm1Tag = UnsafeMutableRawPointer(bitPattern: 1)
    nonisolated(unsafe) static let keysTag = UnsafeMutableRawPointer(bitPattern: 2)

    private func scan(force: Bool = false) {
        var src: [MIDIEndpointRef] = [], dst: [MIDIEndpointRef] = [], found = ""
        var keyNames: [String] = [], keyEnds: [MIDIEndpointRef] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let e = MIDIGetSource(i)
            let n = Mirror.name(e)
            if Codec.isFm1(n) {
                src.append(e); if found.isEmpty { found = n }
            } else if !n.isEmpty && !keyNames.contains(n) {
                keyNames.append(n); keyEnds.append(e)
            }
        }
        // the keyboard: the one chosen, or with "auto" the first there is
        let pick = keysChoice == "off" ? nil : keysChoice == "auto" ? keyEnds.first
            : keyNames.firstIndex(of: keysChoice).map { keyEnds[$0] }
        keyboards = keyNames
        if pick ?? 0 != keysSource {
            if keysSource != 0 { MIDIPortDisconnectSource(inPort, keysSource) }
            keysSource = pick ?? 0
            if keysSource != 0 { MIDIPortConnectSource(inPort, keysSource, Mirror.keysTag) }
            keyboard = pick.map { keyNames[keyEnds.firstIndex(of: $0)!] }
        }
        for i in 0..<MIDIGetNumberOfDestinations() {
            let e = MIDIGetDestination(i)
            if Codec.isFm1(Mirror.name(e)) { dst.append(e) }
        }
        bridge.setTargets(dst, cable: !dst.isEmpty && !dst.contains(where: Mirror.overBluetooth))
        if !src.isEmpty && !dst.isEmpty && wifi != nil { closeWifi() }   // plugged in while on Wi-Fi: USB always wins
        followTrack()
        #if DEBUG
        print("scan: \(MIDIGetNumberOfSources()) sources, \(MIDIGetNumberOfDestinations()) destinations; FM-1:",
              src.count, dst.count, found)
        #endif
        if src == sources && dst == destinations && !force { return }
        #if DEBUG
        if portName == "FM1 Demo" { return }
        #endif
        for e in sources { MIDIPortDisconnectSource(inPort, e) }
        for e in src { MIDIPortConnectSource(inPort, e, Mirror.fm1Tag) }
        sources = src
        destinations = dst
        portName = found
        helloCount = 0
        asked = false
        baseOn = false
        if (src.isEmpty || dst.isEmpty) && wifi != nil {
            portName = wifiPortName                         // (on Wi-Fi: it says what it has itself)
        } else if src.isEmpty || dst.isEmpty {
            state = .noFm1
            firmware = nil
            felucca = false
            followTrack()
            sound = nil
        } else {
            state = .waiting(found)
            tick()
        }
    }

    private func send(_ bytes: [UInt8]) {
        if destinations.isEmpty { wifi?.send(bytes); return }
        Mirror.sysex(bytes, to: destinations)
    }

    /// A SysEx message to each of these ports.
    nonisolated static func sysex(_ bytes: [UInt8], to targets: [MIDIEndpointRef]) {
        for d in targets {
            // MIDISendSysex sends from our buffer and moves `data` along as it goes: the buffer (kept in the
            // request's refCon) and the request are freed when it's done, not before.
            let data = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
            data.initialize(from: bytes, count: bytes.count)
            let req = UnsafeMutablePointer<MIDISysexSendRequest>.allocate(capacity: 1)
            req.initialize(to: MIDISysexSendRequest(destination: d, data: UnsafePointer(data),
                                                    bytesToSend: UInt32(bytes.count), complete: false,
                                                    reserved: (0, 0, 0), completionProc: { r in
                r.pointee.completionRefCon?.assumingMemoryBound(to: UInt8.self).deallocate()
                r.deallocate()
            }, completionRefCon: UnsafeMutableRawPointer(data)))
            if MIDISendSysex(req) != noErr {
                data.deallocate()
                req.deallocate()
            }
        }
    }

    /// Once a second: hello (the first one asks for the whole screen), and the firmware's name once.
    private func tick() {
        if client == 0 { connect(); if client != 0 { scan() } }
        if destinations.isEmpty { lookForWifi() }
        guard !destinations.isEmpty || wifi != nil else { return }
        send(helloCount == 0 ? Codec.helloAll : Codec.hello)
        // Charles Vestal's mirror: asked at 1, 5 and 6 s (clear of the name question); once it answers, kept on
        // every 2 s (it stops after 6).
        if baseOn {
            if helloCount % 2 == 0 { send(Fm1Base.ask(1)) }
        } else if [1, 5, 6].contains(helloCount) {
            send(Fm1Base.ask(2))
        }
        helloCount += 1
        if !asked { asked = true; send(Codec.askInfo) }
    }

    /// The keyboard's channel: the track picked, or (Selected track) the one selected on the FM-1.
    private func followTrack() {
        bridge.setChannel(TrackFollow.channel(choice: trackChannel, felucca: felucca))
    }

    /// The channel the FM-1's selected track listens on, 0-based (Auto-sample plays it): 15 on the Felucca family.
    var selectedTrackChannel: UInt8 { felucca ? 15 : 0 }
    var hasFm1: Bool { state != .noFm1 }

    // ---- Wi-Fi

    /// Every 2 s with no FM-1 on USB: on the FM-1's network, the link opened; off it, closed. An FM-1 that was heard
    /// and has gone quiet for 6 s (switched off) is gone from the screen, as when unplugged; the link keeps asking.
    private func lookForWifi() {
        let now = Date()
        if wifi != nil && state != .noFm1 && now.timeIntervalSince(wifiHeard) > 6 { wifiGone() }
        guard now.timeIntervalSince(wifiLookedAt) >= 2 else { return }
        wifiLookedAt = now
        let on = Fm1Wifi.onFm1Network()
        if on && wifi == nil {
            let link = Fm1Wifi { [weak self] event in
                Task { @MainActor in self?.wifiEvent(event) }
            }
            wifi = link
            bridge.setWifi(link)
            helloCount = 0
            asked = false
            baseOn = false
            #if DEBUG
            print("wifi: on the FM-1's network, link open")
            #endif
        } else if !on && wifi != nil {
            closeWifi()
        }
    }

    private var wifiPortName: String { wifiName.isEmpty ? "FM-1 Wi-Fi" : wifiName }

    private func wifiEvent(_ event: Fm1Wifi.Event) {
        guard wifi != nil else { return }
        wifiHeard = Date()
        if state == .noFm1 { state = .waiting(wifiPortName); portName = wifiPortName }
        switch event {
        case .screen(let messages):
            if pairAsk { pairDone() }
            if !messages.isEmpty { take(Receiver.Parsed(sysex: messages, notes: [])) }
        case .paired:
            pairDone()
            helloCount = 0                                  // (what was sent before was not taken: all again)
            asked = false
            baseOn = false
        case .pairAsk(let wrong):
            pairAsk = true
            if wrong { pairWrong = true }
            if case .showing = state { state = .waiting(portName) }   // (the FM-1 restarted: its screen is gone)
            if !pairShown && Date() >= pairQuietUntil {
                pairShown = true
                if !pairSaid {                              // (said once: no reading needed)
                    pairSaid = true
                    say("To connect over Wi-Fi, hold PLAY on the FM-1 for two seconds.")
                }
            }
        }
    }

    private func pairDone() {
        pairAsk = false
        pairWrong = false
        pairShown = false
        pairSaid = false
        pairQuietUntil = .distantPast
    }

    /// The code typed in the pairing box (four digits), sent; the box comes back if it's asked again after 1.5 s.
    func sendCode(_ text: String) {
        pairShown = false
        guard text.count == 4, let n = Int(text), let wifi else { return }
        pairWrong = false
        pairQuietUntil = Date().addingTimeInterval(1.5)
        wifi.sendCode(n)
    }

    /// "Not now": the pairing box stays down a minute (the Wi-Fi button brings it back).
    func pairNotNow() {
        pairShown = false
        pairQuietUntil = Date().addingTimeInterval(60)
    }

    /// The Wi-Fi button while the FM-1 asks: the pairing box again.
    func showPair() { if pairAsk { pairQuietUntil = .distantPast; pairShown = true } }

    /// The FM-1 switched off (heard no more): gone from the screen, the link kept.
    private func wifiGone() {
        pairDone()
        state = .noFm1
        firmware = nil
        felucca = false
        followTrack()
        sound = nil
        redraw()
    }

    private func closeWifi() {
        wifi?.close()
        wifi = nil
        bridge.setWifi(nil)
        if destinations.isEmpty { wifiGone() } else { pairDone() }
        #if DEBUG
        print("wifi: link closed")
        #endif
    }

    /// Said out loud (VoiceOver says it, when it's on).
    private func say(_ text: String) {
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
            return
        }
        voice.stopSpeaking(at: .immediate)
        voice.speak(AVSpeechUtterance(string: text))
    }

    // ---- what comes in

    private func take(_ p: Receiver.Parsed) {
        for m in p.sysex {
            if Codec.apply(&pixels, m) {
                dirty = true
                if case .showing = state {} else { state = .showing(portName) }
            } else if case let got = Fm1Base.apply(&pixels, m), got != .nothing {
                if got == .hello {
                    baseOn = true
                } else {
                    dirty = true
                    if case .showing = state {} else { state = .showing(portName) }
                }
            } else if let s = Codec.sound(m) {
                sound = s.isEmpty ? nil : s
            } else if let info = Codec.firmwareInfo(m) {
                firmware = Codec.firmwareName(info)
                felucca = TrackFollow.isFelucca(info: info)
                followTrack()
            }
        }
        for (note, velocity) in p.notes {
            if velocity > 0 { held[note] = velocity; shownVelocity = velocity } else { held[note] = nil }
        }
        if !p.notes.isEmpty { follow() }
    }

    /// The spyglass follows the keys: one key its note, more a chord (an interval only after it's been held a little,
    /// so legato playing doesn't flash pairs); the last notes stay 3 s after the keys come up.
    private func follow() {
        pairTimer?.invalidate()
        let keys = held.keys.sorted()
        if keys.isEmpty {
            lastUp = Date()
            let stamp = lastUp
            Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.held.isEmpty, self.lastUp == stamp else { return }
                    self.shownNotes = nil
                    self.shownChord = nil
                }
            }
            return
        }
        if keys.count == 1 {
            shownNotes = keys
            shownChord = nil
            return
        }
        let name = Chord.name(keys) ?? keys.map(NoteNames.name).joined(separator: " ")
        if Chord.isPair(keys) {
            pairTimer = Timer.scheduledTimer(withTimeInterval: Chord.pairExtraMs / 1000, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.held.keys.sorted() == keys else { return }
                    self.shownNotes = keys
                    self.shownChord = name
                }
            }
        } else {
            shownNotes = keys
            shownChord = name
        }
    }

    #if DEBUG
    /// Demo.swift: as if an FM-1 named "FM1 Demo" were plugged in.
    func demoBegin() { portName = "FM1 Demo"; state = .waiting(portName); firmware = "ERIK37 (recording)" }
    func demoTake(_ p: Receiver.Parsed) { take(p) }
    #endif

    // ---- the picture

    private var rendering = false

    private func frame() {
        if dirty && !rendering { dirty = false; redraw() }
    }

    /// Makes the picture off the main thread (the look, Smooth: a 960 x 960 image), one at a time; rows that come
    /// meanwhile mark it dirty again and go into the next one.
    func redraw() {
        guard case .showing = state else { if image != nil && state == .noFm1 { image = nil }; return }
        if rendering { dirty = true; return }
        rendering = true
        let snapshot = pixels, look = self.look, smooth = self.smooth
        Task.detached(priority: .userInitiated) {
            let made = Mirror.render(snapshot, look, smooth)
            await MainActor.run {
                self.image = made
                self.rendering = false
            }
        }
    }

    /// One Core Image context for every frame (they're costly to make).
    nonisolated private static let ci = CIContext(options: [.useSoftwareRenderer: false])

    /// The picture in the chosen look; with Smooth, 4 times bigger with Lanczos and a light unsharp mask, which keeps
    /// letters crisp and smooth (Erik37 and others dither their screens: Scale2x made stairs of the dots).
    nonisolated static func render(_ pixels: [UInt16], _ look: Codec.Look, _ smooth: Bool) -> CGImage? {
        let argb = look.paintAll(pixels, side: Codec.size)
        let size = Codec.size
        let plain: CGImage? = argb.withUnsafeBytes { raw -> CGImage? in
            guard let provider = CGDataProvider(data: Data(raw) as CFData) else { return nil }
            return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                           space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                    | CGBitmapInfo.byteOrder32Little.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        guard smooth, let plain else { return plain }
        let scale = CGFloat(Codec.smoothScale)
        let big = CIImage(cgImage: plain).clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.0, kCIInputIntensityKey: 2.6])
        let out = CGRect(x: 0, y: 0, width: CGFloat(size) * scale, height: CGFloat(size) * scale)
        return ci.createCGImage(big, from: out)
    }
}

/// The keyboard to the FM-1: its notes and controls (MIDI 1.0 channel voice messages), on the channel of the FM-1 track
/// it plays (1 unless picked: on SLOOP 1, 2, 3 = tracks 1, 2, 3, 10 = drums), whatever channel the keyboard sends on. Runs on CoreMIDI's thread, so nothing waits on the screen.
final class Bridge: @unchecked Sendable {
    private let lock = NSLock()
    private var targets: [MIDIEndpointRef] = []
    private var channel: UInt32 = 0                                   // 0-based: 0 = channel 1
    /// The FM-1 over Wi-Fi, used while there's none on USB: each message a datagram of its own.
    private var wifi: Fm1Wifi?
    var outPort = MIDIPortRef()

    private var cable = false
    func setTargets(_ t: [MIDIEndpointRef], cable c: Bool) { lock.lock(); targets = t; cable = c; lock.unlock() }
    /// An FM-1 is on its USB cable (not Bluetooth, not Wi-Fi).
    var byCable: Bool { lock.lock(); defer { lock.unlock() }; return cable }
    /// A SysEx message to the FM-1 on the cable (the Slot Editor's).
    func sysex(_ m: [UInt8]) {
        lock.lock(); let t = cable ? targets : []; lock.unlock()
        // as packets, at the cable's own speed: MIDISendSysex holds back to an old MIDI plug's (a slot took half a
        // minute). The editor waits for the FM-1's answer to each, so it's never sent more than it can take.
        let room = m.count + 1024
        let raw = UnsafeMutableRawPointer.allocate(byteCount: room, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: MIDIPacketList.self)
        var packet = MIDIPacketListInit(list)
        for at in stride(from: 0, to: m.count, by: 240) {
            let part = Array(m[at..<min(at + 240, m.count)])
            packet = MIDIPacketListAdd(list, room, packet, 0, part.count, part)
        }
        for d in t { MIDISend(outPort, d, list) }
    }
    func setWifi(_ w: Fm1Wifi?) { lock.lock(); wifi = w; lock.unlock() }
    func setChannel(_ c: Int) { lock.lock(); channel = UInt32(max(1, min(16, c)) - 1); lock.unlock() }

    /// One channel message (note on / off, a control) to the FM-1, as it is (the Sampler's Auto-sample).
    func send(_ m: [UInt8]) {
        lock.lock(); let t = targets, wf = wifi; lock.unlock()
        guard m.count >= 2, m[0] >= 0x80, m[0] < 0xF0 else { return }
        if t.isEmpty { wf?.send(Array(m.prefix(m[0] & 0xE0 == 0xC0 ? 2 : 3))); return }
        let word = 0x2000_0000 | UInt32(m[0]) << 16 | UInt32(m[1] & 0x7F) << 8 | UInt32(m.count > 2 ? m[2] & 0x7F : 0)
        var w = word
        var out = MIDIEventList()
        let packet = MIDIEventListInit(&out, ._1_0)
        _ = MIDIEventListAdd(&out, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &w)
        for d in t { MIDISendEventList(outPort, d, &out) }
    }

    func forward(_ list: UnsafePointer<MIDIEventList>) {
        lock.lock(); let t = targets, ch = channel, wf = wifi; lock.unlock()
        guard !t.isEmpty || wf != nil else { return }
        var words: [UInt32] = []
        Receiver.eachWord(list) { w in
            if w >> 28 == 0x2 { words.append((w & 0xFFF0_FFFF) | (ch << 16)) }   // channel voice: the track's channel
        }
        guard !words.isEmpty else { return }
        if t.isEmpty, let wf {                                        // over Wi-Fi: plain MIDI, a datagram each
            for w in words { if let m = WifiWire.bytes(ump: w) { wf.send(m) } }
            return
        }
        var i = 0
        while i < words.count {                                       // a packet holds up to 64 words
            let chunk = Array(words[i..<min(i + 60, words.count)])
            var out = MIDIEventList()
            let packet = MIDIEventListInit(&out, ._1_0)
            _ = chunk.withUnsafeBufferPointer { MIDIEventListAdd(&out, MemoryLayout<MIDIEventList>.size, packet, 0, $0.count, $0.baseAddress!) }
            for d in t { MIDISendEventList(outPort, d, &out) }
            i += 60
        }
    }
}

/// Turns CoreMIDI's MIDI 1.0 event lists (Universal MIDI Packets) back into SysEx messages and notes. Runs on
/// CoreMIDI's own thread; only this object touches its state.
final class Receiver: @unchecked Sendable {
    struct Parsed {
        var sysex: [[UInt8]] = []
        var notes: [(Int, Int)] = []            // note, velocity (0: up)
    }

    private var part: [UInt8] = []

    /// Every 32-bit word of every packet.
    static func eachWord(_ list: UnsafePointer<MIDIEventList>, _ body: (UInt32) -> Void) {
        let offset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words)!
        for packet in list.unsafeSequence() {
            let n = Int(packet.pointee.wordCount)
            let w = UnsafeBufferPointer(start: (UnsafeRawPointer(packet) + offset).assumingMemoryBound(to: UInt32.self), count: n)
            for x in w { body(x) }
        }
    }

    /// Only the notes (the keyboard's: nothing else is needed from it).
    static func notes(_ list: UnsafePointer<MIDIEventList>) -> Parsed {
        var out = Parsed()
        eachWord(list) { w in
            guard w >> 28 == 0x2 else { return }
            let status = (w >> 16) & 0xF0, d1 = Int((w >> 8) & 0x7F), d2 = Int(w & 0x7F)
            if status == 0x90 { out.notes.append((d1, d2)) }
            if status == 0x80 { out.notes.append((d1, 0)) }
        }
        return out
    }

    func parse(_ list: UnsafePointer<MIDIEventList>) -> Parsed {
        var out = Parsed()
        let offset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words)!
        for packet in list.unsafeSequence() {
            let n = Int(packet.pointee.wordCount)
            let words = UnsafeBufferPointer(start: (UnsafeRawPointer(packet) + offset).assumingMemoryBound(to: UInt32.self),
                                            count: n)
            var i = 0
            while i < words.count {
                let w0 = words[i]
                let type = w0 >> 28
                switch type {
                case 0x2:                                   // MIDI 1.0 channel voice, one word
                    let status = (w0 >> 16) & 0xF0, d1 = Int((w0 >> 8) & 0x7F), d2 = Int(w0 & 0x7F)
                    if status == 0x90 { out.notes.append((d1, d2)) }
                    if status == 0x80 { out.notes.append((d1, 0)) }
                    i += 1
                case 0x3:                                   // 7-bit SysEx, two words: up to six bytes
                    guard i + 1 < words.count else { i = words.count; break }
                    let w1 = words[i + 1]
                    let status = (w0 >> 20) & 0xF, count = Int((w0 >> 16) & 0xF)
                    let bytes: [UInt8] = [UInt8((w0 >> 8) & 0x7F), UInt8(w0 & 0x7F), UInt8((w1 >> 24) & 0x7F),
                                          UInt8((w1 >> 16) & 0x7F), UInt8((w1 >> 8) & 0x7F), UInt8(w1 & 0x7F)]
                    let data = bytes.prefix(min(count, 6))
                    switch status {
                    case 0: out.sysex.append([0xF0] + data + [0xF7])      // complete in one
                    case 1: part = [0xF0] + data                          // start
                    case 2: part += data                                  // continue
                    default:                                              // end
                        part += data
                        part.append(0xF7)
                        out.sysex.append(part)
                        part = []
                    }
                    i += 2
                case 0x0, 0x1, 0x6, 0x7: i += 1             // utility, system: one word
                case 0x4, 0x8, 0x9, 0xA: i += 2
                case 0xB, 0xC: i += 3
                default: i += 4
                }
            }
        }
        return out
    }
}

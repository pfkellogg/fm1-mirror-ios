// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import Darwin
import Foundation
import Network
import NetworkExtension

/// The FM-1 over Wi-Fi: an fm1-base firmware with the Wi-Fi remote (wifi_remote = true, PR #132), the FM-1 its own
/// network ("FM1-" and four characters, the FM-1 at 192.168.4.1). The same messages as over USB, in UDP datagrams to
/// port 5959 (WifiStream.swift puts the FM-1's back together). The Android app's Fm1Wifi.java, the desktop app's
/// src/wifi.rs.
///
/// Pairing: the FM-1 takes nothing from a device it hasn't paired. It answers with a pairing frame (status 0) and shows
/// WI-FI: HOLD PLAY and a code at the bottom of its screen; holding PLAY 2 s lets this device in, or the code typed in
/// the app (sendCode). Status 1: paired, the whole screen is asked for. Status 2: a wrong code. The FM-1 keeps the
/// pairing until it powers off: switched off and on, it asks again (a status 0 after the screen came).
///
/// The iPad or iPhone sleeps its Wi-Fi between sends when the link is quiet and misses what the FM-1 sends meanwhile,
/// so a byte the FM-1 ignores goes out every 0.2 s while the link is open.
final class Fm1Wifi: @unchecked Sendable {
    static let host = "192.168.4.1"
    static let port: UInt16 = 5959
    private static let netPrefix = "192.168.4."

    enum Event {
        case screen([[UInt8]])          // a numbered datagram from the FM-1: the whole messages in it (maybe none)
        case pairAsk(wrong: Bool)       // the FM-1 wants this device let in: hold PLAY, or the code (the last one wrong)
        case paired
    }

    /// Everything here runs on this queue (NWConnection's too).
    private let queue = DispatchQueue(label: "FM-1 Wi-Fi")
    private let events: @Sendable (Event) -> Void
    private var connection: NWConnection?
    private var awake: DispatchSourceTimer?
    private var stream = WifiStream()
    private var open = true
    private var refreshedAt = Date.distantPast
    /// Paired (a status 1, or the screen coming), and when the status 1 came.
    private var paired = false
    private var pairedAt = Date.distantPast
    /// When the FM-1 last sent anything, and the quiet watch: the FM-1 can go silent to one connection while a new one
    /// is answered at once (seen 2026-12-26), so after 2 s of quiet the screen is asked for, and after 3.2 s a fresh
    /// connection is made, once until it answers (twice unanswered: the FM-1 is gone, Mirror's 6 s rule).
    private var heardAt = Date()
    private var probedAt = Date.distantPast
    private var swapped = false
    private var watch: DispatchSourceTimer?
    /// Releases sent lately (note offs, sustain up), sent again on a fresh connection: one lost while the FM-1 was
    /// quiet would leave a note sounding.
    private var released: [(Date, [UInt8])] = []

    /// `events` is called on the link's own queue.
    init(events: @escaping @Sendable (Event) -> Void) {
        self.events = events
        queue.async { self.start() }
    }

    /// This iPad or iPhone has an address on the FM-1's network (192.168.4.x), seen from its own interfaces.
    static func onFm1Network() -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return false }
        defer { freeifaddrs(list) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  p.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            if String(cString: host).hasPrefix(netPrefix) { return true }
        }
        return false
    }

    private func start() {
        guard open else { return }
        let params = NWParameters.udp
        params.requiredInterfaceType = .wifi                // (the FM-1's network, not the phone's cellular)
        let c = NWConnection(host: NWEndpoint.Host(Fm1Wifi.host), port: NWEndpoint.Port(rawValue: Fm1Wifi.port)!,
                             using: params)
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self, let c, c === self.connection else { return }
            if case .failed = st { self.again() }
        }
        connection = c
        c.start(queue: queue)
        receive(c)
        if awake == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 0.2, repeating: 0.2)
            t.setEventHandler { [weak self] in self?.raw([0]) }
            t.resume()
            awake = t
        }
        if watch == nil {
            let w = DispatchSource.makeTimerSource(queue: queue)
            w.schedule(deadline: .now() + 0.5, repeating: 0.5)
            w.setEventHandler { [weak self] in self?.quietWatch() }
            w.resume()
            watch = w
        }
        raw(Fm1Base.ask(2))                                 // the screen (or, not paired yet, the pairing answer)
    }

    /// The connection failed (the Wi-Fi went for a moment, the FM-1 restarting): a new one a second later. The FM-1
    /// pairs by address, so a new port needs no new pairing.
    private func again() {
        connection?.cancel()
        connection = nil
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.open, self.connection == nil else { return }
            self.start()
        }
    }

    private func quietWatch() {
        guard open, paired else { return }
        let quiet = Date().timeIntervalSince(heardAt)
        guard quiet > 2, Date().timeIntervalSince(probedAt) > 2 else { return }
        probedAt = Date()
        if quiet > 3.2 && !swapped {
            swapped = true
            connection?.cancel()
            connection = nil
            start()                                         // (asks for the whole screen itself)
            let now = Date()
            released.removeAll { now.timeIntervalSince($0.0) > 8 }
            for (_, m) in released { raw(m) }               // (a release twice is harmless)
        } else {
            raw(Fm1Base.ask(2))
        }
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self, self.open, c === self.connection else { return }
            if let data, !data.isEmpty { self.take([UInt8](data)) }
            if error == nil {
                self.receive(c)
            } else {                                        // (refused: nothing at 5959 yet; keep listening)
                self.queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, self.open, c === self.connection else { return }
                    self.receive(c)
                }
            }
        }
    }

    private func take(_ d: [UInt8]) {
        heardAt = Date()
        swapped = false
        if let status = WifiWire.pairAnswer(d) {
            if status == 1 {
                paired = true
                pairedAt = Date()
                stream.reset()
                send(Fm1Base.ask(2))                        // paired: the whole screen
                events(.paired)
                return
            }
            if status == 0 && Date().timeIntervalSince(pairedAt) < 4 { return }   // (a late answer to an ask made
                                                                                  //  while pairing)
            if paired {                                     // the FM-1 restarted and forgot this device: its numbers
                paired = false                              // start again too
                stream.reset()
            }
            events(.pairAsk(wrong: status == 2))
            return
        }
        var got: [[UInt8]] = []
        let r = stream.feed(d) { got.append($0) }
        if r == .again { return }
        paired = true
        if case .gap = r, Date().timeIntervalSince(refreshedAt) > 0.5 {
            refreshedAt = Date()                            // the rows lost are never sent again otherwise
            send(Fm1Base.ask(2))
        }
        events(.screen(got))
    }

    private func raw(_ m: [UInt8]) {
        connection?.send(content: Data(m), completion: .idempotent)
    }

    /// One message to the FM-1 (a SysEx, or a MIDI channel message), from any thread; releases and short SysEx twice.
    func send(_ m: [UInt8]) {
        guard !m.isEmpty else { return }
        queue.async {
            guard self.open else { return }
            let pedalUp = m.count >= 3 && m[0] & 0xF0 == 0xB0 && m[1] == 64 && m[2] < 64
            if (WifiWire.twice(m) && m[0] != 0xF0) || pedalUp {
                let now = Date()
                self.released.removeAll { now.timeIntervalSince($0.0) > 8 }
                self.released.append((now, m))
            }
            self.raw(m)
            if WifiWire.twice(m) {
                self.queue.asyncAfter(deadline: .now() + 0.003) { if self.open { self.raw(m) } }
            }
        }
    }

    /// The code the FM-1's screen shows (0..9999), sent for pairing.
    func sendCode(_ code: Int) { send(WifiWire.code(code)) }

    func close() {
        queue.async {
            self.open = false
            self.awake?.cancel()
            self.awake = nil
            self.watch?.cancel()
            self.watch = nil
            self.connection?.cancel()
            self.connection = nil
        }
    }
}

/// Joining the FM-1's network from the app (NEHotspotConfiguration). It needs the Hotspot Configuration capability,
/// which a free Apple ID can't sign: without it iOS refuses, and the network is joined in Settings > Wi-Fi instead
/// (the app finds the FM-1 the same way either way).
enum WifiJoin {
    /// Nil once joined (or already on it), else what to tell the person. `done` is called on the main thread.
    @MainActor static func join(_ ssid: String, _ password: String, done: @escaping @MainActor (String?) -> Void) {
        let config: NEHotspotConfiguration
        if password.isEmpty {
            config = NEHotspotConfiguration(ssid: ssid)
        } else {
            guard (8...63).contains(password.count) else {
                done("The password should be 8 characters or more, as the FM-1 shows it.")
                return
            }
            config = NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        }
        config.joinOnce = false                             // (iOS joins it again by itself when the FM-1 restarts)
        NEHotspotConfigurationManager.shared.apply(config) { error in
            let message: String?
            if let e = error as NSError?, e.domain == NEHotspotConfigurationErrorDomain,
               e.code != NEHotspotConfigurationError.alreadyAssociated.rawValue {
                message = e.code == NEHotspotConfigurationError.userDenied.rawValue
                    ? "Not joined (iOS asked, and it was cancelled)."
                    : "iOS didn't let the app join it (\(e.localizedDescription))."
            } else if let e = error as NSError?, e.domain != NEHotspotConfigurationErrorDomain {
                message = "iOS didn't let the app join it (\(e.localizedDescription))."
            } else {
                message = nil
            }
            Task { @MainActor in done(message) }
        }
    }

    /// Forgets the network the app asked iOS for.
    static func forget(_ ssid: String) {
        NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
    }
}

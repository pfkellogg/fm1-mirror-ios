// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import AVFoundation
import os
import SlotsCore

/// What the sound's threads share with the screen and CoreMIDI, under one lock: the Sampler (while it's open), the
/// Leslie (while it's on), the recording of the FM-1's USB sound, and the pipe that carries the Leslie's sound from
/// the FM-1's clock to the iPad's.
final class AudioCore: @unchecked Sendable {
    static let shared = AudioCore()

    private let lock = OSAllocatedUnfairLock()
    @inline(__always) func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    // ---- the Sampler (set by SamplerModel while the Sampler is open)
    var sampler: SamplerEngine?
    var keys: SamplerEngine.Keys = .thisPad
    var selected = 0

    // ---- the FM-1's USB sound
    private(set) var inRate: Float = 48000
    private(set) var outRate: Float = 48000
    private(set) var hearing = false
    var inPeak: Float = 0
    var recOn = false
    var recL: [Float] = []
    var recR: [Float] = []
    var recRate: Float { inRate }

    // ---- the Slot Editor (while it's open): what it plays, and the FM-1's sound for its recording
    var slots = false
    private var slotMono = [Float](repeating: 0, count: 8192)
    private var slotIn = [Float](repeating: 0, count: 8192)

    // ---- the Leslie
    var cabinet: LeslieCabinet?
    var leslie = LeslieSettings()
    private(set) var hornNow: Float = 0
    private var ring: [Float] = []           // left, right, left, right...
    private var ringFrames = 0
    private var written = 0                  // frames written, ever
    private var readPos: Double = 0          // frames read (with the fraction between two)

    func setRates(input: Float?, output: Float) {
        locked {
            outRate = output
            slots_rate(UInt32(output))
            hearing = input != nil
            if let input { inRate = input }
            ringFrames = Int(inRate * 0.25) + 8
            ring = [Float](repeating: 0, count: ringFrames * 2)
            written = 0
            readPos = 0
            if cabinet != nil { cabinet = LeslieCabinet(rate: inRate, settings: leslie) }
            if let s = sampler, s.rate != output { s.setRate(output) }
        }
    }

    func startLeslie() {
        locked {
            cabinet = LeslieCabinet(rate: inRate, settings: leslie)
            written = 0
            readPos = 0
        }
    }

    func stopLeslie() { locked { cabinet = nil } }

    func setLeslie(_ s: LeslieSettings) { locked { leslie = s; cabinet?.settings = s } }

    var horn: Float { locked { hornNow } }

    /// Recording on (from empty) or off; off hands back what came in.
    func recStart() {
        locked {
            recL.removeAll(keepingCapacity: true)
            recR.removeAll(keepingCapacity: true)
            recL.reserveCapacity(Int(inRate) * 30)
            recR.reserveCapacity(Int(inRate) * 30)
            recOn = true
        }
    }

    func recStop() -> (l: [Float], r: [Float], rate: Float) {
        locked {
            recOn = false
            let out = (recL, recR, inRate)
            recL = []
            recR = []
            return out
        }
    }

    // ---- on the sound's threads

    /// The FM-1's sound coming in (AVAudioSinkNode): the meter, the recording, the Leslie.
    func take(_ frames: Int, _ list: UnsafePointer<AudioBufferList>) {
        let bufs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard bufs.count > 0, let d0 = bufs[0].mData?.assumingMemoryBound(to: Float.self) else { return }
        let interleaved = bufs.count == 1 && bufs[0].mNumberChannels > 1
        let step = interleaved ? Int(bufs[0].mNumberChannels) : 1
        let d1: UnsafeMutablePointer<Float> = interleaved ? d0 + 1
            : (bufs.count > 1 ? bufs[1].mData?.assumingMemoryBound(to: Float.self) ?? d0 : d0)
        locked {
            var pk: Float = 0
            for i in 0..<frames {
                let l = d0[i * step], r = d1[i * step]
                pk = max(pk, abs(l), abs(r))
                if recOn { recL.append(l); recR.append(r) }
                if cabinet != nil, ringFrames > 0 {
                    let (a, b) = cabinet!.next((l + r) * 0.5)
                    let w = written % ringFrames
                    ring[w * 2] = a
                    ring[w * 2 + 1] = b
                    written += 1
                }
            }
            if slots && frames <= slotIn.count {
                for i in 0..<frames { slotIn[i] = (d0[i * step] + d1[i * step]) * 0.5 }
                slots_push(slotIn, frames)
            }
            inPeak = max(inPeak, pk) * 0.9
            if let c = cabinet {
                hornNow = c.speeds.horn
                // never more than ~200 ms behind (the output stopped or runs slow): skip the oldest
                let most = Double(inRate * 0.2)
                if Double(written) - readPos > most { readPos = Double(written) - most }
            }
        }
    }

    /// The iPad's sound going out (AVAudioSourceNode): the Sampler, then the Leslie on top.
    func render(_ frames: Int, _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>) {
        locked {
            if let s = sampler {
                s.render(frames, outL, outR)
            } else {
                outL.update(repeating: 0, count: frames)
                outR.update(repeating: 0, count: frames)
            }
            if slots && frames <= slotMono.count && slots_pull(&slotMono, frames) {
                for i in 0..<frames { outL[i] += slotMono[i]; outR[i] += slotMono[i] }
            }
            guard cabinet != nil, ringFrames > 0 else { return }
            // read at the FM-1's rate (linear), ~10 ms in hand so the two clocks' drift never runs it dry
            let step = Double(inRate / outRate)
            let hand = Double(inRate) * 0.010
            let lv = Float(leslie.level) / 100
            for i in 0..<frames {
                let have = Double(written) - readPos
                if have < 2 { continue }
                let speed = step * (1 + min(max((have - hand) / hand * 0.002, -0.005), 0.005))
                let j = Int(readPos)
                let f = Float(readPos - Double(j))
                let a = j % ringFrames, b = (j + 1) % ringFrames
                outL[i] += (ring[a * 2] + (ring[b * 2] - ring[a * 2]) * f) * lv
                outR[i] += (ring[a * 2 + 1] + (ring[b * 2 + 1] - ring[a * 2 + 1]) * f) * lv
                readPos += speed
            }
        }
    }

    /// A note from the FM-1's keys or the keyboard (CoreMIDI's thread): plays the pads while the Sampler is open.
    func midi(status: UInt8, note: Int, velocity: Int) {
        locked {
            guard let s = sampler else { return }
            s.midi(status: status, note: note, velocity: velocity, keys: keys, selected: selected)
        }
    }
}

/// The iPad's or iPhone's sound for the Sampler and the Leslie: one AVAudioEngine, made when one of them needs it,
/// with the FM-1's USB sound coming in when one of them asks for it (the Leslie; the Sampler's Record and Auto-sample).
@MainActor
final class AudioHub: ObservableObject {
    static let shared = AudioHub()
    let core = AudioCore.shared

    /// The FM-1's sound input in use, or why there's none (said plainly; everything else keeps working).
    @Published private(set) var inputName: String?
    @Published private(set) var inputProblem: String?
    @Published private(set) var running = false

    private var engine: AVAudioEngine?
    #if DEBUG
    nonisolated(unsafe) static var loudest: Float = 0
    #endif
    private var wantOutput = false
    private var wantInput = false
    private var built: (output: Bool, input: Bool) = (false, false)
    private var observers: [NSObjectProtocol] = []
    private var configObserver: NSObjectProtocol?

    static let noFm1Sound = "This iPad or iPhone can't hear the FM-1's sound. Plug the FM-1 in with its USB cable (Bluetooth carries no sound): the FM-1 then shows up as a USB sound input. Everything else keeps working."

    private init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in await self?.rebuild() }        // the FM-1 plugged in or out
        })
    }

    /// The Sampler (output) and the Leslie / recording (input) say what they need; the engine follows.
    func need(output: Bool, input: Bool) async {
        wantOutput = output
        wantInput = input
        if built == (output || input, input) && (engine?.isRunning ?? false) == (output || input) { return }
        await rebuild()
    }

    private func rebuild() async {
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        engine?.stop()
        engine = nil
        running = false
        built = (false, false)
        guard wantOutput || wantInput else {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            inputName = nil
            return
        }
        let session = AVAudioSession.sharedInstance()
        var useInput = false
        if wantInput {
            let allowed: Bool
            switch AVAudioApplication.shared.recordPermission {
            case .granted: allowed = true
            case .denied: allowed = false
            default: allowed = await AVAudioApplication.requestRecordPermission()
            }
            if !allowed {
                inputProblem = "FM-1 Big Screen isn't allowed to hear sound inputs: turn it on in Settings > Privacy & Security > Microphone (that's how the FM-1's USB sound comes in)."
            } else {
                try? session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
                try? session.setActive(true)
                let inputs = session.availableInputs ?? []
                let fm1 = inputs.first { Codec.isFm1($0.portName) } ?? inputs.first { $0.portType == .usbAudio }
                if let fm1 {
                    try? session.setPreferredInput(fm1)
                    inputName = fm1.portName
                    inputProblem = nil
                    useInput = true
                } else {
                    inputName = nil
                    inputProblem = AudioHub.noFm1Sound
                }
            }
        }
        #if DEBUG
        let device = !ProcessInfo.processInfo.arguments.contains("-no-sound-device")
        #else
        let device = true
        #endif
        if !useInput && device {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        let e = AVAudioEngine()
        var outRate = 0.0
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-no-sound-device") {
            outRate = 48000
            try? e.enableManualRenderingMode(.offline, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!, maximumFrameCount: 1024)
        }
        #endif
        if outRate == 0 { outRate = e.outputNode.outputFormat(forBus: 0).sampleRate }
        let rate = outRate > 0 ? outRate : session.sampleRate
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        let core = self.core
        let source = AVAudioSourceNode(format: fmt) { _, _, frames, list in
            let bufs = UnsafeMutableAudioBufferListPointer(list)
            guard let l = bufs[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let r = bufs.count > 1 ? bufs[1].mData?.assumingMemoryBound(to: Float.self) ?? l : l
            core.render(Int(frames), l, r)
            return noErr
        }
        e.attach(source)
        e.connect(source, to: e.mainMixerNode, format: fmt)
        var inRate: Float?
        if useInput {
            let inFmt = e.inputNode.outputFormat(forBus: 0)
            if inFmt.sampleRate > 0 && inFmt.channelCount > 0 {
                let sink = AVAudioSinkNode { _, frames, list in
                    core.take(Int(frames), list)
                    return noErr
                }
                e.attach(sink)
                e.connect(e.inputNode, to: sink, format: inFmt)
                inRate = Float(inFmt.sampleRate)
            } else {
                inputName = nil
                inputProblem = AudioHub.noFm1Sound
            }
        }
        core.setRates(input: inRate, output: Float(rate))
        #if DEBUG
        // -no-sound-device: the same engine, rendered by a timer instead of a device (Apple's simulator hangs with some
        // of a Mac's sound boxes), and how loud it was
        if ProcessInfo.processInfo.arguments.contains("-no-sound-device") {
            try? e.start()
            guard let b = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 1024) else { return }
            engine = e
            running = true
            built = (true, false)
            Timer.scheduledTimer(withTimeInterval: 1024 / rate, repeats: true) { t in
                guard e.isRunning, (try? e.renderOffline(1024, to: b)) == .success, let x = b.floatChannelData?[0] else { t.invalidate(); return }
                for i in 0..<Int(b.frameLength) { AudioHub.loudest = max(AudioHub.loudest, abs(x[i])) }
            }
            return
        }
        #endif
        do {
            e.prepare()
            try e.start()
            engine = e
            running = true
            built = (true, inRate != nil)
            configObserver = (NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.rebuild() }
            })
        } catch {
            inputProblem = "The iPad's sound didn't start: \(error.localizedDescription)"
        }
    }

    /// The FM-1's sound is coming in now.
    var hearsFm1: Bool { built.input && running }

    // ---- who needs it

    /// The Sampler is open (it plays), and wants the FM-1's sound (its Record & Kit section).
    private(set) var samplerOpen = false
    private(set) var samplerListens = false
    @Published private(set) var leslieOn = false

    /// The Slot Editor is open (it plays), and records the FM-1.
    private var slotsOpen = false
    private var slotsListens = false
    func slots(open: Bool, listens: Bool) async {
        slotsOpen = open
        slotsListens = open && listens
        core.locked { core.slots = open }
        await update()
    }

    private func update() async {
        await need(output: samplerOpen || leslieOn || slotsOpen, input: leslieOn || samplerListens || slotsListens)
    }

    func sampler(open: Bool, listens: Bool) async {
        samplerOpen = open
        samplerListens = open && listens
        await update()
    }

    /// The Leslie on or off; nil when it's on, else why it can't be (no FM-1 sound here).
    @discardableResult
    func leslie(on: Bool) async -> String? {
        if on { core.startLeslie() } else { core.stopLeslie() }
        leslieOn = on
        await update()
        if on && !hearsFm1 {
            core.stopLeslie()
            leslieOn = false
            await update()
            return inputProblem ?? AudioHub.noFm1Sound
        }
        return nil
    }
}

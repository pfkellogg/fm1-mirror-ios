// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import SwiftUI
import UniformTypeIdentifiers

/// The Sampler, full screen over the app (the FM-1's screen underneath never shrinks): 16 big pads, Play / Stop, the
/// tempo, swing, patterns A to D, and five sections: Pad, Steps, Mixer, Effects, Record & Kit. Close it and you're
/// back on the FM-1's screen; the kit is kept for next time.
struct SamplerView: View {
    @EnvironmentObject var mirror: Mirror
    @ObservedObject private var hub = AudioHub.shared
    @StateObject private var model = SamplerModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false

    static let back = Color(white: 0.085)
    static let panel = Color(white: 0.14)
    static let gold = Spyglass.brass
    static let goldLight = Spyglass.brassLight

    static func color(_ m: SamplerMode) -> Color {
        switch m {
        case .oneShot: return Color(red: 52 / 255, green: 120 / 255, blue: 200 / 255)
        case .loop: return Color(red: 40 / 255, green: 160 / 255, blue: 110 / 255)
        case .slice: return Color(red: 190 / 255, green: 70 / 255, blue: 140 / 255)
        case .keys: return Color(red: 130 / 255, green: 90 / 255, blue: 200 / 255)
        }
    }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height * 1.1
            VStack(spacing: 0) {
                transport
                if wide {
                    HStack(alignment: .top, spacing: 12) {
                        PadGrid(model: model).frame(width: min(g.size.height - 90, g.size.width * 0.46))
                        sections
                    }
                    .padding(12)
                } else {
                    VStack(spacing: 10) {
                        PadGrid(model: model).frame(height: min(g.size.width - 24, g.size.height * 0.42))
                        sections
                    }
                    .padding(12)
                }
            }
            .background(SamplerView.back.ignoresSafeArea())
            .overlay(alignment: .bottom) { toast }
        }
        .preferredColorScheme(.dark)
        .tint(SamplerView.goldLight)
        .onAppear {
            let m = mirror                              // (the app's one Mirror: it lives as long as the app)
            model.fm1Send = { [bridge = m.bridge] bytes in bridge.send(bytes) }
            model.fm1Channel = { m.selectedTrackChannel }
            model.hasFm1 = { m.hasFm1 }
            model.open()
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments                 // test builds: -sampler-play, -sampler-tab Steps
            if args.contains("-sampler-play") { model.playStop() }
            if let i = args.firstIndex(of: "-sampler-tab"), i + 1 < args.count, let t = SamplerModel.Tab(rawValue: args[i + 1]) { model.tab = t }
            #endif
        }
        .onDisappear { model.close() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.saveKit() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.wav, .audio], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let u = urls.first { model.importFile(u) }
        }
    }

    // ---- the top: Close, Play / Stop, tempo, swing, patterns, step recording, click, keys, the meter

    private var transport: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
                let snap = model.snapshot()
                HStack(spacing: 12) {
                    Button { dismiss() } label: { Label("Close", systemImage: "xmark.circle.fill") }
                        .font(.title3.weight(.semibold))
                        .accessibilityHint("Back to the FM-1's screen. The kit is kept.")
                    Text("Sampler").font(.title2.bold()).foregroundColor(SamplerView.goldLight)
                    Button { model.playStop() } label: {
                        Label(snap.playing ? "Stop" : "Play", systemImage: snap.playing ? "stop.fill" : "play.fill")
                            .font(.title3.bold()).frame(minWidth: 96, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(snap.playing ? Color(red: 0.67, green: 0.24, blue: 0.2) : Color(red: 0.16, green: 0.55, blue: 0.27))
                    bpm
                    swing
                    HStack(spacing: 6) {
                        Text("Pattern")
                        ForEach(0..<4, id: \.self) { p in
                            let now = snap.pattern == p, next = snap.nextPattern == p && !now
                            Button { model.pickPattern(p) } label: {
                                Text(["A", "B", "C", "D"][p]).font(.title3.bold()).frame(width: 40, height: 38)
                            }
                            .buttonStyle(.plain)
                            .background(RoundedRectangle(cornerRadius: 8).fill(now ? SamplerView.gold : next ? Spyglass.brassDark : Color(white: 0.22)))
                            .foregroundColor(now ? .black : .white)
                            .accessibilityLabel("Pattern \(["A", "B", "C", "D"][p])\(now ? ", playing" : next ? ", next" : "")")
                            .accessibilityHint("Patterns change at the end of the bar")
                        }
                    }
                    Toggle(isOn: model.bind(\.recSteps)) { Text("Rec steps") }
                        .toggleStyle(.button)
                        .tint(.red)
                        .accessibilityHint("While playing, the pads you hit are written into the steps")
                    Toggle(isOn: model.bind(\.metronome)) { Text("Click") }.toggleStyle(.button)
                    Menu {
                        Picker("Keys", selection: $model.keys) {
                            Text("Keys: this pad").tag(SamplerEngine.Keys.thisPad)
                            Text("Keys: pads (C2 to D#3)").tag(SamplerEngine.Keys.pads)
                            Text("Keys: off").tag(SamplerEngine.Keys.off)
                        }
                    } label: {
                        Label(model.keys == .thisPad ? "Keys: this pad" : model.keys == .pads ? "Keys: pads" : "Keys: off", systemImage: "pianokeys")
                    }
                    .accessibilityHint("What the FM-1's keys and your keyboard play while the Sampler is open")
                    Meter(peak: snap.peak).frame(width: 90, height: 16).accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .font(.body.weight(.semibold))
        .background(SamplerView.panel)
    }

    private var bpm: some View {
        let b = model.bind(\.bpm)
        return HStack(spacing: 4) {
            Text("BPM")
            Button { b.wrappedValue = max(b.wrappedValue - 1, 40) } label: { Image(systemName: "minus").frame(width: 34, height: 34) }
                .buttonStyle(.bordered).accessibilityLabel("Slower")
            Text("\(Int(b.wrappedValue.rounded()))").font(.title3.monospacedDigit().bold()).frame(minWidth: 44)
                .accessibilityLabel("\(Int(b.wrappedValue.rounded())) beats a minute")
            Button { b.wrappedValue = min(b.wrappedValue + 1, 240) } label: { Image(systemName: "plus").frame(width: 34, height: 34) }
                .buttonStyle(.bordered).accessibilityLabel("Faster")
        }
    }

    private var swing: some View {
        let s = model.bind(\.swing)
        let pct = Binding<Float>(get: { s.wrappedValue * 300 }, set: { s.wrappedValue = $0 / 300 })
        return HStack(spacing: 6) {
            Text("Swing")
            Slider(value: pct, in: 0...100).frame(width: 110).accessibilityValue("\(Int(pct.wrappedValue)) percent")
            Text("\(Int(pct.wrappedValue))%").monospacedDigit().frame(width: 44, alignment: .leading)
        }
    }

    // ---- the sections

    private var sections: some View {
        VStack(spacing: 8) {
            Picker("Section", selection: $model.tab) {
                ForEach(SamplerModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            ScrollView {
                Group {
                    switch model.tab {
                    case .pad: PadSection(model: model, importing: $importing)
                    case .steps: StepsSection(model: model)
                    case .mixer: MixerSection(model: model)
                    case .effects: EffectsSection(model: model)
                    case .record: RecordSection(model: model, hub: hub, importing: $importing)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 60)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var toast: some View {
        if let m = model.message {
            Text(m)
                .font(.title3.weight(.semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.12, green: 0.24, blue: 0.36)))
                .padding(.bottom, 18)
                .padding(.horizontal, 20)
                .onAppear { UIAccessibility.post(notification: .announcement, argument: m) }
                .id(m)
        }
    }
}

/// A level meter (dB, the last 48).
struct Meter: View {
    let peak: Float
    var body: some View {
        GeometryReader { g in
            let lv = CGFloat(min(max(log10(max(peak, 0.0001)) * 20 + 48, 0), 48) / 48)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.25))
                RoundedRectangle(cornerRadius: 3).fill(peak > 0.95 ? Color.red : Color(red: 0.31, green: 0.78, blue: 0.43))
                    .frame(width: g.size.width * lv)
            }
        }
    }
}

// ---- the pads

struct PadGrid: View {
    @ObservedObject var model: SamplerModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let snap = model.snapshot()
            GeometryReader { g in
                let gap: CGFloat = 8
                let side = min((g.size.width - gap * 3) / 4, (g.size.height - gap * 3) / 4)
                VStack(spacing: gap) {
                    ForEach(0..<4, id: \.self) { row in
                        HStack(spacing: gap) {
                            ForEach(0..<4, id: \.self) { col in
                                let p = row * 4 + col
                                PadCell(model: model, index: p, look: snap.pads[p], selected: model.sel == p)
                                    .frame(width: side, height: side)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct PadCell: View {
    let model: SamplerModel
    let index: Int
    let look: SamplerModel.Snapshot.PadLook
    let selected: Bool
    @State private var down = false

    var body: some View {
        let base = look.hasSound ? SamplerView.color(look.mode) : Color(white: 0.19)
        let bright = look.lit || look.waiting || down
        GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(base.opacity(bright ? 1 : 0.55))
                    .overlay(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(bright ? 0.35 : 0)))
                if selected {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(SamplerView.goldLight, lineWidth: 4)
                }
                VStack(spacing: 2) {
                    HStack {
                        Text("\(index + 1)").font(.callout.bold())
                        Spacer()
                        if look.muted { Text("M").font(.callout.bold()).foregroundColor(Color(red: 1, green: 0.5, blue: 0.4)) }
                    }
                    Spacer(minLength: 0)
                    Text(look.name).font(.system(size: max(12, g.size.width * 0.15), weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                    Spacer(minLength: 0)
                    Text(look.mode.name).font(.caption.weight(.semibold)).opacity(0.85)
                }
                .foregroundColor(.white)
                .padding(8)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard !down else { return }
                        down = true
                        model.sel = index
                        // harder toward the top of the pad, as the desktop app's
                        let y = 1 - v.startLocation.y / max(g.size.height, 1)
                        model.press(index, vel: Float(min(max(0.45 + y * 0.6, 0.3), 1)))
                    }
                    .onEnded { _ in
                        down = false
                        model.unpress(index)
                    }
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pad \(index + 1), \(look.name), \(look.mode.name)\(look.hasSound ? "" : ", empty")\(look.muted ? ", muted" : "")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            model.sel = index
            model.press(index, vel: 0.9)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.unpress(index) }
        }
    }
}

// ---- Pad: the selected pad's sound

/// A slider with its name and value, big enough to touch.
struct NamedSlider: View {
    let name: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    var text: (Float) -> String = { String(format: "%.2f", $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name)
                Spacer()
                Text(text(value)).monospacedDigit().foregroundColor(.secondary)
            }
            Slider(value: $value, in: range)
                .accessibilityLabel(name)
                .accessibilityValue(text(value))
        }
    }
}

struct PadSection: View {
    @ObservedObject var model: SamplerModel
    @Binding var importing: Bool
    @State private var dragEnd: Int?
    @State private var heldKey: Int?

    var body: some View {
        let p = model.sel
        let mode = model.with { $0.pads[p].mode }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Pad \(p + 1)").font(.title2.bold())
                TextField("Name", text: Binding(get: { model.with { $0.pads[p].name } },
                                                set: { v in model.change { $0.pads[p].name = String(v.prefix(12)) } }))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                    .accessibilityLabel("Pad name")
            }
            HStack(spacing: 8) {
                ForEach(SamplerMode.allCases) { m in
                    Button { model.change { $0.pads[p].mode = m } } label: {
                        Text(m.name).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.plain)
                    .background(RoundedRectangle(cornerRadius: 8).fill(mode == m ? SamplerView.color(m) : Color(white: 0.22)))
                    .accessibilityAddTraits(mode == m ? .isSelected : [])
                    .accessibilityHint(m.tip)
                }
            }
            Text(mode.tip).font(.callout).foregroundColor(.secondary)
            waveform
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 18)], spacing: 10) {
                NamedSlider(name: "Level", value: model.bind(\.pads[p].level), range: 0...1.5)
                NamedSlider(name: "Pan", value: model.bind(\.pads[p].pan), range: -1...1)
                NamedSlider(name: "Pitch", value: model.bind(\.pads[p].pitch), range: -24...24) { String(format: "%.1f st", $0) }
                NamedSlider(name: "Attack", value: model.bind(\.pads[p].attack), range: 0...2) { String(format: "%.2f s", $0) }
                NamedSlider(name: "Release", value: model.bind(\.pads[p].release), range: 0.01...4) { String(format: "%.2f s", $0) }
                NamedSlider(name: "Cutoff", value: model.bind(\.pads[p].cutoff), range: 0...1) { String(format: "%.0f Hz", 20 * powf(1000, $0)) }
                NamedSlider(name: "Resonance", value: model.bind(\.pads[p].reso), range: 0...1)
                NamedSlider(name: "Echo", value: model.bind(\.pads[p].echo), range: 0...1)
                NamedSlider(name: "Room", value: model.bind(\.pads[p].room), range: 0...1)
                switch mode {
                case .slice: intSlider("Slices", \.pads[p].slices, 2...32) { "\($0)" }
                case .loop: intSlider("Beats long", \.pads[p].beats, 1...32) { "\($0)" }
                default: intSlider("Root note", \.pads[p].root, 12...108) { SamplerFiles.noteName($0) }
                }
            }
            HStack(spacing: 12) {
                Toggle("Reverse", isOn: model.bind(\.pads[p].reverse)).fixedSize()
                Stepper("Choke group \(model.with { $0.pads[p].choke })", value: model.bind(\.pads[p].choke), in: 0...4)
                    .fixedSize()
                    .accessibilityHint("Pads in the same group cut each other off (open and closed hi-hat). 0: none")
            }
            FlowButtons {
                Button("Normalize") {
                    model.change { e in
                        if let s = e.pads[p].sample {
                            let g = 0.95 / max(s.peak, 0.0001)
                            e.pads[p].sample = SamplerSample(l: s.l.map { $0 * g }, r: s.r.map { $0 * g }, rate: s.rate)
                        }
                    }
                }
                .accessibilityHint("As loud as it can be without clipping")
                Button("Clear pad") {
                    model.change { e in
                        let seq = e.pads[p].seq
                        e.pads[p] = SamplerPad(p)
                        e.pads[p].seq = seq
                    }
                }
                Button("Load a sound…") { importing = true }
                Button("Save as WAV") { model.savePadWav() }
            }
            if mode != .loop { keyboard(mode: mode) }
        }
    }

    private func intSlider(_ name: String, _ kp: ReferenceWritableKeyPath<SamplerEngine, Int>, _ range: ClosedRange<Double>,
                           _ text: @escaping (Int) -> String) -> some View {
        let b = model.bindDouble(kp)
        return VStack(alignment: .leading, spacing: 2) {
            HStack { Text(name); Spacer(); Text(text(Int(b.wrappedValue))).monospacedDigit().foregroundColor(.secondary) }
            Slider(value: b, in: range, step: 1).accessibilityLabel(name).accessibilityValue(text(Int(b.wrappedValue)))
        }
    }

    // the sound: drag the gold lines (start and end)
    private var waveform: some View {
        let p = model.sel
        let info = model.with { e in (e.pads[p].sample, e.pads[p].start, e.pads[p].end, e.pads[p].mode, e.pads[p].slices, e.pads[p].zones.count) }
        return GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.05))
                if let s = info.0 {
                    Canvas { ctx, size in
                        let cols = max(Int(size.width), 1)
                        let n = max(s.count, 1)
                        let pk = max(s.peak, 0.001)
                        let col = SamplerView.color(info.3)
                        for x in stride(from: 0, to: cols, by: 2) {
                            let a = x * n / cols, b = min(max((x + 2) * n / cols, a + 1), n)
                            var m: Float = 0
                            var i = a
                            let hop = max((b - a) / 64, 1)
                            while i < b { m = max(m, abs(s.l[i]), abs(s.r[i])); i += hop }
                            let h = CGFloat(m / pk) * size.height * 0.45
                            let f = Float(x) / Float(cols)
                            let inside = f >= info.1 && f <= info.2
                            var path = Path()
                            path.move(to: CGPoint(x: CGFloat(x), y: size.height / 2 - h))
                            path.addLine(to: CGPoint(x: CGFloat(x), y: size.height / 2 + h))
                            ctx.stroke(path, with: .color(inside ? col : Color(white: 0.3)), lineWidth: 1.5)
                        }
                        if info.3 == .slice {
                            for k in 1..<max(info.4, 1) {
                                let f = info.1 + (info.2 - info.1) * Float(k) / Float(info.4)
                                var path = Path()
                                path.move(to: CGPoint(x: CGFloat(f) * size.width, y: 0))
                                path.addLine(to: CGPoint(x: CGFloat(f) * size.width, y: size.height))
                                ctx.stroke(path, with: .color(Color(red: 1, green: 0.47, blue: 0.78)), lineWidth: 1)
                            }
                        }
                        for f in [info.1, info.2] {
                            var path = Path()
                            path.move(to: CGPoint(x: CGFloat(f) * size.width, y: 0))
                            path.addLine(to: CGPoint(x: CGFloat(f) * size.width, y: size.height))
                            ctx.stroke(path, with: .color(SamplerView.goldLight), lineWidth: 3)
                        }
                    }
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text(String(format: "%.2f s", s.seconds) + (info.5 > 0 ? " · \(info.5) notes" : ""))
                                .font(.caption).foregroundColor(.secondary).padding(6)
                        }
                    }
                } else {
                    Text("Empty: load a sound, record the FM-1, or Auto-sample it (Record & Kit)")
                        .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard info.0 != nil else { return }
                let f = Float(min(max(v.location.x / max(g.size.width, 1), 0), 1))
                if dragEnd == nil { dragEnd = abs(f - info.1) <= abs(f - info.2) ? 0 : 1 }
                model.change { e in
                    if dragEnd == 0 { e.pads[p].start = min(f, e.pads[p].end - 0.002) } else { e.pads[p].end = max(f, e.pads[p].start + 0.002) }
                }
            }.onEnded { _ in dragEnd = nil })
        }
        .frame(height: 130)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The sound")
        .accessibilityValue(info.0 == nil ? "empty" : String(format: "starts at %.0f percent, ends at %.0f percent", info.1 * 100, info.2 * 100))
        .accessibilityAdjustableAction { dir in
            model.change { e in e.pads[p].end = min(max(e.pads[p].end + (dir == .increment ? 0.02 : -0.02), e.pads[p].start + 0.002), 1) }
        }
    }

    // keys to try it: two octaves from the root (Keys, a pitched One-shot) or the slices
    private func keyboard(mode: SamplerMode) -> some View {
        let p = model.sel
        let root = model.with { $0.pads[p].root }
        let base = mode == .slice ? root : max(root - 12, 0)
        let white = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17, 19, 21, 23, 24]
        return VStack(alignment: .leading, spacing: 6) {
            Text(mode == .slice ? "Slices: touch to play" : "Play it up and down:").foregroundColor(.secondary)
            GeometryReader { g in
                let w = g.size.width / CGFloat(white.count)
                let h = g.size.height
                ZStack(alignment: .topLeading) {
                    ForEach(Array(white.enumerated()), id: \.offset) { i, off in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(heldKey == base + off ? SamplerView.goldLight : Color(white: 0.88))
                            .frame(width: w - 2, height: h)
                            .overlay(alignment: .bottom) {
                                if base + off == root { Circle().fill(Color.orange).frame(width: 8, height: 8).padding(.bottom, 8) }
                            }
                            .offset(x: CGFloat(i) * w)
                    }
                    ForEach(Array(white.enumerated()), id: \.offset) { i, off in
                        if [0, 2, 5, 7, 9].contains(off % 12) && i + 1 < white.count {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(heldKey == base + off + 1 ? SamplerView.gold : Color(white: 0.12))
                                .frame(width: w * 0.62, height: h * 0.6)
                                .offset(x: CGFloat(i) * w + w * 0.69)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let x = v.location.x, y = v.location.y
                    var hit: Int?
                    if y >= 0 && y <= h && x >= 0 && x < w * CGFloat(white.count) {
                        let i = min(Int(x / w), white.count - 1)
                        hit = base + white[i]
                        if y < h * 0.6 {
                            let fx = x / w - CGFloat(i)
                            if fx > 0.69, [0, 2, 5, 7, 9].contains(white[i] % 12), i + 1 < white.count { hit = base + white[i] + 1 }
                            else if fx < 0.31, i > 0, [0, 2, 5, 7, 9].contains(white[i - 1] % 12) { hit = base + white[i] - 1 }
                        }
                    }
                    if hit != heldKey { play(hit, mode: mode, root: root) }
                }.onEnded { _ in play(nil, mode: mode, root: root) })
            }
            .frame(height: 90)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Keyboard for pad \(p + 1)")
            .accessibilityHint("Double tap plays the root note")
            .accessibilityAction {
                play(root, mode: mode, root: root)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { play(nil, mode: mode, root: root) }
            }
        }
    }

    private func play(_ n: Int?, mode: SamplerMode, root: Int) {
        let p = model.sel
        if let h = heldKey { model.unpress(p, note: h) }
        if let n {
            if mode == .slice { model.press(p, slice: max(n - root, 0), vel: 0.9) } else { model.press(p, note: n, vel: 0.9) }
        }
        heldKey = n
    }
}

/// Buttons that wrap onto the next line when there's no room.
struct FlowButtons<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { content }.buttonStyle(.bordered)
            VStack(alignment: .leading, spacing: 8) { content }.buttonStyle(.bordered)
        }
    }
}

// ---- Steps: 16 steps for every pad, this pattern

struct StepsSection: View {
    @ObservedObject var model: SamplerModel

    var body: some View {
        let cw: CGFloat = 34, ch: CGFloat = 30, lw: CGFloat = 112
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.periodic(from: .now, by: 1.0 / 20)) { _ in
                let snap = model.snapshot()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pattern \(["A", "B", "C", "D"][snap.pattern]): touch a step to turn it on; again for an accent; again for off")
                        .foregroundColor(.secondary)
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 0) {
                                Spacer().frame(width: lw)
                                ForEach(0..<16, id: \.self) { s in
                                    Text("\(s + 1)").font(.caption.bold())
                                        .foregroundColor(snap.cur == s ? SamplerView.goldLight : .secondary)
                                        .frame(width: cw)
                                }
                            }
                            ForEach(0..<16, id: \.self) { p in
                                let look = snap.pads[p]
                                HStack(spacing: 0) {
                                    Button { model.sel = p } label: {
                                        Text("\(p + 1) \(look.name)").font(.footnote.weight(.semibold)).lineLimit(1)
                                            .frame(width: lw - 8, height: ch - 2, alignment: .leading).padding(.leading, 6)
                                    }
                                    .buttonStyle(.plain)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(model.sel == p ? Spyglass.brassDark : Color(white: 0.17)))
                                    .padding(.trailing, 2)
                                    ForEach(0..<16, id: \.self) { s in
                                        cell(p, s, snap.seq[p][s], look, snap.cur == s).frame(width: cw, height: ch)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            valueRow
            FlowButtons {
                Button("Clear this pad's steps") {
                    let p = model.sel
                    model.change { e in e.pads[p].seq[e.pattern] = [SamplerStep](repeating: SamplerStep(), count: SamplerPad.steps) }
                }
                Button("Every beat") {
                    let p = model.sel
                    model.change { e in for s in stride(from: 0, to: SamplerPad.steps, by: 4) { e.pads[p].seq[e.pattern][s].on = true } }
                }
                .accessibilityHint("This pad on steps 1, 5, 9, 13")
                Button("Copy pattern to next") {
                    model.change { e in
                        let to = (e.pattern + 1) % SamplerPad.patterns
                        for i in e.pads.indices { e.pads[i].seq[to] = e.pads[i].seq[e.pattern] }
                    }
                }
                Button("Clear pattern") {
                    model.change { e in for i in e.pads.indices { e.pads[i].seq[e.pattern] = [SamplerStep](repeating: SamplerStep(), count: SamplerPad.steps) } }
                }
            }
        }
    }

    private func cell(_ p: Int, _ s: Int, _ st: SamplerStep, _ look: SamplerModel.Snapshot.PadLook, _ now: Bool) -> some View {
        let looped = look.mode == .loop
        let col = SamplerView.color(look.mode)
        let bg = s / 4 % 2 == 0 ? Color(white: 0.21) : Color(white: 0.16)
        let fill: Color = looped ? Color(white: 0.11) : st.on ? col : bg
        return Button { if !looped { model.tapStep(p, s) } } label: {
            RoundedRectangle(cornerRadius: 4).fill(fill)
                .overlay(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(st.on && st.accent && !looped ? 0.4 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(now ? SamplerView.goldLight : .clear, lineWidth: 2))
                .padding(2)
        }
        .buttonStyle(.plain)
        .disabled(looped)
        .accessibilityLabel("Pad \(p + 1) step \(s + 1)")
        .accessibilityValue(looped ? "a loop: no steps" : st.on ? (st.accent ? "accent" : "on") : "off")
    }

    // the selected pad's notes (Keys) or slices (Slice), step by step
    @ViewBuilder private var valueRow: some View {
        let p = model.sel
        let (mode, root, slices, name, steps) = model.with { e in (e.pads[p].mode, e.pads[p].root, max(e.pads[p].slices, 1), e.pads[p].name, e.pads[p].seq[e.pattern]) }
        if mode == .keys || mode == .slice {
            Text("Pad \(p + 1) (\(name)): \(mode == .keys ? "each step's note" : "each step's slice")").font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(0..<16, id: \.self) { s in
                        Menu {
                            if mode == .keys {
                                ForEach((-24...24).reversed(), id: \.self) { v in
                                    Button(SamplerFiles.noteName(min(max(root + v, 0), 127))) { setVal(p, s, v) }
                                }
                            } else {
                                ForEach(0..<slices, id: \.self) { v in Button("Slice \(v + 1)") { setVal(p, s, v) } }
                            }
                        } label: {
                            let v = steps[s].val
                            Text(mode == .keys ? SamplerFiles.noteName(min(max(root + v, 0), 127)) : "\(v + 1)")
                                .font(.caption.bold()).frame(width: 40, height: 32)
                                .background(RoundedRectangle(cornerRadius: 5).fill(steps[s].on ? SamplerView.color(mode).opacity(0.7) : Color(white: 0.2)))
                        }
                        .accessibilityLabel("Step \(s + 1) \(mode == .keys ? "note" : "slice")")
                    }
                }
            }
        }
    }

    private func setVal(_ p: Int, _ s: Int, _ v: Int) {
        model.change { e in e.pads[p].seq[e.pattern][s].val = v }
    }
}

// ---- Mixer: every pad's level, pan, mute, solo, echo and room

struct MixerSection: View {
    @ObservedObject var model: SamplerModel

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<16, id: \.self) { p in
                let (name, mute, solo) = model.with { e in (e.pads[p].name, e.pads[p].mute, e.pads[p].solo) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Button { model.sel = p } label: {
                            Text("\(p + 1) \(name)").font(.headline).foregroundColor(model.sel == p ? SamplerView.goldLight : .white)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Toggle("M", isOn: model.bind(\.pads[p].mute)).toggleStyle(.button).tint(.red)
                            .accessibilityLabel("Mute pad \(p + 1)").accessibilityValue(mute ? "on" : "off")
                        Toggle("S", isOn: model.bind(\.pads[p].solo)).toggleStyle(.button).tint(.yellow)
                            .accessibilityLabel("Solo pad \(p + 1)").accessibilityValue(solo ? "on" : "off")
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 4) {
                        NamedSlider(name: "Level", value: model.bind(\.pads[p].level), range: 0...1.5)
                        NamedSlider(name: "Pan", value: model.bind(\.pads[p].pan), range: -1...1)
                        NamedSlider(name: "Echo", value: model.bind(\.pads[p].echo), range: 0...1)
                        NamedSlider(name: "Room", value: model.bind(\.pads[p].room), range: 0...1)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(model.sel == p ? Spyglass.brassShadow : SamplerView.panel))
            }
        }
    }
}

// ---- Effects: the echo, the room, the master volume

struct EffectsSection: View {
    @ObservedObject var model: SamplerModel

    var body: some View {
        let beats = model.with { $0.echoBeats }
        VStack(alignment: .leading, spacing: 12) {
            Text("Echo").font(.title2.bold())
            HStack(spacing: 8) {
                Text("Time")
                ForEach([(Float(0.5), "1/8"), (0.75, "3/16"), (1.0, "1/4"), (1.5, "3/8"), (2.0, "1/2")], id: \.1) { b, name in
                    Button(name) { model.change { $0.echoBeats = b } }
                        .buttonStyle(.bordered)
                        .tint(abs(beats - b) < 0.01 ? SamplerView.gold : .gray)
                        .accessibilityAddTraits(abs(beats - b) < 0.01 ? .isSelected : [])
                        .accessibilityLabel("Echo time \(name) note")
                }
            }
            NamedSlider(name: "Repeats", value: model.bind(\.echoFb), range: 0...0.9)
            NamedSlider(name: "Echo level", value: model.bind(\.echoLevel), range: 0...1.5)
            Text("Room").font(.title2.bold()).padding(.top, 6)
            NamedSlider(name: "Size", value: model.bind(\.roomSize), range: 0...1)
            NamedSlider(name: "Room level", value: model.bind(\.roomLevel), range: 0...1.5)
            Text("Master").font(.title2.bold()).padding(.top, 6)
            NamedSlider(name: "Volume", value: model.bind(\.master), range: 0...1.5)
            Text("Each pad sends to the echo and the room by its own Echo and Room (Pad or Mixer).").foregroundColor(.secondary)
        }
        .frame(maxWidth: 560, alignment: .leading)
    }
}

// ---- Record & Kit: record the FM-1, Auto-sample it, the kit and the sounds folder

struct RecordSection: View {
    @ObservedObject var model: SamplerModel
    @ObservedObject var hub: AudioHub
    @Binding var importing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Record the FM-1").font(.title2.bold())
            if !hub.hearsFm1 {
                Text(hub.inputProblem ?? "Listening for the FM-1's USB sound…")
                    .foregroundColor(Color(red: 1, green: 0.62, blue: 0.4))
                Button("Look again") { model.listen() }.buttonStyle(.bordered)
            } else {
                HStack {
                    Text("FM-1 sound" + (hub.inputName.map { " (\($0))" } ?? ""))
                    TimelineView(.periodic(from: .now, by: 1.0 / 20)) { _ in
                        Meter(peak: model.core.locked { model.core.inPeak }).frame(width: 200, height: 16)
                    }
                    .accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    Text("Length")
                    ForEach([(0, "Free"), (1, "1 bar"), (2, "2 bars"), (4, "4 bars")], id: \.0) { b, name in
                        Button(name) { model.recBars = b }
                            .buttonStyle(.bordered)
                            .tint(model.recBars == b ? SamplerView.gold : .gray)
                            .accessibilityAddTraits(model.recBars == b ? .isSelected : [])
                    }
                }
                Text("Bars: starts on the next bar (the steps start if stopped) and becomes a Loop").font(.callout).foregroundColor(.secondary)
                Button { model.recordButton() } label: {
                    Label(model.recording ? "Stop recording" : "Record into pad \(model.sel + 1)",
                          systemImage: model.recording ? "stop.circle.fill" : "record.circle")
                        .font(.title3.bold()).frame(minWidth: 280, minHeight: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(model.recording ? Color(red: 0.75, green: 0.16, blue: 0.16) : Color(red: 0.47, green: 0.16, blue: 0.16))
                .disabled(model.autoRunning)
            }

            Text("Auto-sample the FM-1").font(.title2.bold()).padding(.top, 8)
            Text("Plays the FM-1's selected track note by note and records each one into a pad: then that pad plays the FM-1's sound up and down your keyboard, beside the FM-1.")
                .foregroundColor(.secondary)
            if model.autoRunning {
                ProgressView(value: Double(model.autoAt), total: Double(max(model.autoOf, 1))) { Text(model.autoMsg) }
                    .frame(maxWidth: 420)
                Button("Stop") { model.stopAuto() }.buttonStyle(.bordered)
            } else {
                Stepper("From \(SamplerFiles.noteName(model.autoLo))", value: Binding(get: { model.autoLo }, set: { model.autoLo = min($0, model.autoHi) }), in: 12...108)
                Stepper("To \(SamplerFiles.noteName(model.autoHi))", value: Binding(get: { model.autoHi }, set: { model.autoHi = max($0, model.autoLo) }), in: 12...108)
                Stepper("Every \(model.autoEvery) semitones", value: $model.autoEvery, in: 1...12)
                Stepper(String(format: "Hold %.1f s", model.autoHold), value: $model.autoHold, in: 0.2...8, step: 0.1)
                Stepper(String(format: "Tail %.1f s", model.autoTail), value: $model.autoTail, in: 0.1...6, step: 0.1)
                Stepper("Velocity \(model.autoVel)", value: $model.autoVel, in: 1...127, step: 5)
                let n = model.autoNotes.count
                let secs = Double(n) * (model.autoHold + model.autoTail + 0.15)
                let ok = hub.hearsFm1 && model.hasFm1()
                Button { model.startAuto() } label: {
                    Text("Auto-sample into pad \(model.sel + 1) (\(n) notes, about \(Int(secs)) s)")
                        .font(.headline).frame(minWidth: 280, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(SamplerView.gold)
                .foregroundColor(.black)
                .disabled(!ok || model.recording)
                if !ok {
                    Text("Needs the FM-1 plugged in over USB (its MIDI and its sound).").foregroundColor(.secondary)
                }
            }

            Text("Kit").font(.title2.bold()).padding(.top, 8)
            FlowButtons {
                Button("Save kit") { model.saveKit(announce: true) }
                    .accessibilityHint("Kept for next time (it's also saved when the Sampler closes)")
                Button("Factory kit") { model.factoryKit() }
                    .accessibilityHint("The drums, bass, stab, pad and loops it came with")
                Button("Load a sound…") { importing = true }
                Button("Refresh") { model.refreshFiles() }
            }
            Text("Your sounds are in the Files app: On My iPad (or iPhone) > FM-1 Big Screen > Sampler > sounds. Put WAV files there to use them here.")
                .font(.callout).foregroundColor(.secondary)
            if !model.files.isEmpty {
                Text("Sounds folder: touch one to put it in pad \(model.sel + 1):").foregroundColor(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(model.files, id: \.self) { f in
                        Button(f.deletingPathExtension().lastPathComponent) { model.load(f) }
                            .buttonStyle(.bordered).lineLimit(1)
                    }
                }
            }
        }
        .onAppear { model.listen() }
    }
}

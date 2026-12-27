// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import SlotsCore
import SwiftUI
import UniformTypeIdentifiers

/// The Slot Editor, full screen: pick a slot, hear it on this iPad or iPhone, turn effects on together, put another
/// sound in, save it in the FM-1, or undo. Same steps and words as on the computer and Android. The slots, the picture
/// of the sound and Save stay in sight while the rest scrolls. Back is at the very place of the button that opened it.
struct SlotsView: View {
    @StateObject private var e: SlotsEngine
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var size
    @State private var importing = false
    @State private var leaveFor: Int?          // the slot wanted while this one has changes; -1: Back
    let openedAt: CGRect
    private let fixed = SlotsEngine.fixed
    private static let gold = Color(red: 0.95, green: 0.75, blue: 0.3), paper = Color(red: 0.086, green: 0.09, blue: 0.106)
    private static let grey = Color(red: 0.72, green: 0.74, blue: 0.77)

    init(bridge: Bridge, openedAt: CGRect) {
        _e = StateObject(wrappedValue: SlotsEngine(bridge: bridge))
        self.openedAt = openedAt
    }

    private var s: SlotState { e.s }
    private var job: Bool { s.job != nil }
    private var has: Bool { s.slot != nil && !s.songs.isEmpty }
    private var unsaved: Bool { has && !s.saved && (!s.none || s.made != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if s.slot == nil {
                Text("Slot Editor").font(.title.bold()).foregroundColor(Self.gold).accessibilityAddTraits(.isHeader)
                Text("USR means user: these four slots are yours to fill. SLOOP's own sounds are built in and stay as they are. Pick a slot, press play and try the effects: you hear it here at once. Save puts it in the FM-1.")
                    .foregroundColor(Self.grey)
            }
            slotRow
            if s.slot != nil { workingOn }
            if !message.text.isEmpty { Text(message.text).font(.headline).foregroundColor(message.colour) }
            if let j = s.job { ProgressView(value: min(max(j, 0), 1)).tint(Self.gold) }
            if has { hear }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if s.slot != nil && (s.orig || s.blank) { bringRow }
                    if let m = s.made { Text(m.name + ". " + m.says).foregroundColor(.white) }
                    if has { work }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)
            }
            // the foot: Back, just where the Slots button is on the main page
            GeometryReader { g in
                let me = g.frame(in: .global)
                Button { if unsaved { leaveFor = -1 } else { dismiss() } } label: { Image(systemName: "arrow.left").font(.title2.bold()).frame(width: 64, height: 40) }
                    .buttonStyle(.bordered).tint(Self.gold)
                    .disabled(job && s.writing)
                    .accessibilityLabel("Back")
                    .position(x: min(max((openedAt.isEmpty ? me.midX : openedAt.midX) - me.minX, 34), me.width - 34), y: g.size.height / 2)
            }
            .frame(height: 44)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .background(Self.paper.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { e.open() }
        .onDisappear { e.close() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .wav], allowsMultipleSelection: false) { r in
            if case .success(let u) = r, let u = u.first { e.bringFile(u) }
        }
        .alert("USR\((s.slot ?? 0) + 1) has changes you haven't saved.", isPresented: Binding(get: { leaveFor != nil }, set: { if !$0 { leaveFor = nil } })) {
            Button(leaveFor == -1 ? "Leave them" : "Leave them, open USR\((leaveFor ?? 0) + 1)", role: .destructive) {
                if let n = leaveFor { if n < 0 { dismiss() } else { e.act("open", n) } }
                leaveFor = nil
            }
            Button("Stay here", role: .cancel) { leaveFor = nil }
        }
        .alert("Recording the FM-1", isPresented: Binding(get: { e.problem != nil }, set: { if !$0 { e.problem = nil } })) {
            Button("OK") { e.problem = nil }
        } message: { Text(e.problem ?? "") }
        #if DEBUG
        .task { await SlotsDemo.walk(e) }
        #endif
    }

    // ---- the slots, and what's going on

    private var slotRow: some View {
        Flow {
            ForEach(0..<4, id: \.self) { i in
                let n = e.names.flatMap { i < $0.count ? $0[i] : nil }
                chip("USR\(i + 1)" + (n.map { "  " + ($0.recordings == 0 ? "empty" : $0.name) } ?? ""), on: s.slot == i) {
                    if s.slot == i { return }
                    if unsaved { leaveFor = i } else { e.act("open", i) }
                }
                .disabled(!e.usable || n == nil || job)
            }
        }
    }

    private var named: String {
        guard let i = s.slot, let n = e.names, i < n.count, n[i].recordings > 0 else { return "empty" }
        return n[i].name
    }

    private var workingOn: some View {
        Flow {
            Text("You are working on slot \((s.slot ?? 0) + 1): \(named)" + (has && !job && !s.saved ? "  •  not saved yet" : ""))
                .font(.title3.bold()).foregroundColor(Self.gold).padding(.vertical, 8)
            let n = (s.slot ?? 0) + 1
            Button { e.act("save") } label: {
                Text(s.saved && s.original ? "Save: pick an effect first" : s.saved ? "Saved in USR\(n)" : "Save in USR\(n)").bold().foregroundColor(.black).padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent).tint(Self.gold)
            .disabled(!e.usable || job || !has || !(s.broken || !s.saved))
            Button { e.act("undo") } label: { Text(s.blank ? "Undo: empty again" : "Undo: the original back").bold() }
                .buttonStyle(.bordered).tint(.white)
                .disabled(!e.usable || job || !(s.broken || !s.original))
        }
    }

    private var message: (text: String, colour: Color) {
        let n = (s.slot ?? 0) + 1
        if job { return (s.writing ? "Saving in USR\(n). Keep the FM-1 connected." : "Reading USR\(n) from the FM-1", .white) }
        if !e.usable { return ("Connect the FM-1 with its USB cable. (The Slot Editor doesn't work over Bluetooth or Wi-Fi yet.)", .white) }
        if e.names == nil { return ("Looking for your slots. They work with the SLOOP firmware.", .white) }
        if e.bringing { return ("Making it fit", .white) }
        if s.slot != nil && s.says.isEmpty && s.earlier && !s.blank && !s.broken { return ("This slot has effects from an earlier visit. Undo brings the original back.", .white) }
        if s.slot == nil && s.says.isEmpty { return ("Tap the slot you want to work on.", .white) }
        return (s.says, s.bad ? Color(red: 1, green: 0.54, blue: 0.5) : Color(red: 0.44, green: 0.87, blue: 0.58))
    }

    // ---- hearing it

    private var hear: some View {
        HStack(spacing: 8) {
            Button { e.act(s.playing ? "stop" : "play") } label: {
                Image(systemName: s.playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 52, height: 44)
            }
            .buttonStyle(.borderedProminent).tint(Self.gold).foregroundColor(.black)
            .accessibilityLabel(s.playing ? "Pause" : "Play")
            TimelineView(.periodic(from: .now, by: 1.0 / 20)) { _ in
                let at = s.playing ? slots_at() : -1
                Canvas { c, r in
                    let w = r.width / CGFloat(max(e.shape.count, 1))
                    for (i, v) in e.shape.enumerated() {
                        let h = max(2, CGFloat(min(v, 1)) * r.height * 0.95)
                        c.fill(Path(CGRect(x: CGFloat(i) * w, y: (r.height - h) / 2, width: max(1, w - 1), height: h)), with: .color(Color(red: 0.44, green: 0.66, blue: 0.86)))
                    }
                    if at >= 0 { c.fill(Path(CGRect(x: CGFloat(at) * r.width, y: 0, width: 3, height: r.height)), with: .color(Self.gold)) }
                }
            }
            .frame(height: 56)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
            chip("Before", on: s.plain) { e.act("plain", 1) }
            chip("After", on: !s.plain) { e.act("plain", 0) }
        }
    }

    // ---- another sound in the slot

    private var bringRow: some View {
        Flow {
            if let rec = s.rec {
                chip("Stop", on: true) { e.act("recstop") }
                Text(rec == 0 ? "Play the FM-1: recording starts with its first sound" : String(format: "%.1f of %.1f seconds", rec, s.most))
                    .bold().foregroundColor(.white).padding(.vertical, 10)
            } else {
                let rest = job || e.bringing
                chip("● Record the FM-1", on: false) { Task { await e.record() } }.disabled(rest)
                Menu {
                    Button("AIK Grand Piano") { e.bringOwn("piano", name: "AIK GRAND", kit: false, keys: 35) }
                    Button("Sitar") { e.bringOwn("sitar", name: "Sitar", kit: false, keys: 35) }
                    Button("Eight birds, a key each") { e.bringOwn("bird", name: "BIRDS", kit: true, keys: 8) }
                    Button("A sound file from this device…") { importing = true }
                } label: { chipLabel("Put another sound here ▾", on: false) }.disabled(rest)
                if s.other && !s.blank { chip("The slot's own sound again", on: false) { e.act("away") }.disabled(rest) }
                if let m = s.made {
                    let several = m.takes > 1 && !m.kit
                    if several {
                        label("Keys")
                        ForEach([4, 6, 8, 12, 16].filter { $0 <= m.takes }, id: \.self) { k in chip("\(k)", on: m.keys == k) { e.act("keys", k) }.accessibilityLabel("\(k) keys") }
                    }
                    label("Quality")
                    ForEach([("Best", 22050), ("Good", 16000), ("Longest", 11025)], id: \.1) { q in chip(q.0, on: m.rate == q.1) { e.act("rate", q.1) } }
                    if several {
                        label("Key held")
                        chip("Repeats", on: m.holds) { e.act("holds", 1) }
                        chip("Plays once", on: !m.holds) { e.act("holds", 0) }
                    }
                }
            }
        }
    }

    // ---- the effects

    @ViewBuilder private var work: some View {
        Flow {
            if s.tuneful { chip("Play a tune", on: s.tune) { e.act("tune") } }
            ForEach(Array(s.songs.enumerated()), id: \.offset) { i, n in chip(n, on: s.song == i && !(s.tuneful && s.tune)) { e.act("song", i) } }
        }
        label("Effects: tap any, together too")
        Flow {
            ForEach(0..<fixed.music, id: \.self) { i in chip(fixed.ready[i], on: s.ready >> UInt64(i) & 1 == 1) { e.act("try", i) } }
            chip("No effects", on: false) { e.act("clear") }.disabled(s.none)
        }
        label("Music: one key plays the style")
        Flow { ForEach(fixed.music..<fixed.ready.count, id: \.self) { i in chip(fixed.ready[i], on: s.ready >> UInt64(i) & 1 == 1) { e.act("try", i) } } }
        label("Studio Effects")
        Flow { ForEach(0..<fixed.studio, id: \.self) { rack($0) } }
        label("Guitars")
        Flow { ForEach((fixed.studio..<fixed.rack.count).filter { fixed.rack[$0] != "George" }, id: \.self) { rack($0) } }
        if s.look > 0 { faders }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 18)], spacing: 6) {
            ForEach(Array(fixed.knobs.enumerated()), id: \.offset) { i, k in
                Fader(name: k.n, tip: k.tip, lo: Double(k.lo), hi: Double(k.hi), value: i < s.v.count ? Double(s.v[i]) : 0, show: { "\(Int($0))" }) { e.turn("knob", i, Int($0)) }
            }
        }
        Flow {
            chip("Backwards", on: s.back) { e.act("back") }
            chip("Taj Mahal dome", on: s.taj) { e.act("taj") }
        }
        if s.ring { label("These recordings repeat while a key is held, so LENGTH does nothing here. Play holds the note for two seconds.") }
    }

    private func rack(_ i: Int) -> some View { chip(fixed.rack[i], on: s.rack >> UInt64(i + 1) & 1 == 1) { e.act("pick", i + 1) } }

    /// The faders of the Studio Effect or guitar being looked at, and the others that are on.
    private var faders: some View {
        VStack(alignment: .leading, spacing: 10) {
            Flow {
                ForEach((1...fixed.rack.count).filter { s.rack >> UInt64($0) & 1 == 1 }, id: \.self) { k in chip(fixed.rack[k - 1], on: s.look == k) { e.act("look", k) } }
                ForEach(Array(s.switches.enumerated()), id: \.offset) { i, w in chip(w.n, on: w.on) { e.act("switch", i) } }
                if s.look == 7 { ForEach(1..<4) { m in chip(["I", "II", "I+II"][m - 1], on: s.juno == m) { e.act("juno", m) } } }
                chip("Reset", on: false) { e.act("reset") }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 18)], spacing: 6) {
                ForEach(Array(s.params.enumerated()), id: \.offset) { i, p in
                    Fader(name: p.n, tip: "", lo: p.lo, hi: p.hi, value: p.v, show: { p.k > 1 ? String(format: "%.\(p.k >= 100 ? 2 : 1)f \(p.u)", $0 / p.k) : "\(Int($0)) \(p.u)" }) { e.turn("param", i, Int($0)) }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    // ---- the pieces

    private func label(_ t: String) -> some View { Text(t).foregroundColor(Self.grey).padding(.top, 8) }
    private func chipLabel(_ t: String, on: Bool) -> some View {
        Text(t).font(.body.weight(.semibold)).padding(.horizontal, 13).frame(minWidth: 44, minHeight: 44)
            .foregroundColor(on ? .black : .white)
            .background(on ? Self.gold : Color(red: 0.17, green: 0.2, blue: 0.23), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Self.gold, lineWidth: 1.5))
            .contentShape(Rectangle())
    }
    private func chip(_ t: String, on: Bool, _ does: @escaping () -> Void) -> some View { Chip(on: on, does: does) { chipLabel(t, on: on) } }

    private struct Chip<L: View>: View {
        let on: Bool
        let does: () -> Void
        @ViewBuilder let label: () -> L
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            Button(action: does, label: label).buttonStyle(.plain).opacity(enabled ? 1 : 0.4)
                .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    /// A knob: its name, a slider, its value. The hand's own place while it's being turned.
    private struct Fader: View {
        let name: String, tip: String
        let lo: Double, hi: Double, value: Double
        let show: (Double) -> String
        let turned: (Double) -> Void
        @State private var hand: Double?
        var body: some View {
            HStack {
                Text(name).font(.callout.bold()).foregroundColor(.white).frame(width: 96, alignment: .leading)
                Slider(value: Binding(get: { min(max(hand ?? value, lo), hi) }, set: { hand = $0; turned($0.rounded()) }), in: lo...max(hi, lo + 1)) { if !$0 { hand = nil } }
                    .tint(SlotsView.gold)
                    .accessibilityLabel(tip.isEmpty ? name : name + ". " + tip)
                    .accessibilityValue(show(hand ?? value))
                Text(show(hand ?? value)).font(.callout.monospacedDigit()).foregroundColor(.white).frame(width: 74, alignment: .trailing)
            }
            .frame(minHeight: 40)
        }
    }

    /// Buttons one after another, onto the next line when a line is full.
    struct Flow: Layout {
        var gap: CGFloat = 8
        private func rows(_ width: CGFloat, _ v: Subviews) -> (at: [CGPoint], size: CGSize) {
            var at: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0, wide: CGFloat = 0
            for s in v {
                let d = s.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
                if x > 0 && x + d.width > width { x = 0; y += high + gap; high = 0 }
                at.append(CGPoint(x: x, y: y))
                x += d.width + gap
                high = max(high, d.height)
                wide = max(wide, x - gap)
            }
            return (at, CGSize(width: wide, height: y + high))
        }
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? .infinity, subviews).size }
        func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for (s, p) in zip(subviews, rows(b.width, subviews).at) { s.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: ProposedViewSize(width: b.width, height: nil)) }
        }
    }
}

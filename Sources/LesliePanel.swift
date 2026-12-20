// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import SwiftUI

/// The Leslie's panel (a popover on iPad, a sheet on iPhone: over the app, the FM-1's screen never shrinks): on / off,
/// the Slow / Fast switch, Drive, Level, Width, all remembered.
struct LesliePanel: View {
    @ObservedObject private var hub = AudioHub.shared
    @AppStorage("leslie_fast") private var fast = false
    @AppStorage("leslie_drive") private var drive = LeslieSettings.defaults.drive
    @AppStorage("leslie_level") private var level = LeslieSettings.defaults.level
    @AppStorage("leslie_width") private var width = LeslieSettings.defaults.width
    @State private var problem: String?
    @State private var starting = false
    @Environment(\.dismiss) private var dismiss

    private var settings: LeslieSettings { LeslieSettings(fast: fast, drive: drive, level: level, width: width) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Leslie").font(.largeTitle.bold()).foregroundColor(Spyglass.brassLight)
                    Spacer()
                    Button("Done") { dismiss() }.font(.title3.weight(.semibold))
                }
                Text("The FM-1's sound through a spinning speaker, the famous 1960s organ sound. Highs in a spinning horn, lows in a spinning drum: the sound wavers, swells and sweeps left and right. Any firmware: it plays on this iPad's or iPhone's sound, with the FM-1 itself.")
                    .foregroundColor(.secondary)
                Toggle(isOn: Binding(get: { hub.leslieOn }, set: { turn($0) })) {
                    Text(hub.leslieOn ? "Leslie on" : "Leslie off").font(.title2.bold())
                }
                .disabled(starting)
                if let problem {
                    Text(problem).foregroundColor(Color(red: 1, green: 0.62, blue: 0.4))
                }
                HStack(spacing: 14) {
                    Button { fast.toggle() } label: {
                        Text(fast ? "Fast" : "Slow").font(.title.bold()).frame(minWidth: 130, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(fast ? Color(red: 0.78, green: 0.35, blue: 0.12) : Color(red: 0.16, green: 0.35, blue: 0.59))
                    .accessibilityLabel("Speed: \(fast ? "Fast" : "Slow")")
                    .accessibilityHint("Slow (chorale) or Fast (tremolo): the organ's switch. Flip it and hear the speaker speed up or slow down, the heavy drum a few seconds behind the horn.")
                    if hub.leslieOn {
                        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                            Text(String(format: "%.1f turns/s", hub.core.horn)).font(.title3.monospacedDigit()).foregroundColor(.secondary)
                        }
                        .accessibilityLabel("How fast the horn spins now")
                    }
                }
                slider("Drive", $drive, 0...100, "How hard the Leslie's tube amp is pushed: warm grit")
                slider("Level", $level, 0...150, "How loud the spinning speaker is, beside the FM-1 itself")
                slider("Width", $width, 0...100, "How far it sweeps left and right")
                Button("Reset") {
                    drive = LeslieSettings.defaults.drive
                    level = LeslieSettings.defaults.level
                    width = LeslieSettings.defaults.width
                }
                .buttonStyle(.bordered)
                .accessibilityHint("The Leslie sliders back to where they start")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Best: hear only this iPad or iPhone").font(.headline).foregroundColor(Color(red: 1, green: 0.78, blue: 0.35))
                    Text("A real Leslie is all spin. The FM-1's own output stays dry: it plays the sound plain at the same time and hides the spin. Listen through this iPad's or iPhone's speaker or headphones, with the FM-1's own output turned down.")
                        .foregroundColor(.secondary)
                }
                Text("Needs the FM-1 plugged in over USB: its sound comes in over the cable (Bluetooth carries no sound).")
                    .font(.callout).foregroundColor(.secondary)
            }
            .padding(22)
        }
        .frame(minWidth: 360, idealWidth: 440, minHeight: 520)
        .tint(Spyglass.brassLight)
        .onAppear { hub.core.setLeslie(settings) }
        .onChange(of: settings) { _, s in hub.core.setLeslie(s) }
    }

    private func slider(_ name: String, _ value: Binding<Int>, _ range: ClosedRange<Double>, _ tip: String) -> some View {
        let d = Binding<Double>(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) })
        return VStack(alignment: .leading, spacing: 2) {
            HStack { Text(name).font(.headline); Spacer(); Text("\(value.wrappedValue)%").monospacedDigit().foregroundColor(.secondary) }
            Slider(value: d, in: range, step: 1)
                .accessibilityLabel(name).accessibilityValue("\(value.wrappedValue) percent").accessibilityHint(tip)
        }
    }

    private func turn(_ on: Bool) {
        starting = true
        problem = nil
        hub.core.setLeslie(settings)
        Task {
            problem = await hub.leslie(on: on)
            starting = false
        }
    }
}

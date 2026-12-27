// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import CoreAudioKit
import SwiftUI

@main
struct FM1MirrorApp: App {
    @StateObject private var mirror = Mirror()


    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(mirror)
                .preferredColorScheme(.dark)
                .statusBarHidden()
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var mirror: Mirror
    @AppStorage("spyglass") private var spyglassOn = true
    @State private var bluetooth = false
    @State private var wifiBox = false
    @State private var sampler = false
    @State private var leslie = false
    @State private var slots = false
    @State private var slotsAt = CGRect.zero
    @ObservedObject private var hub = AudioHub.shared

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            VStack(spacing: 0) {
                Group {
                    if wide {
                        HStack(spacing: 12) { screen; if spyglassOn { glass } }
                    } else {
                        VStack(spacing: 12) { screen; if spyglassOn { glass } }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                bar
            }
            .background(Color.black.ignoresSafeArea())
        }
        .sheet(isPresented: $bluetooth) { BluetoothPicker().ignoresSafeArea() }
        .sheet(isPresented: $wifiBox) { WifiBox().environmentObject(mirror) }
        .sheet(isPresented: Binding(get: { mirror.pairShown && !wifiBox }, set: { if !$0 { mirror.pairShown = false } })) {
            PairBox().environmentObject(mirror).interactiveDismissDisabled()
        }
        // the Sampler: full screen over the app, so the FM-1's screen never shrinks for it
        .fullScreenCover(isPresented: $slots) { SlotsView(bridge: mirror.bridge, openedAt: slotsAt) }
        .fullScreenCover(isPresented: $sampler) { SamplerView().environmentObject(mirror) }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true      // a screen to look at: don't dim it
            #if DEBUG
            Demo.start(mirror)
            if ProcessInfo.processInfo.arguments.contains("-slots") { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { slots = true } }
            if ProcessInfo.processInfo.arguments.contains("-sampler") { sampler = true }   // test builds: open it at once
            #endif
        }
    }

    // ---- the FM-1's screen, or what to do

    @ViewBuilder private var screen: some View {
        ZStack {
            Color.black
            if let image = mirror.image, case .showing = mirror.state {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(mirror.smooth ? .high : .none)
                    .aspectRatio(1, contentMode: .fit)
            } else {
                panel
            }
        }
        .aspectRatio(1, contentMode: .fit)
        // the Wi-Fi lamp in the black beside the screen (as on Android), not over its first letters: at its left when
        // there's room there (iPad, landscape), else just above its top left corner (iPhone upright)
        .overlay { if mirror.overWifi { GeometryReader { g in
            let side = g.frame(in: .global).minX >= 52
            WifiLamp().position(x: side ? -26 : 22, y: side ? 24 : -26)
        } } }
        .layoutPriority(1)
    }

    @ViewBuilder private var panel: some View {
        VStack(spacing: 14) {
            switch mirror.state {
            case .noFm1:
                Text("No FM-1 yet").font(.largeTitle.bold()).foregroundColor(Spyglass.brassLight)
                Text("Plug the FM-1 in with its USB cable (an iPad with Lightning needs Apple's USB 3 Camera Adapter), or connect it over Bluetooth.")
                    .multilineTextAlignment(.center)
                Text("Or over Wi-Fi, if its firmware has it: hold PLAY on the FM-1 for 2 seconds, and it shows its network name and password on its screen.")
                    .multilineTextAlignment(.center)
                HStack(spacing: 14) {
                    Button { bluetooth = true } label: { Label("Bluetooth…", systemImage: "dot.radiowaves.left.and.right") }
                    Button { wifiBox = true } label: { Label("Wi-Fi…", systemImage: "wifi") }
                }
                .buttonStyle(.borderedProminent).tint(Spyglass.brass)
            case .waiting where mirror.wifi != nil && mirror.pairAsk:
                Text("Hold PLAY on the FM-1 for 2 seconds").font(.largeTitle.bold()).foregroundColor(Spyglass.brassLight)
                    .multilineTextAlignment(.center)
                Text("That lets this \(UIDevice.current.model) in over Wi-Fi. Or type the code the FM-1 shows: tap Wi-Fi: code.")
                    .multilineTextAlignment(.center)
            case .waiting where mirror.wifi != nil:
                Text("FM-1 found over Wi-Fi").font(.largeTitle.bold()).foregroundColor(Spyglass.brassLight)
                Text("Waiting for the FM-1's screen over Wi-Fi…").multilineTextAlignment(.center)
            case .waiting(let name):
                Text("FM-1 found").font(.largeTitle.bold()).foregroundColor(Spyglass.brassLight)
                Text("\(name)\(mirror.firmware.map { " · \($0)" } ?? "")").foregroundColor(.secondary)
                Text("It isn't sending its screen. That needs a Big Screen firmware on the FM-1 (see FM-1 Big Screen's page on GitHub). The spyglass works with any firmware.")
                    .multilineTextAlignment(.center)
            case .showing:
                ProgressView()
            }
        }
        .font(.title3)
        .foregroundColor(.white)
        .padding(28)
    }

    private var glass: some View {
        Spyglass(notes: mirror.shownNotes, chord: mirror.shownChord, velocity: mirror.shownVelocity, sound: mirror.sound)
            .aspectRatio(1, contentMode: .fit)
    }

    // ---- the bar

    @Environment(\.horizontalSizeClass) private var sizeClass

    // iPad (and big iPhones in landscape): one row with words. iPhone upright: icons for Bluetooth, Keys, the look, the
    // Sampler and the Leslie, and the status on its own line, so no word is ever squeezed letter by letter. Too narrow
    // still: icons only, then a row that scrolls sideways (the bar never grows taller: the FM-1's screen keeps its room).
    private var bar: some View {
        let compact = sizeClass == .compact
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                barRow(icons: compact, status: !compact)
                barRow(icons: true, status: !compact)
                ScrollView(.horizontal, showsIndicators: false) { barRow(icons: true, status: false) }
            }
            if compact { statusText }
        }
        .popover(isPresented: $leslie) { LesliePanel().presentationCompactAdaptation(.sheet) }
        .font(.body.weight(.semibold))
        .tint(Spyglass.brassLight)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.11))
    }

    private func barRow(icons: Bool, status: Bool) -> some View {
        HStack(spacing: icons ? 14 : 10) {
            Button { bluetooth = true } label: { Label("Bluetooth", systemImage: "dot.radiowaves.left.and.right") }
                .labelStyle(BarLabel(iconOnly: icons))
            Button { if mirror.pairAsk { mirror.showPair() } else { wifiBox = true } } label: {
                Label(mirror.pairAsk ? "Wi-Fi: code" : mirror.overWifi ? "Wi-Fi: on" : "Wi-Fi", systemImage: "wifi")
            }
                .labelStyle(BarLabel(iconOnly: icons))
                .foregroundColor(mirror.overWifi ? WifiLamp.green : nil)
            Menu {
                Picker("Keys", selection: $mirror.keysChoice) {
                    Text("Auto (the first keyboard)").tag("auto")
                    Text("Off").tag("off")
                    ForEach(mirror.keyboards, id: \.self) { Text($0).tag($0) }
                }
                Picker("Plays FM-1 track", selection: $mirror.trackChannel) {
                    Text("Selected track (follows the FM-1)").tag(TrackFollow.selected)
                    Text("Track 1").tag(1)
                    Text("Track 2").tag(2)
                    Text("Track 3").tag(3)
                    Text("Drums").tag(10)
                }
            } label: { Label("Keys: " + (mirror.keyboard.map { $0 + " · " + trackShort } ?? "none"), systemImage: "pianokeys") }
                .labelStyle(BarLabel(iconOnly: icons))
            Menu {
                Picker("Look", selection: $mirror.lookName) {
                    ForEach(Codec.Look.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
            } label: { Label(mirror.look.rawValue, systemImage: "paintpalette") }
                .labelStyle(BarLabel(iconOnly: icons))
            Button { sampler = true } label: { Label("Sampler", systemImage: "square.grid.4x3.fill") }
                .labelStyle(BarLabel(iconOnly: icons))
                .accessibilityHint("16 pads, steps, loops, and recording the FM-1, full screen")
            Button { slots = true } label: { Label("Slots", systemImage: "waveform.path.badge.plus") }
                .labelStyle(BarLabel(iconOnly: icons))
                .accessibilityHint("The Slot Editor: change SLOOP's four sample slots, full screen")
                .background(GeometryReader { g in Color.clear.onChange(of: g.frame(in: .global), initial: true) { _, f in slotsAt = f } })
            Button { leslie = true } label: { Label(hub.leslieOn ? "Leslie on" : "Leslie", systemImage: "fan.fill") }
                .labelStyle(BarLabel(iconOnly: icons))
                .foregroundColor(hub.leslieOn ? .orange : nil)
            Toggle(isOn: $mirror.smooth) { Text("Smooth").lineLimit(1).fixedSize() }.toggleStyle(.button)
            Toggle(isOn: $spyglassOn) { Text("Spyglass").lineLimit(1).fixedSize() }.toggleStyle(.button)
            if status {
                Spacer(minLength: 4)
                statusText
            }
        }
    }

    /// The track the keyboard plays, short: "Sel" (the one selected on the FM-1), 1, 2, 3 or "Dr".
    private var trackShort: String {
        switch mirror.trackChannel {
        case TrackFollow.selected: return "Sel"
        case 10: return "Dr"
        default: return "\(mirror.trackChannel)"
        }
    }

    private var statusText: some View {
        Text(status).font(.callout.weight(.medium)).foregroundColor(.white.opacity(0.85)).lineLimit(1).truncationMode(.middle)
    }

    /// The bar's labels: one line always; just the icon when the bar is narrow (the words stay for VoiceOver).
    private struct BarLabel: LabelStyle {
        let iconOnly: Bool
        func makeBody(configuration: Configuration) -> some View {
            if iconOnly {
                configuration.icon.font(.title3).padding(.vertical, 2)
            } else {
                HStack(spacing: 6) { configuration.icon; configuration.title.lineLimit(1) }.fixedSize()
            }
        }
    }

    private var status: String {
        switch mirror.state {
        case .noFm1: return "No FM-1"
        case .waiting(let n), .showing(let n): return (mirror.wifi != nil ? "Wi-Fi · " : "") + "FM-1: " + (mirror.firmware ?? n)
        }
    }
}

/// Apple's own Bluetooth MIDI page: find the FM-1 ("FM1 Community_BLE" and the like) and connect. Once connected it
/// is a MIDI device like the USB one, and the mirror finds it by itself.
struct BluetoothPicker: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        let central = CABTMIDICentralViewController()
        let nav = UINavigationController(rootViewController: central)
        central.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in
            nav.dismiss(animated: true)
        })
        return nav
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

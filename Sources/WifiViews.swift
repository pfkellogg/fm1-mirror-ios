// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Patrick F. Kellogg (AIKellogg). FM-1 Big Screen for iPad and iPhone.
import SwiftUI
import UIKit

/// The FM-1's own Wi-Fi network: its name and password (shown on its screen), saved; iOS asked to join it. When iOS
/// won't let the app join (a build without the Hotspot Configuration capability), it says to join in Settings.
struct WifiBox: View {
    @EnvironmentObject var mirror: Mirror
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var password = ""
    @State private var said = ""
    @State private var joining = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("As the FM-1 shows them on its screen: switch it on, or hold PLAY for 2 seconds, and the bottom of its screen shows WI-FI FM1-… and an 8-digit PASSWORD.")
                    TextField("Network name, e.g. FM1-0B65", text: $name)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textContentType(.none)
                    TextField("Password", text: $password)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.none)
                }
                .font(.title3)
                Section {
                    Button(joining ? "Joining…" : "Connect") { connect() }
                        .font(.title3.bold())
                        .disabled(joining || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    if !mirror.wifiName.isEmpty {
                        Button("Forget \(mirror.wifiName)", role: .destructive) {
                            WifiJoin.forget(mirror.wifiName)
                            mirror.wifiName = ""
                            mirror.wifiPassword = ""
                            name = ""
                            password = ""
                            said = ""
                        }
                    }
                }
                if !said.isEmpty {
                    Section { Text(said).font(.title3) }
                }
                Section {
                    Text("Or join it yourself in Settings > Wi-Fi. Either way the app finds the FM-1 by itself once this \(UIDevice.current.model) is on its network, and a USB cable always wins over Wi-Fi.")
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("FM-1 over Wi-Fi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear {
            name = mirror.wifiName
            password = mirror.wifiPassword
        }
    }

    private func connect() {
        let n = name.trimmingCharacters(in: .whitespaces), p = password.trimmingCharacters(in: .whitespaces)
        mirror.wifiName = n
        mirror.wifiPassword = p
        joining = true
        said = ""
        WifiJoin.join(n, p) { problem in
            joining = false
            if let problem {
                said = problem + " Open Settings > Wi-Fi, tap \(n) and type the password \(p.isEmpty ? "(none)" : p). Then come back: the app finds the FM-1 by itself."
                UIAccessibility.post(notification: .announcement, argument: problem)
            } else {
                said = "Joined \(n). Looking for the FM-1…"
                dismiss()
            }
        }
    }
}

/// The FM-1 asks for this device to be let in: hold PLAY 2 s (no reading needed), or type the code it shows.
struct PairBox: View {
    @EnvironmentObject var mirror: Mirror
    @State private var code = ""
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Hold PLAY on the FM-1 for 2 seconds")
                    .font(.system(size: 36, weight: .bold))
                    .foregroundColor(Spyglass.brassLight)
                    .accessibilityAddTraits(.isHeader)
                if mirror.pairWrong {
                    Text("That code didn't match. Look at the FM-1's screen and try again.")
                        .font(.title3.bold()).foregroundColor(.orange)
                }
                Text("That lets this \(UIDevice.current.model) in, until the FM-1 is switched off. A quick press still plays the music as always.")
                    .font(.title3)
                Text("Or type the code the FM-1 shows under WI-FI: HOLD PLAY (it changes after a minute):")
                    .font(.title3)
                TextField("Code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .focused($typing)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: code) { _, v in
                        let digits = String(v.filter(\.isNumber).prefix(4))
                        if digits != v { code = digits }
                    }
                HStack(spacing: 16) {
                    Button("Connect") { mirror.sendCode(code) }
                        .buttonStyle(.borderedProminent).tint(Spyglass.brass)
                        .disabled(code.count != 4)
                    Button("Not now") { mirror.pairNotNow() }
                        .buttonStyle(.bordered)
                }
                .font(.title3.bold())
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
    }
}

/// The FM-1 comes over Wi-Fi: a round green light beside the screen (ContentView places it), marked Wi-Fi.
struct WifiLamp: View {
    static let green = Color(red: 0.16, green: 0.9, blue: 0.31)

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().fill(WifiLamp.green.opacity(0.2)).frame(width: 22, height: 22)       // the glow
                Circle().fill(WifiLamp.green.opacity(0.4)).frame(width: 18, height: 18)
                Circle().fill(WifiLamp.green).frame(width: 13, height: 13)
                Circle().fill(Color(red: 0.82, green: 1, blue: 0.86)).frame(width: 4, height: 4)
                    .offset(x: -2.5, y: -2.5)                                                 // the shine
            }
            Text("Wi-Fi").font(.caption2.bold()).foregroundColor(Color(red: 0.47, green: 1, blue: 0.55))
        }
        .padding(4)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The FM-1 is connected over Wi-Fi")
    }
}

import SwiftUI
import UIKit
import UniCore

/// 设置（红线 ②：SwiftUI 只用在设置表单）。每一项绑自己的状态，改了当场写回。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var night = NightMode.isOn
    @State private var finger = InkPrefs.fingerDraws
    @State private var eraserMode = InkPrefs.eraserMode
    @State private var eraserRadius = InkPrefs.eraserRadius

    var body: some View {
        NavigationStack {
            Form {
                Section(L("Reading")) {
                    Toggle(L("Night Mode"), isOn: $night)
                        .onChange(of: night) { _, on in if NightMode.isOn != on { NightMode.toggle() } }
                }
                Section(L("Handwriting")) {
                    Toggle(L("Draw with Finger"), isOn: $finger)
                        .onChange(of: finger) { _, on in InkPrefs.fingerDraws = on }
                    Picker(L("Eraser"), selection: $eraserMode) {
                        ForEach(EraserMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .onChange(of: eraserMode) { _, m in InkPrefs.eraserMode = m }
                    HStack {
                        Text(L("Eraser Size"))
                        Slider(value: $eraserRadius, in: InkPrefs.eraserRange).accessibilityLabel(L("Eraser Size"))
                        Text("\(Int((eraserRadius * 200).rounded()))%").monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                    .onChange(of: eraserRadius) { _, r in InkPrefs.eraserRadius = r }
                }
                Section { Text(version) }
            }
            .navigationTitle(L("Settings"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
    }

    private var version: String {
        let i = Bundle.main.infoDictionary
        return String(format: L("Version %@ (%@)"), i?["CFBundleShortVersionString"] as? String ?? "?", i?["CFBundleVersion"] as? String ?? "?")
    }
}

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
    @AppStorage(PaddleOCR.engineKey) private var ocrEngine = OCRBackend.off
    @AppStorage(LocalOCR.addressKey) private var ocrAddress = ""
    @AppStorage(BackupService.enabledKey) private var backupEnabled = BackupService.enabledDefault
    @AppStorage(BackupService.intervalKey) private var backupHours = BackupService.intervalDefault
    @State private var ocrKey = PaddleOCR.apiKey()
    @State private var ocrStatus: String?
    @State private var ocrChecking = false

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
                ocrSection
                Section(L("Backups")) {
                    Toggle(L("Back up the library automatically"), isOn: $backupEnabled)
                        .onChange(of: backupEnabled) { _, _ in BackupService.shared.restartTimer() }
                    if backupEnabled {
                        Picker(L("Backup frequency"), selection: $backupHours) {
                            ForEach(BackupService.intervalChoices, id: \.self) { Text(BackupService.intervalTitle($0)).tag($0) }
                        }
                        .onChange(of: backupHours) { _, _ in BackupService.shared.restartTimer() }
                    }
                }
                Section { Text(version) }
            }
            .navigationTitle(L("Settings"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
    }

    /// 文字识别用哪个引擎（同 Mac 的设置）。
    private var ocrSection: some View {
        Section {
            Picker(L("OCR Engine"), selection: $ocrEngine) {
                Text(L("Off")).tag(OCRBackend.off)
                Text(L("Paddle OCR (API)")).tag(OCRBackend.paddle)
                Text(L("OCR Service on Your Mac")).tag(OCRBackend.local)
            }
            if ocrEngine == .paddle {
                SecureField(L("Paddle API Key"), text: $ocrKey).onChange(of: ocrKey) { _, k in PaddleOCR.setApiKey(k) }
            }
            if ocrEngine == .local {
                TextField(L("Service Address"), text: $ocrAddress, prompt: Text(verbatim: "http://192.168.1.20:8766"))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: ocrAddress) { _, _ in ocrStatus = nil }
                HStack {
                    Text(ocrChecking ? L("Checking…") : ocrStatus ?? L("Not checked yet"))
                    Spacer()
                    Button(L("Check Now"), action: checkOCR).disabled(ocrChecking)
                }
            }
        } header: {
            Text(L("Text Recognition (OCR)"))
        } footer: {
            if ocrEngine == .paddle { Text(L("Page images are sent to Paddle’s servers to be recognized.")) }
            if ocrEngine == .local { Text(L("The service must accept connections from your local network.")) }
        }
    }

    private func checkOCR() {
        ocrChecking = true
        Task {
            switch await LocalOCR.checkHealth() {
            case .badAddress: ocrStatus = L("Bad address")
            case .offline: ocrStatus = L("Service not running")
            case .online(true): ocrStatus = L("Running · model loaded")
            case .online(false): ocrStatus = L("Running · model unloaded")
            }
            ocrChecking = false
        }
    }

    private var version: String {
        let i = Bundle.main.infoDictionary
        return String(format: L("Version %@ (%@)"), i?["CFBundleShortVersionString"] as? String ?? "?", i?["CFBundleVersion"] as? String ?? "?")
    }
}

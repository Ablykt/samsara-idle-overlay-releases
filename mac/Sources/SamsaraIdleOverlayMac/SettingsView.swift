import AppKit
import ServiceManagement
import SwiftUI
import OverlayCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var onTestAlert: () -> Void
    /// Shows an opacity on the overlay while the slider moves; closing the window restores the saved value.
    var onPreviewOpacity: (Double) -> Void
    var onClose: () -> Void

    @State private var draft: AppSettings
    @State private var tokenInput = ""
    @State private var exemptText: String
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    init(model: AppModel, onTestAlert: @escaping () -> Void, onPreviewOpacity: @escaping (Double) -> Void, onClose: @escaping () -> Void) {
        self.model = model
        self.onTestAlert = onTestAlert
        self.onPreviewOpacity = onPreviewOpacity
        self.onClose = onClose
        _draft = State(initialValue: model.settings)
        _exemptText = State(initialValue: model.settings.exemptPlaceNames.joined(separator: "\n"))
    }

    var body: some View {
        Form {
            Section("Samsara") {
                HStack {
                    SecureField(model.hasToken ? "Saved in Keychain – paste to replace" : "Paste API token", text: $tokenInput)
                    Button("Paste") {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            tokenInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .help("Paste the API token from the clipboard")
                }
                if !tokenInput.isEmpty {
                    Text("Token entered (\(tokenInput.count) characters). Click Save to use it.")
                        .font(.caption).foregroundColor(.secondary)
                }
                HStack {
                    Text(model.status.label).foregroundColor(.secondary)
                    Spacer()
                    if model.hasToken {
                        Button("Remove token") { model.update(token: nil) }
                    }
                }
                HStack {
                    Text("Addresses: \(model.placesState)").foregroundColor(.secondary)
                    Spacer()
                    Button("Reload") { model.reloadPlaces() }.disabled(!model.hasToken)
                }
                Text("Needs read access to Vehicles (statistics) and Addresses.")
                    .font(.caption).foregroundColor(.secondary)
            }

            Section("Idling") {
                Stepper(value: $draft.thresholdMinutes, in: AppSettings.thresholdRange) {
                    Text("Show and alert after \(draft.thresholdMinutes) min idle")
                }
                Toggle("Notify when a vehicle passes the idle threshold", isOn: $draft.idleAlertsEnabled)
                Stepper(value: $draft.postIdleDisplayMinutes, in: AppSettings.postIdleRange) {
                    Text("Keep finished events for \(draft.postIdleDisplayMinutes) min")
                }
            }

            Section("Idle time colors") {
                ColorRulesEditor(rules: $draft.idleColorRules, usualColor: "amber", startMinutes: draft.thresholdMinutes)
            }

            Section("Stopped trucks") {
                Stepper(value: $draft.stoppedThresholdMinutes, in: AppSettings.stoppedThresholdRange) {
                    Text("Show and alert after \(draft.stoppedThresholdMinutes) min engine off")
                }
                Toggle("Notify when a truck stops outside a yard", isOn: $draft.stopAlertsEnabled)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Also exempt these addresses (one per line). Samsara yards are always exempt.")
                        .font(.caption).foregroundColor(.secondary)
                    TextEditor(text: $exemptText)
                        .font(.system(size: 12))
                        .frame(height: 60)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                }
            }

            Section("Engine-off time colors") {
                ColorRulesEditor(rules: $draft.stopColorRules, usualColor: "blue", startMinutes: draft.stoppedThresholdMinutes)
            }

            Section("Overlay and alerts") {
                Picker("Show active trucks in", selection: $draft.truckDisplay) {
                    ForEach(TruckDisplay.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Show the overlay automatically when trucks are active", isOn: $draft.showOverlayAutomatically)
                    .disabled(!draft.truckDisplay.usesWindow)
                Picker("Appearance", selection: $draft.appearance) {
                    ForEach(AppearancePreference.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Overlay opacity") {
                    HStack {
                        Slider(value: $draft.overlayOpacity, in: AppSettings.opacityRange)
                            .onChange(of: draft.overlayOpacity) { onPreviewOpacity($0) }
                        Text("\(Int((draft.overlayOpacity * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                Toggle("Play a sound with alerts", isOn: $draft.alertSound)
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { setLaunchAtLogin($0) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundColor(.red)
                }
                Button("Send a test alert", action: onTestAlert)
            }

            HStack {
                Spacer()
                Button("Cancel", action: onClose).keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .frame(minHeight: 560)
    }

    private func save() {
        var value = draft
        value.exemptPlaceNames = exemptText.split(whereSeparator: \.isNewline).map(String.init)
        model.update(settings: value)
        if !tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.update(token: tokenInput)
            tokenInput = ""
        }
        onClose()
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = "Couldn't change the login item: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

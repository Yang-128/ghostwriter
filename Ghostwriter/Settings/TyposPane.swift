import Input
import KeyboardShortcuts
import Proofing
import SwiftUI

struct TyposPane: View {
    @Environment(Preferences.self) private var preferences
    @Environment(AppServices.self) private var services
    @State private var apiKey = ""
    @State private var modelInput = ""
    @State private var hasAPIKey = false
    @State private var credentialError: String?
    @State private var modelError: String?

    var body: some View {
        @Bindable var preferences = preferences
        SettingsPaneView(pane: .typos) {
            Section {
                SettingRow(TyposSetting.typoFixes, isOn: $preferences.typoFixesEnabled)
                SettingRow(TyposSetting.autoFix, isOn: $preferences.autoFixTypos)
                    .disabled(!preferences.typoFixesEnabled)
                SettingRow(TyposSetting.sentenceCheck, isOn: $preferences.sentenceTypoCheck)
                    .disabled(!preferences.typoFixesEnabled)
                SettingRow(TyposSetting.holdBack, isOn: $preferences.suppressOnTypo)
                SettingRow(TyposSetting.ignoredWords) {
                    IgnoredWordsButton(words: $preferences.ignoredTypoWords)
                }
            } footer: {
                Text("Typos are checked on this Mac with the system dictionary and the suggestion model. Words you often write are never flagged.")
            }

            Section {
                SettingRow(TyposSetting.proofread, isOn: $preferences.proofreadEnabled)
                SettingRow(TyposSetting.proofreadOnTap, isOn: $preferences.proofreadsOnTap)
                    .disabled(!preferences.proofreadEnabled)
                SettingRow(
                    TyposSetting.proofreadTapKey,
                    subtitle: preferences.proofreadTapKey == .function
                        ? "Set \u{201C}Press \u{1F310} key to\u{201D} to \u{201C}Do Nothing\u{201D} in Keyboard settings." : nil
                ) {
                    Picker("Key", selection: $preferences.proofreadTapKey) {
                        ForEach(TapKey.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                .disabled(!preferences.proofreadEnabled || !preferences.proofreadsOnTap)
                SettingRow(TyposSetting.proofreadShortcut) {
                    KeyboardShortcuts.Recorder(for: .proofread)
                }
                .disabled(!preferences.proofreadEnabled)
            } header: {
                Text("Proofread")
            }

            Section {
                SettingRow(TyposSetting.cloudProofread, isOn: $preferences.cloudProofreadingEnabled)
                    .disabled(!hasAPIKey || !preferences.cloudProofreadingConfiguration.isValid)
                SettingRow(TyposSetting.cloudProvider) {
                    Picker("Provider", selection: $preferences.cloudProofreadingProvider) {
                        ForEach(CloudProofreadingProviderID.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                HStack {
                    TextField("Model identifier", text: $modelInput)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveModel)
                    Button("Save Model", action: saveModel)
                        .disabled(modelInput.trimmingCharacters(in: .whitespacesAndNewlines) == preferences.cloudProofreadingModel)
                    if preferences.cloudProofreadingModel != preferences.cloudProofreadingProvider.defaultModel {
                        Button("Default") { resetModel() }
                    }
                }
                if let modelError {
                    Text(modelError)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("Active model: \(preferences.cloudProofreadingModel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    SecureField("\(preferences.cloudProofreadingProvider.displayName) API key", text: $apiKey)
                        .textContentType(.password)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") { saveAPIKey() }
                        .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if hasAPIKey {
                        Button("Remove", role: .destructive) { removeAPIKey() }
                    }
                }
                if let credentialError {
                    Text(credentialError)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text(hasAPIKey ? "An API key for \(preferences.cloudProofreadingProvider.displayName) is stored in macOS Keychain." : "No API key is stored for \(preferences.cloudProofreadingProvider.displayName).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Cloud proofreading")
            } footer: {
                Text("Optional. When enabled, the text being proofread is sent to \(preferences.cloudProofreadingProvider.displayName) using \(preferences.cloudProofreadingModel). Create a Gemini API key in Google AI Studio. Keys are stored per provider in macOS Keychain. Inline typo detection and learning remain local.")
            }
        }
        .onAppear {
            modelInput = preferences.cloudProofreadingModel
            refreshCredentialStatus()
        }
        .onChange(of: preferences.cloudProofreadingProvider) { _, newProvider in
            if CloudProofreadingConfiguration.validatedModel(preferences.cloudProofreadingModel) == nil {
                preferences.cloudProofreadingModel = newProvider.defaultModel
            }
            modelInput = preferences.cloudProofreadingModel
            modelError = nil
            credentialError = nil
            apiKey = ""
            refreshCredentialStatus()
            if !hasAPIKey { preferences.cloudProofreadingEnabled = false }
        }
    }

    private var activeCredentials: any ProofreadingCredentialStore {
        services.cloudCredentials(for: preferences.cloudProofreadingProvider)
    }

    private func refreshCredentialStatus() {
        hasAPIKey = activeCredentials.hasCredential
    }

    private func saveModel() {
        guard let validated = CloudProofreadingConfiguration.validatedModel(modelInput) else {
            modelError = "Enter a valid model identifier using letters, numbers, hyphens, underscores, or single dots."
            return
        }
        preferences.cloudProofreadingModel = validated
        modelInput = validated
        modelError = nil
    }

    private func resetModel() {
        let fallback = preferences.cloudProofreadingProvider.defaultModel
        preferences.cloudProofreadingModel = fallback
        modelInput = fallback
        modelError = nil
    }

    private func saveAPIKey() {
        do {
            try activeCredentials.save(apiKey)
            apiKey = ""
            credentialError = nil
            refreshCredentialStatus()
        } catch {
            credentialError = error.localizedDescription
        }
    }

    private func removeAPIKey() {
        do {
            try activeCredentials.delete()
            preferences.cloudProofreadingEnabled = false
            apiKey = ""
            credentialError = nil
            refreshCredentialStatus()
        } catch {
            credentialError = error.localizedDescription
        }
    }
}

private struct IgnoredWordsButton: View {
    @Binding var words: [String]
    @State private var isShowing = false

    var body: some View {
        Button(words.isEmpty ? "None" : "\(words.count) \(words.count == 1 ? "word" : "words")\u{2026}") {
            isShowing = true
        }
        .disabled(words.isEmpty)
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            List {
                ForEach(words, id: \.self) { word in
                    HStack {
                        Text(word)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle.fill") {
                            words.removeAll { $0 == word }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 240, height: min(CGFloat(words.count) * 28 + 20, 320))
        }
    }
}

enum TyposSetting: SettingKey {
    case typoFixes, autoFix, sentenceCheck, holdBack, ignoredWords
    case proofread, proofreadOnTap, proofreadTapKey, proofreadShortcut, cloudProofread, cloudProvider

    var text: SettingText {
        switch self {
        case .typoFixes: SettingText("Suggest fixes for typos", subtitle: "Underlines a misspelled word and shows the fix below the line. Tab applies it; Esc stops flagging that word.", keywords: ["spelling", "correction", "autocorrect"])
        case .autoFix: SettingText("Fix obvious typos as you type", subtitle: "Automatically applies only high-confidence corrections, including unambiguous one-character insertions or omissions. Press Esc right after to undo.", keywords: ["spelling", "autocorrect", "automatic"])
        case .sentenceCheck: SettingText("Check the whole sentence as you type", subtitle: "Checks earlier words in the current sentence, even before you finish the sentence.", keywords: ["spelling", "sentence", "period"])
        case .holdBack: SettingText("Hold back suggestions after a likely typo", keywords: ["spelling"])
        case .ignoredWords: SettingText("Words not flagged", subtitle: "Words you kept with Esc or by undoing a fix.", keywords: ["ignore", "dictionary", "spelling", "learn"])
        case .proofread: SettingText("Proofread", subtitle: "Fixes spelling, grammar and punctuation in the text around the cursor, or in the selection. Only words with mistakes change. Do it again or press Esc right after to undo.", keywords: ["typo", "spelling", "grammar", "autocorrect", "correct"])
        case .proofreadOnTap: SettingText("Proofread when you tap a key on its own", keywords: ["modifier", "command", "tap"])
        case .proofreadTapKey: SettingText("Key to tap", keywords: ["modifier", "command", "option", "fn"])
        case .proofreadShortcut: SettingText("Proofread shortcut", keywords: ["hotkey"])
        case .cloudProofread: SettingText("Use cloud proofreading", subtitle: "Send the selected passage or text around the cursor to the configured cloud provider for conservative correction. Off by default.", keywords: ["api", "google", "gemini", "remote", "privacy"])
        case .cloudProvider: SettingText("Cloud provider", subtitle: "Credentials are stored separately per provider in macOS Keychain.", keywords: ["api", "google", "gemini", "provider", "model"])
        }
    }
}

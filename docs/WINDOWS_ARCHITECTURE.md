# Shared proofreading core & Windows architecture (design only)

This document captures the shared-core audit and planned Windows architecture for issue #12. **Windows UI implementation is intentionally deferred** until the macOS app is stable.

## 1. Current import audit

### Platform-neutral (Foundation only)
- `GWCore`: `TypoFeedback.swift`, `KnownWordRanking.swift`, `DoubleTabGate.swift`, `AppPaths.swift`, `Hangul.swift`, `Snippet.swift`, `TextSpan.swift`, `TokenCounting.swift`, `AppRule.swift`, `CompletionLength.swift`, `EventMarker.swift`.
- `Proofing`: `TypoFix.swift` (including `TypoDecision`), `TypoJudge.swift`, `Proofread.swift`, `EditVerifier.swift`, `CaretWord.swift`, `Corrector.swift`, `FixProposer.swift`, `CorrectionScope.swift`, `Correction.swift`, `TextEdit.swift`, `EditPlan.swift`, `EditPlayback.swift`, `Contractions.swift`, `SpellingVariants.swift`.
- Cloud contract & request logic inside `Proofing/CloudProofreader.swift`: `ProofreadingProvider`, `ProofreadingHTTPTransport`, `ProofreadingProviderError`, `CloudProofreadingProviderID`, `CloudProofreadingConfiguration`, `GeminiProofreader`, `ProofreadingCredentialStore`.

### Platform-specific (macOS imports to isolate behind adapters)
| File | Import | Responsibility |
| --- | --- | --- |
| `Proofing/SpellCheck.swift` | `AppKit` | `NSSpellChecker` tokenization/dictionary/completion lookup |
| `Proofing/CloudProofreader.swift` | `Security` | `KeychainProofreadingCredentialStore` |
| `Proofing/ExampleProofreader.swift` | `NaturalLanguage` | Language detection / local example rewriting |
| `GWCore/Presence.swift` | `AppKit` | App presence notifications |
| `GWCore/FieldSnapshot.swift` | `CoreGraphics` | Caret geometry (`CGRect`) |
| `GWCore/AppIdentity.swift` | `Darwin` | `pid_t` |
| `GWCore/Log.swift` | `os` | Unified logging (`Logger`) |

## 2. Target shared-core boundary

Split into a platform-neutral core (`GhostwriterProofingCore`) plus thin platform adapter layers:

1. **Protocols owned by the core**
   - `SpellChecker`: checks a token, returns guesses/correction and short-word contextual candidates.
   - `CredentialStore` (already exists as `ProofreadingCredentialStore`): read/save/delete/presence per provider.
   - `HTTPTransport` (already exists as `ProofreadingHTTPTransport`): async HTTPS request execution.
   - `PreferencesStore`: typed settings & bounded typo-feedback persistence.
   - `TextContextBridge` / `TextEditorBridge`: read focused-field snapshot before/after caret and apply/revert bounded edits with stale-snapshot rejection.

2. **macOS adapter (existing app)**
   - Accessibility (`FocusTracker`), `CGEvent` keyboard monitoring, `TextInserter`, `NSSpellChecker`, login Keychain (`KeychainProofreadingCredentialStore`), `UserDefaults`, `URLSession`.

## 3. Planned Windows client strategy

- **UI / host shell**: Native .NET / WinUI 3 tray app (avoid heavyweight cross-platform UI frameworks).
- **Text capture & insertion**:
  - Primary: Windows UI Automation (`TextPattern` / `ValuePattern`) for reading context around the caret and verifying snapshots before applying edits.
  - Fallback for apps without full UIA edit support: low-level keyboard hook (`SetWindowsHookEx` `WH_KEYBOARD_LL`) + `SendInput` backspace/Unicode insertion, mirroring the macOS `TextInserter` fallback.
  - Long-term: evaluate Text Services Framework (TSF) for deep in-app composition and undo integration.
- **Spell checking**: Windows `ISpellChecker` (`Windows.Data.SpellChecking.SpellCheckerFactory`).
- **Secure credentials**: Windows Credential Manager (or DPAPI-protected store) scoped per provider.
- **Shared logic reuse**: Either compile the platform-neutral Swift core for Windows (Swift on Windows toolchain) behind a narrow C ABI, or port the small deterministic core (`TypoJudge`, `TypoDecision`, `TypoFeedback`, `KnownWordRanking`, `Proofread`, Gemini JSON contract) directly to C# with shared JSON test vectors. Decide based on Swift-on-Windows build reliability when implementation begins.
- **Limitations & permissions**:
  - Elevated (Admin) windows cannot receive `SendInput` or hooks from a standard-integrity process (UIPI).
  - Password fields and private browser windows must be excluded.
  - No background network traffic unless cloud proofreading is explicitly opted in.

## 4. Validation roadmap (deferred)

1. Extract `SpellChecker` and split `KeychainProofreadingCredentialStore` out of `CloudProofreader.swift` on macOS without behavior change.
2. Run shared-core unit tests independently of AppKit/WinUI.
3. Build a Windows PoC demonstrating local detection/correction in Notepad and a Chromium text field without an API key, plus optional Gemini proofreading with a user-supplied key.

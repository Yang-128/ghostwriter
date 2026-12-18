# Cloud proofreading

Cloud proofreading is optional and disabled by default.

## Configuration

1. Open Settings → Typos → Cloud proofreading.
2. Paste an OpenAI API key and choose Save.
3. Enable Use cloud proofreading.

The credential is stored in the macOS login Keychain. It is not stored in UserDefaults, source control, or logs. Remove deletes the Keychain item and disables cloud proofreading.

The current adapter sends requests to `https://api.openai.com/v1/responses` using `gpt-6-luna`. It sets the Responses API `store` flag to `false`, uses strict JSON-schema output, and asks the model to make only conservative spelling, grammar, and punctuation corrections.

## Data sent

When enabled, the passage selected for proofreading—or the bounded text around the caret—is sent to OpenAI. Inline typo detection, vocabulary learning, and correction feedback remain local. The app does not send typing telemetry through this provider.

API usage is billed to your OpenAI API account separately from any ChatGPT subscription. Do not enable this feature for confidential text unless sending that text to the configured provider is acceptable.

## Safeguards

- HTTPS endpoint validation.
- 25-second request timeout and a single bounded retry for transient network errors, HTTP 429, and 5xx responses.
- Cancellation propagates when proofreading is cancelled.
- Input is limited to 12,000 characters and response bodies to 1 MB.
- Output must match a strict JSON schema and be non-empty.
- Large rewrites are rejected, and original surrounding whitespace is preserved.
- Existing local scoring and spelling checks remain in the correction pipeline when the local scoring model is available. If the cloud request fails, Ghostwriter falls back to Apple's local proofreader when available; it avoids running the same suggestion model concurrently with its scoring pass.

## Tests

The Proofing test target uses an injected HTTP transport; tests do not make live API calls. The Keychain implementation still requires macOS integration testing. No real API key is included in the repository.

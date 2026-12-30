# Cloud proofreading

Cloud proofreading is optional and disabled by default.

## Configuration

1. Create a Gemini API key in [Google AI Studio](https://aistudio.google.com/apikey).
2. Open Settings → Typos → Cloud proofreading.
3. Paste the Google Gemini API key and choose Save.
4. Enable Use cloud proofreading.

The credential is stored in the macOS login Keychain. It is not stored in UserDefaults, source control, or logs. Remove deletes the Keychain item and disables cloud proofreading.

Ghostwriter uses Google's Gemini Developer API `generateContent` endpoint with configurable model selection (default `gemini-3.5-flash-lite`) under **Settings → Typos → Cloud proofreading**. Requests use JSON structured output and minimal thinking for low latency, skipping any `thought: true` response parts. The API key is sent in the `x-goog-api-key` header (never in the URL) and stored separately per provider in macOS Keychain.

## Data sent

When enabled, the passage selected for proofreading—or the bounded text around the caret—is sent to the selected cloud provider (currently Google Gemini). Inline typo detection, vocabulary learning, and correction feedback remain local. The app does not send typing telemetry through this provider.

API usage is subject to the quota and billing terms of the Google AI Studio / Gemini API project associated with the key. Do not enable this feature for confidential text unless sending that text to Google is acceptable.

## Safeguards

- HTTPS endpoint validation restricted to Google's Gemini API host.
- Model identifier validation (ASCII letters, digits, `-`, `_`, single `.`, max 128 characters) before saving or building the request URL.
- Per-provider Keychain credential isolation (`<bundle-id>.<provider>-cloud-proofreading`).
- 25-second request timeout and a single bounded retry for transient network errors, HTTP 429, and 5xx responses (non-transient 4xx errors such as 400 are not retried).
- Cancellation propagates when proofreading is cancelled.
- Input is limited to 12,000 characters and response bodies to 1 MB.
- Output must match a JSON schema, skip thought parts, and be non-empty.
- Large rewrites are rejected, and original surrounding whitespace is preserved.
- Existing local scoring and spelling checks remain in the correction pipeline when the local scoring model is available. If the cloud request fails, Ghostwriter falls back to Apple's local proofreader when available.

## Tests

The Proofing test target uses an injected HTTP transport; tests do not make live API calls. It covers Gemini request structure, thought-part skipping, HTTP 429/503 retries, non-retry HTTP 400, model validation, cancellation, rewrite rejection, and provider-scoped Keychain lifecycle. The Keychain implementation and live Gemini API call still require macOS testing. No real API key is included in the repository.

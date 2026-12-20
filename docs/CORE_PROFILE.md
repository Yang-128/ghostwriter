# Core profile

Ghostwriter's default preferences prioritize inline typing, local personalization, and typo correction. Existing users' saved preferences are not overwritten; these defaults apply when a preference has no stored value.

## Enabled by default

- Inline and mid-line suggestions.
- Typo detection, including sentence-end checks.
- High-confidence automatic typo fixes. The existing judge thresholds remain in force; ambiguous corrections are offered rather than silently applied.
- On-device writing memory and personalized ranking.

## Disabled by default

- Emoji suggestions.
- Long-form drafting.
- Screen-context enrichment and recent-window context.
- OCR and clipboard context.
- Selection actions.
- Manual proofreading and proofread-on-tap.

These switches remain individually configurable in Settings. The core profile does not remove the underlying features.

## Resource and privacy notes

- The local suggestion model remains the inference engine for inline completions and contextual typo judging.
- Clipboard monitoring is started only when clipboard context is enabled.
- Emoji indexing is lazy and is not initialized during ordinary startup.
- OCR remains disabled by default and is only prewarmed when enabled and permission is available.
- Writing memory and correction feedback remain on-device. Cloud proofreading is implemented as an explicit opt-in; when enabled, the proofread passage is sent to Google Gemini (gemini-3.5-flash-lite). Its API key is stored in macOS Keychain.
- Recent-window tracking still needs a deeper lifecycle audit; setting its context preference off does not, by itself, prove that every supporting object is never constructed.

## Validation still required

The default matrix needs an end-to-end macOS check for feature startup, shortcut registration, idle CPU/memory, model load, and typo-correction latency. Do not treat preference defaults alone as proof that disabled services perform no background work.

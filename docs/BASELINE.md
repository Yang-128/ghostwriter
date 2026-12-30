# Build and test baseline

Reference workflow for validating `feature/ghostwriter-lite-core` on macOS (Apple Silicon, Xcode 27.2, Swift 6.4.2).

## Commands

```bash
cd ~/ghostwriter
git pull origin feature/ghostwriter-lite-core

# 1. Run Swift package unit tests (includes Proofing, GWCore, Memory, Input, Capture, Overlay, Eval)
swift test --package-path Packages/GhostwriterKit

# 2. Generate Xcode project and build the macOS app (Debug uses ad-hoc signing)
xcodegen generate
xcodebuild -list -project Ghostwriter.xcodeproj
xcodebuild \
  -project Ghostwriter.xcodeproj \
  -scheme Ghostwriter \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/Ghostwriter \
  build

# 3. Launch Debug build
open ~/Library/Developer/Xcode/DerivedData/Ghostwriter/Build/Products/Debug/Ghostwriter.app
```

## Signing notes

- `Debug` builds use ad-hoc code signing in `project.yml` so local builds and CI succeed without a Developer ID certificate.
- `Release` retains Developer ID signing.
- `.github/workflows/ci.yml` runs `swift test --package-path Packages/GhostwriterKit`, `xcodegen generate`, and the Debug `xcodebuild` without overriding signing settings.

## Baseline evaluation

- Local typo evaluation: `gw-eval --typos <set>` (reports per-operation precision, recall, auto-fix coverage, and p50/p95 latency; see `docs/EVALUATION.md`).
- Local 600-character proofreading latency: `gw-eval --proofread <set> --latency-only`.
- Synthetic cloud proofreading validation: `python3 eval/scripts/benchmark_cloud.py --dry-run` (offline), or with `GEMINI_API_KEY` set for live Gemini latency/quality/token metrics.

## Recording results

When running this baseline locally, record:
- Exact Xcode/Swift versions and chip/memory.
- Pass/fail summary for `swift test` and `xcodebuild`.
- Any pre-existing failures or warnings distinguished from regressions.
- Local p50/p95 latency numbers from `gw-eval`.

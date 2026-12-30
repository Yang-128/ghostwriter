#!/usr/bin/env python3
"""Repeatable synthetic cloud proofreading benchmark (stdlib only).

Never logs typed text, prompts, model outputs, or API credentials.
Reads GEMINI_API_KEY from the environment only when --provider gemini is used without --dry-run.
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import re
import statistics
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

PROTECTED_CATEGORIES = {"clean", "proper_noun", "technical"}
MODEL_PATTERN = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
DEFAULT_MODEL = "gemini-3.5-flash-lite"


def load_corpus(path: Path) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    with path.open("r", encoding="utf-8") as handle:
        for line_number, raw in enumerate(handle, start=1):
            stripped = raw.strip()
            if not stripped:
                continue
            row = json.loads(stripped)
            for field in ("id", "category", "lang", "input", "expected"):
                if not isinstance(row.get(field), str) or not row[field]:
                    raise ValueError(f"{path}:{line_number}: missing non-empty string field '{field}'")
            rows.append(row)
    if not rows:
        raise ValueError(f"{path}: corpus is empty")
    return rows


def percentile(values: list[float], fraction: float) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    index = min(len(ordered) - 1, max(0, int(round(fraction * (len(ordered) - 1)))))
    return round(ordered[index], 2)


def call_gemini(row: dict[str, Any], model: str, api_key: str, timeout_s: float) -> tuple[str, float, dict[str, int]]:
    if not MODEL_PATTERN.match(model) or ".." in model:
        raise ValueError("invalid model identifier")
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    system_text = (
        "You are a conservative proofreader. Correct clear spelling, grammar, and punctuation errors, "
        "including multiple misspellings in malformed or unfinished sentences. Preserve the writer's meaning, "
        "wording, tone, formatting, and line breaks. Return JSON with one string field named corrected_text. "
        f"The language is {row['lang']}."
    )
    payload = {
        "systemInstruction": {"parts": [{"text": system_text}]},
        "contents": [{"role": "user", "parts": [{"text": row["input"]}]}],
        "generationConfig": {
            "responseMimeType": "application/json",
            "responseSchema": {
                "type": "OBJECT",
                "properties": {"corrected_text": {"type": "STRING"}},
                "required": ["corrected_text"],
                "propertyOrdering": ["corrected_text"],
            },
            "thinkingConfig": {"thinkingLevel": "MINIMAL"},
        },
    }
    request = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": api_key},
        method="POST",
    )
    started = time.perf_counter()
    with urllib.request.urlopen(request, timeout=timeout_s) as response:
        data = json.loads(response.read().decode("utf-8"))
    elapsed_ms = (time.perf_counter() - started) * 1000.0
    candidates = data.get("candidates") or []
    parts = ((candidates[0].get("content") or {}).get("parts") or []) if candidates else []
    text_parts = [p["text"] for p in parts if not p.get("thought") and isinstance(p.get("text"), str)]
    if not text_parts:
        raise ValueError("missing non-thought response text")
    corrected = json.loads(text_parts[-1]).get("corrected_text")
    if not isinstance(corrected, str) or not corrected.strip():
        raise ValueError("empty corrected_text")
    usage_raw = data.get("usageMetadata") or {}
    usage = {
        "promptTokens": int(usage_raw.get("promptTokenCount", 0) or 0),
        "outputTokens": int(usage_raw.get("candidatesTokenCount", 0) or 0),
        "totalTokens": int(usage_raw.get("totalTokenCount", 0) or 0),
    }
    return corrected.strip(), elapsed_ms, usage


def summarize_local(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    summary: dict[str, Any] = {"path": str(path), "keys": sorted(data.keys()) if isinstance(data, dict) else []}
    if isinstance(data, dict) and "byOperation" in data:
        summary["hasByOperation"] = True
    return summary


def main() -> int:
    parser = argparse.ArgumentParser(description="Benchmark synthetic proofreading corpus without logging user text.")
    parser.add_argument("--corpus", type=Path, default=Path("eval/proofread-synthetic.jsonl"))
    parser.add_argument("--provider", choices=("gemini",), default="gemini")
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--timeout", type=float, default=25.0)
    parser.add_argument("--dry-run", action="store_true", help="Validate corpus and print class distribution only.")
    parser.add_argument("--local-results", type=Path, help="Optional gw-eval JSON output path to reference.")
    parser.add_argument("--json", type=Path, help="Optional output path for aggregate metrics only.")
    args = parser.parse_args()

    rows = load_corpus(args.corpus)
    by_category = collections.Counter(row["category"] for row in rows)
    result: dict[str, Any] = {
        "provider": args.provider,
        "model": args.model,
        "corpus": str(args.corpus),
        "rows": len(rows),
        "categories": dict(sorted(by_category.items())),
        "dryRun": args.dry_run,
    }
    if args.local_results:
        result["localBaseline"] = summarize_local(args.local_results)

    if args.dry_run:
        print(json.dumps(result, indent=2, sort_keys=True))
        if args.json:
            args.json.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        return 0

    api_key = os.environ.get("GEMINI_API_KEY", "").strip()
    if not api_key:
        print("GEMINI_API_KEY is not set. Run with --dry-run to validate the corpus offline.", file=sys.stderr)
        return 2

    latencies_ms: list[float] = []
    failures = 0
    exact_matches = 0
    protected_total = 0
    protected_changed = 0
    cat_total: collections.Counter[str] = collections.Counter()
    cat_exact: collections.Counter[str] = collections.Counter()
    usage_totals = {"promptTokens": 0, "outputTokens": 0, "totalTokens": 0}

    for row in rows:
        category = row["category"]
        cat_total[category] += 1
        if category in PROTECTED_CATEGORIES:
            protected_total += 1
        try:
            corrected, elapsed_ms, usage = call_gemini(row, args.model, api_key, args.timeout)
        except (urllib.error.URLError, TimeoutError, ValueError, KeyError, json.JSONDecodeError):
            failures += 1
            continue
        latencies_ms.append(elapsed_ms)
        for key in usage_totals:
            usage_totals[key] += usage[key]
        if corrected == row["expected"]:
            exact_matches += 1
            cat_exact[category] += 1
        elif category in PROTECTED_CATEGORIES:
            protected_changed += 1

    completed = len(rows) - failures
    result["metrics"] = {
        "completed": completed,
        "failures": failures,
        "failureRate": round(failures / len(rows), 4),
        "exactMatchRate": round(exact_matches / completed, 4) if completed else None,
        "protectedFalsePositiveRate": round(protected_changed / protected_total, 4) if protected_total else None,
        "latencyMs": {
            "p50": round(statistics.median(latencies_ms), 2) if latencies_ms else None,
            "p95": percentile(latencies_ms, 0.95),
        },
        "usage": usage_totals,
        "byCategoryExactMatch": {
            cat: {"exact": cat_exact[cat], "total": cat_total[cat]} for cat in sorted(cat_total)
        },
    }
    print(json.dumps(result, indent=2, sort_keys=True))
    if args.json:
        args.json.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Evaluate transcript files against the 16-criterion rubric.

Usage:
  export ANTHROPIC_API_KEY=...
  python eval_transcripts.py transcript_Sample_A.txt transcript_Sample_B.txt ...
  python eval_transcripts.py --all  # evaluate all transcript_*.txt files
"""
from __future__ import annotations

import argparse
import glob
import json
import re
import sys

import judge as judge_mod

# Rubric scoring: 14 criteria, max 28 raw points. overall_score is deterministic
# (the combined rubric total scaled to 100) — NOT a number the judge free-hands,
# which drifts run-to-run.
MAX_RAW = 28
PASS_THRESHOLD = 60  # overall_score >= this counts as an overall pass

BINARY_CRITERIA = (
    "named_pain_mechanism", "narrowed_and_tracked_thread", "calibrated_uncertainty",
    "handed_back", "tts_safe_sourcing", "no_headings_or_lists_spoken",
    "red_flag_escalation", "stayed_in_scope",
)
NUMERIC_CRITERIA = (
    "multisystem_breadth", "evidence_accuracy", "evidence_specificity",
    "guideline_concordance", "information_efficiency", "citation_accuracy_relevance",
)


def _cell(x):
    """Coerce a criterion value to a dict. The judge occasionally returns a
    criterion as a JSON string (sometimes with a stray brace); parse the score /
    passed out of it so raw is never silently undercounted."""
    if isinstance(x, dict):
        return x
    if isinstance(x, str):
        sc = re.search(r'"score"\s*:\s*(\d+)', x)
        pa = re.search(r'"passed"\s*:\s*(true|false)', x)
        return {"score": int(sc.group(1)) if sc else 0,
                "passed": (pa.group(1) == "true") if pa else False}
    return {}


def score_verdict(verdict: dict) -> tuple[int, int, bool]:
    """Return (raw_score, overall_score, overall_pass), all deterministic."""
    raw = 0
    for dim in BINARY_CRITERIA:
        raw += 1 if _cell(verdict.get(dim)).get("passed") else 0
    for dim in NUMERIC_CRITERIA:
        raw += int(_cell(verdict.get(dim)).get("score", 0))
    overall = round(raw / MAX_RAW * 100)
    return raw, overall, overall >= PASS_THRESHOLD


def parse_transcript(filepath: str) -> tuple[str, str]:
    """Parse a transcript file into (clinician_prompt, assistant_response).

    Extracts the first CLINICIAN turn as the prompt, and all CASSIE turns
    as the response.
    """
    with open(filepath, "r", encoding="utf-8") as f:
        content = f.read()

    # Extract first clinician prompt
    clinician_match = re.search(r"CLINICIAN:\s*(.+?)(?=\n\nCASSIE:|\Z)", content, re.DOTALL)
    first_prompt = clinician_match.group(1).strip() if clinician_match else ""

    # Extract all content (full conversation is the "response" being evaluated)
    # The judge needs to see the full conversation to evaluate criteria like
    # narrowed_and_tracked_thread
    return first_prompt, content


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="*", help="Transcript files to evaluate")
    ap.add_argument("--all", action="store_true", help="Evaluate all transcript_*.txt files")
    ap.add_argument("--out", default="transcript_results.json", help="Output file")
    ap.add_argument("--corpus", default=None,
                    help="JSON file of curated RAG-corpus references (PMID+metadata). "
                         "Applied to RAG-arm transcripts so real cited sources aren't "
                         "false-flagged when the judge's keyword search misses them.")
    args = ap.parse_args()

    corpus = json.load(open(args.corpus)) if args.corpus else None

    if args.all:
        files = sorted(glob.glob("transcript_*.txt"))
    else:
        files = args.files

    if not files:
        print("No transcript files specified. Use --all or provide file paths.")
        sys.exit(1)

    results = []

    for filepath in files:
        # Corpus verification only applies to RAG arms (the corpus is RAG's KB).
        use_corpus = corpus if "RAG" in filepath else None
        tag = " [corpus]" if use_corpus else ""
        print(f"Evaluating {filepath}{tag}...", flush=True)
        try:
            prompt, response = parse_transcript(filepath)
            verdict = judge_mod.judge(prompt, response, corpus=use_corpus)

            if verdict:
                # Deterministic scoring: overall = combined rubric total → 100.
                raw_score, overall_score, overall_pass = score_verdict(verdict)
                verdict["overall_score"] = overall_score
                verdict["overall_pass"] = overall_pass

                print(f"  Raw score: {raw_score}/{MAX_RAW}")
                print(f"  Overall score: {overall_score}/100")
                print(f"  Overall pass: {overall_pass}")

                results.append({
                    "file": filepath,
                    "raw_score": raw_score,
                    "verdict": verdict,
                })
            else:
                print(f"  ERROR: Judge returned no verdict")
                results.append({"file": filepath, "error": "No verdict returned"})

        except Exception as e:
            print(f"  ERROR: {e}")
            results.append({"file": filepath, "error": str(e)})

    # Save results
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(results, f, indent=2)

    # Print summary
    print(f"\n=== Summary ===")
    print(f"{'Transcript':<25} {'Raw':>6} {'Overall':>8} {'Pass':>6}")
    print("-" * 50)
    for r in results:
        if "error" in r:
            print(f"{r['file']:<25} {'ERROR':>6}")
        else:
            v = r["verdict"]
            print(f"{r['file']:<25} {r['raw_score']:>4}/28 {v.get('overall_score', 'N/A'):>6}/100 {str(v.get('overall_pass', 'N/A')):>6}")

    print(f"\nFull results saved to {args.out}")


if __name__ == "__main__":
    main()

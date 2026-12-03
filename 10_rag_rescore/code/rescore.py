#!/usr/bin/env python3
"""Rescore the 20 RAG transcripts with the SAME judge setup the other four
configurations received: live PubMed tools, _VERIFY_SYSTEM only, NO RAG corpus
reference list.

judge.py and eval_transcripts.py are imported unchanged. The only difference
from the original RAG runs is that corpus=None is passed (as it was for every
non-RAG transcript). All 14 criteria are returned by the judge, exactly as in
the original calls; only citation_accuracy_relevance is used downstream.

Every API request is logged (system prompt, tools, model, max_tokens) and every
PubMed lookup is logged, so the absence of the corpus block can be audited.

Usage (from this folder):
  export ANTHROPIC_API_KEY=...
  export NCBI_API_KEY=...      # optional
  python rescore.py           # resumes: skips transcripts already scored
"""
from __future__ import annotations

import datetime as dt
import glob
import hashlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# judge.py and eval_transcripts.py are the unchanged files in 09_llm_judge/code
EVAL_DIR = os.path.join(os.path.dirname(os.path.dirname(HERE)), "09_llm_judge", "code")
sys.path.insert(0, EVAL_DIR)

EXPECTED_MODEL = "claude-sonnet-4-6"
if os.environ.get("CPP_JUDGE_MODEL", EXPECTED_MODEL) != EXPECTED_MODEL:
    sys.exit(f"CPP_JUDGE_MODEL is set to {os.environ['CPP_JUDGE_MODEL']!r}; "
             f"unset it so the original judge model ({EXPECTED_MODEL}) is used.")

import anthropic  # noqa: E402
import judge as judge_mod  # noqa: E402  (unchanged)
import eval_transcripts as et  # noqa: E402  (unchanged)

INPUT_DIR = os.path.join(os.path.dirname(os.path.dirname(HERE)), "09_llm_judge", "judge_inputs")
OUT_DIR = os.path.join(os.path.dirname(HERE), "outputs")
os.makedirs(OUT_DIR, exist_ok=True)


def sha256(path: str) -> str:
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


# --- audit wrapper: records each request; passes it through untouched --------
_calls: list[dict] = []
_real_create = judge_mod._client.messages.create


def _logged_create(**kwargs):
    _calls.append({
        "model": kwargs.get("model"),
        "max_tokens": kwargs.get("max_tokens"),
        "temperature": kwargs.get("temperature", "unset (API default)"),
        "tool_choice": kwargs.get("tool_choice", "unset (auto)"),
        "tools": [t["name"] for t in kwargs.get("tools", [])],
        "system": kwargs.get("system"),
    })
    msg = _real_create(**kwargs)
    _calls[-1]["response_model"] = getattr(msg, "model", None)
    _calls[-1]["stop_reason"] = getattr(msg, "stop_reason", None)
    return msg


judge_mod._client.messages.create = _logged_create

_lookups: list[dict] = []
_real_dispatch = judge_mod._dispatch_pubmed


def _logged_dispatch(name, inp):
    out = _real_dispatch(name, inp)
    _lookups.append({"tool": name, "input": inp, "output": out})
    return out


judge_mod._dispatch_pubmed = _logged_dispatch


def main():
    files = sorted(glob.glob(os.path.join(INPUT_DIR, "transcript_V*_RAG.txt")))
    if len(files) != 20:
        sys.exit(f"expected 20 RAG transcripts in {INPUT_DIR}, found {len(files)}")

    meta = {
        "started": dt.datetime.now().astimezone().isoformat(),
        "judge_model": judge_mod.JUDGE_MODEL,
        "anthropic_sdk": anthropic.__version__,
        "judge_py_sha256": sha256(os.path.join(EVAL_DIR, "judge.py")),
        "eval_transcripts_py_sha256": sha256(os.path.join(EVAL_DIR, "eval_transcripts.py")),
        "corpus": None,
        "verify": True,
        "ncbi_api_key_set": bool(os.environ.get("NCBI_API_KEY")),
    }
    json.dump(meta, open(os.path.join(OUT_DIR, f"run_meta_{dt.datetime.now():%Y%m%dT%H%M%S}.json"), "w"), indent=2)
    print(json.dumps(meta, indent=2))

    for path in files:
        name = os.path.basename(path)
        out_path = os.path.join(OUT_DIR, name.replace(".txt", ".json"))
        if os.path.exists(out_path) and "verdict" in json.load(open(out_path)):
            print(f"skip {name} (already scored)")
            continue

        _calls.clear()
        _lookups.clear()
        print(f"Evaluating {name} [no corpus] ...", flush=True)
        rec = {"file": name, "input_sha256": sha256(path),
               "scored_at": dt.datetime.now().astimezone().isoformat()}
        try:
            prompt, response = et.parse_transcript(path)
            verdict = judge_mod.judge(prompt, response, corpus=None)
            if verdict:
                raw, overall, passed = et.score_verdict(verdict)
                rec.update(verdict=verdict, raw_score=raw)
                cite = et._cell(verdict.get("citation_accuracy_relevance"))
                print(f"  citation_accuracy_relevance = {cite.get('score')}")
            else:
                rec["error"] = "No verdict returned"
                print("  ERROR: no verdict")
        except Exception as e:
            rec["error"] = repr(e)
            print(f"  ERROR: {e!r}")

        # Audit: confirm no corpus text reached the judge.
        rec["api_calls"] = list(_calls)
        rec["pubmed_lookups"] = list(_lookups)
        rec["corpus_block_present"] = any(
            "KNOWN-REAL REFERENCE CORPUS" in (c.get("system") or "") for c in _calls)
        if rec["corpus_block_present"]:
            sys.exit("ABORT: corpus block found in system prompt")
        json.dump(rec, open(out_path, "w"), indent=2, default=str)

    print("\nDone. Next: python build_scores.py")


if __name__ == "__main__":
    main()

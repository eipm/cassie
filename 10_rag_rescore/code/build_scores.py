#!/usr/bin/env python3
"""Build the updated item-score file from the uniform-protocol RAG rescores.

Only citation_accuracy_relevance for the 20 RAG rows is replaced. Every other
criterion and every non-RAG row is copied unchanged from the published file.
For the rows whose citation score changed, raw_28, unweighted_100 and both
composites are recomputed with the same formulas (verified to reproduce the published file to 4 decimals).

Writes (in outputs/, originals untouched):
  judge_item_scores_100_transcripts_uniform_citation.csv
  rag_citation_changes.csv
"""
from __future__ import annotations

import csv
import json
import os
import re
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), "09_llm_judge", "code"))
import eval_transcripts as et  # noqa: E402

OSF = os.path.dirname(os.path.dirname(HERE))
# The published (corpus-assisted) scores. The uniform file built here became the
# primary 03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv.
SCORES = os.path.join(OSF, "03_rubric_and_judge_scores/judge_item_scores_100_transcripts_original_corpus_assisted.csv")
WEIGHTS = os.path.join(OSF, "04_clinician_review/criterion_weights_by_rater.csv")
OUT = os.path.join(os.path.dirname(HERE), "outputs")
CRIT = "citation_accuracy_relevance"

W = {r["criterion"]: r for r in csv.DictReader(open(WEIGHTS))}
RJ_TOTAL = sum(float(w["weight_specialist_RJ"]) for w in W.values())


def composites(r):
    raw = sum(int(float(r[c])) for c in W)
    c3 = sum(float(r[c]) / float(w["scale_max"]) * float(w["weight_three_expert_normalized_avg_pct"])
             for c, w in W.items())
    rj = sum(float(r[c]) / float(w["scale_max"]) * float(w["weight_specialist_RJ"]) / RJ_TOTAL * 100
             for c, w in W.items())
    return raw, round(raw / 28 * 100), round(c3, 4), round(rj, 4)


def main():
    new = {}
    for v in range(1, 21):
        hits = [p for p in os.listdir(OUT) if re.match(rf"transcript_V{v:02d}_.*_RAG\.json$", p)]
        if len(hits) != 1:
            sys.exit(f"V{v:02d}: expected one rescore output, found {hits}")
        rec = json.load(open(os.path.join(OUT, hits[0])))
        if "verdict" not in rec:
            sys.exit(f"V{v:02d}: no verdict ({rec.get('error')}); rerun rescore.py")
        assert rec["corpus_block_present"] is False
        cell = et._cell(rec["verdict"][CRIT])
        new[f"V{v:02d}"] = (int(cell["score"]), cell.get("notes", ""), len(rec["pubmed_lookups"]))

    rows = list(csv.DictReader(open(SCORES)))
    fields = list(rows[0].keys())
    changes = []
    for r in rows:
        if r["arm"] != "RAG":
            continue
        old = dict(r)
        score, notes, n_lookups = new[r["vignette"]]
        r[CRIT] = str(score)
        if score != int(old[CRIT]):  # unchanged rows keep their published totals exactly
            r["raw_28"], r["unweighted_100"], r["composite_three_expert_100"], r["composite_RJ_100"] = \
                map(str, composites(r))
        changes.append({
            "vignette": r["vignette"],
            "citation_published": old[CRIT], "citation_uniform": score,
            "delta": score - int(old[CRIT]),
            "composite3_published": old["composite_three_expert_100"],
            "composite3_uniform": r["composite_three_expert_100"],
            "compositeRJ_published": old["composite_RJ_100"],
            "compositeRJ_uniform": r["composite_RJ_100"],
            "pubmed_lookups": n_lookups, "judge_notes": notes,
        })

    with open(os.path.join(OUT, "judge_item_scores_100_transcripts_uniform_citation.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields, lineterminator="\r\n")
        w.writeheader()
        w.writerows(rows)
    with open(os.path.join(OUT, "rag_citation_changes.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(changes[0].keys()), lineterminator="\r\n")
        w.writeheader()
        w.writerows(changes)

    # Descriptive summary only (inferential stats are run in R by the analysis team).
    print(f"{'vig':5}{'pub':>5}{'new':>5}{'Δ':>4}   composite3 pub → new")
    for c in changes:
        print(f"{c['vignette']:5}{c['citation_published']:>5}{c['citation_uniform']:>5}{c['delta']:>+4}   "
              f"{float(c['composite3_published']):.2f} → {float(c['composite3_uniform']):.2f}")
    pub = {(r["vignette"], r["arm"]): r for r in csv.DictReader(open(SCORES))}
    upd = {(r["vignette"], r["arm"]): r for r in rows}
    vigs = sorted({v for v, _ in pub})
    for label, d in (("published", pub), ("uniform", upd)):
        rag = [float(d[(v, "RAG")]["composite_three_expert_100"]) for v in vigs]
        ns = [float(d[(v, "NoScaffold")]["composite_three_expert_100"]) for v in vigs]
        cite = [int(d[(v, "RAG")][CRIT]) for v in vigs]
        diff = [a - b for a, b in zip(rag, ns)]
        print(f"\n[{label}] RAG composite mean {st.mean(rag):.2f} (SD {st.stdev(rag):.2f}); "
              f"RAG citation mean {st.mean(cite):.2f}; RAG − No Scaffold paired mean diff "
              f"{st.mean(diff):.2f}; RAG>NS in {sum(x > 0 for x in diff)}/20")


if __name__ == "__main__":
    main()

# RAG citation rescore (uniform verification protocol)

## Why

In the original scoring (`09_llm_judge/`), RAG transcripts alone were scored with the RAG corpus reference list added to the judge's instructions. The judge was told to treat a citation matching the list by journal, year and topic as a real, accurately attributed source. The other four configurations were scored without any list. Because the verification procedure differed, and because the list could reveal which configuration was being scored, the citation criterion (`citation_accuracy_relevance`, 0–3) was rescored for all 20 RAG transcripts with the setup used for the other four configurations.

## How

- Date: 30 November 2026.
- Judge: `claude-sonnet-4-6`, called through the unchanged `09_llm_judge/code/judge.py` with `corpus=None`. Settings: `max_tokens` 3000, temperature not set (API default 1.0), up to 12 turns, the same three PubMed tools, the same instructions.
- Inputs: the 20 RAG files in `09_llm_judge/judge_inputs/`, the same files scored originally.
- The judge returned all 14 criteria, as in the original calls. Only `citation_accuracy_relevance` replaces the original value; the other 13 RAG criteria are kept from the original scoring.
- These rescored values are used in the paper's primary analysis. The original values are reported as a sensitivity analysis.
- Every API request (model, settings, tools, system prompt) and every PubMed lookup with its result is logged in the per-transcript output. Each output file's `corpus_block_present` field confirms that the reference list was absent.

## Files

| File | Contents |
|---|---|
| `code/rescore.py` | Runs the judge on the 20 RAG transcripts (requires `ANTHROPIC_API_KEY`; `NCBI_API_KEY` optional). |
| `code/build_scores.py` | Builds the updated item-score file from the outputs. Recomputes `raw_28`, `unweighted_100` and both composites with the same formulas as `03_rubric_and_judge_scores/`. |
| `outputs/transcript_V##_*_RAG.json` | For each transcript: the full judge verdict (14 criteria with rationales), the request log, the PubMed lookup log, and the input-file hash. |
| `outputs/run_meta_*.json` | Run metadata: model, SDK version, SHA-256 of `judge.py` and `eval_transcripts.py`. |
| `outputs/judge_item_scores_100_transcripts_uniform_citation.csv` | The archived scores (`03_rubric_and_judge_scores/judge_item_scores_100_transcripts_original_corpus_assisted.csv`) with the 20 RAG citation scores replaced and the totals recomputed for the seven that changed. All other rows and criteria are unchanged. This file is identical to the primary `03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv`. |
| `outputs/rag_citation_changes.csv` | Original vs rescored citation score for each RAG transcript, the effect on the composites, and the judge's rationale. |

## Changes

7 of 20 RAG citation scores changed; the RAG citation mean went from 1.80 to 1.65.

| Vignette | Manuscript case | Original | Rescored |
|---|---|---|---|
| V04 | D4 | 2 | 1 |
| V05 | D5 | 2 | 1 |
| V06 | D6 | 2 | 3 |
| V12 | T2 | 2 | 1 |
| V16 | T6 | 3 | 2 |
| V19 | T9 | 2 | 1 |
| V20 | T10 | 1 | 2 |

The judge is not deterministic (temperature 1.0), so some of these differences reflect run-to-run variation as well as the removal of the reference list.

## Reproduce the score file

```
cd 10_rag_rescore
python code/build_scores.py
```

`build_scores.py` makes no API calls. It imports `09_llm_judge/code/eval_transcripts.py`, which loads `judge.py`, so the `anthropic` package (`09_llm_judge/code/requirements.txt`) must be installed. Rerunning `code/rescore.py` calls the API and will not reproduce the scores exactly, because the judge is not deterministic.

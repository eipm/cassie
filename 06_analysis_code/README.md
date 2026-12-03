# Analysis code

`CASSIE_statistical_analysis/` contains the R code and outputs for every statistical analysis in the paper (R 4.5.3; package versions in `required_packages.csv`). Its own `README.txt` describes each folder and the analysis conventions.

**The results in the revised manuscript are in `08_round_2/`.** They use the primary scores (`03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv`). Folders `01_`–`06_` reproduce the earlier, archived analyses.

| Folder | Contents |
|---|---|
| `01_clinical/` | Weighted analysis using R.J.'s weights (`CPP_rubric_weights_BLINDED_RJ.xlsx`), mixed models, Friedman and rank-point tests, and the criterion-level analysis. The primary analysis uses the three-clinician averaged weights (`06_averaged_weights/`), which were not prospectively specified. |
| `02_language/` | Readability, GPT-2 perplexity and integrated language metrics |
| `03_clinician_agreement/` | Item agreement, criterion kappas and composite ICCs for Rater_A, Rater_B and the LLM judge |
| `04_score_sensitivity/` | Alternative weights, invariant-criteria sensitivity, bootstrap intervals and tie-corrected Wilcoxon contrasts with Holm correction |
| `05_configuration_rankings/` | Independent checks of the ranking tables |
| `06_averaged_weights/` | Three-clinician averaged-weight composite (each clinician's weights normalized, then averaged) and its inferential tests |
| `07_figures/` | Figures 2, 3 and S1 at 300 dpi and their plot data (Figure 2 is the Round 2 version; the archived plot data are in `figure2_archived_plot_data.csv`) |
| `08_round_2/` | Round 2 analysis for the revised manuscript: composite, ranking, criterion-level, sensitivity and clinician agreement results from the primary scores (see `08_round_2/README.md`) |
| `support/` | Optional Python preparation and independent numerical checks |
| `reference_results/`, `checks/` | Frozen reference tables, run logs, session information, numerical reproduction check and file checksums |

## Running

From inside `CASSIE_statistical_analysis/`:

```
Rscript run_analysis.R round2 ../../03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv   # revised manuscript
Rscript run_analysis.R all                 # archived analyses
Rscript checks/verify_reproduction.R       # checks the archived analyses against the frozen reference tables
```

The archived run takes about five minutes. The archived analyses start from the saved criterion scores in `01_clinical/data/cpp_eval_results.xlsx` (the archived scores, `03_rubric_and_judge_scores/judge_item_scores_100_transcripts_original_corpus_assisted.csv`); the Round 2 analysis starts from the primary score file. It does not regenerate transcripts or call the LLM judge; the judge code is in `09_llm_judge/`.

## Rater anonymization

The two independent clinician raters (attending pain medicine physicians) appear as Rater_A and Rater_B, matching `04_clinician_review/`. After anonymization the full analysis was rerun, and every numerical output matched the run of the non-anonymized code exactly (details at the top of `CASSIE_statistical_analysis/README.txt`).

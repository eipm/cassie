# Round 2 analysis (revised manuscript)

These are the statistical results reported in the revised manuscript and supplement. They use the primary scores, in which all five configurations were scored with the same citation verification procedure (`03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv`; the 20 RAG citation scores come from `10_rag_rescore/`). The other folders in `CASSIE_statistical_analysis/` reproduce the earlier, archived analyses.

## Run

From `CASSIE_statistical_analysis/`:

```
Rscript run_analysis.R round2 ../../03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv
```

Results are written to `08_round_2/results/`, and Figures 2 and S1 to `08_round_2/results/figures/`. The analysis starts from the saved item scores and makes no API calls. The script stops unless the supplied file differs from the archived scores only in RAG citation ratings.

`R/round_2_analysis.R` reuses the statistical functions from `04_score_sensitivity/` and `06_averaged_weights/` (exact Wilcoxon signed-rank, rank-biserial bootstrap, vectorized Friedman permutation test, ICC(A,1), kappa). It uses the same seeds as the earlier analysis: 4628459 for the mean-difference bootstrap, 20261126 and 20261127 for the permutation tests.

## Results files

| File | Manuscript |
|---|---|
| `composite_descriptives.csv` | Table 2 |
| `composite_omnibus.csv` | Friedman tests, five configurations and three advanced (Section 3.1) |
| `composite_contrasts.csv` | Table 3 (`holm_advanced_control6`) and Table S4G (`holm_all10`) |
| `composite_sensitivity_omnibus.csv`, `composite_sensitivity_contrasts.csv` | Table S4H (archived scores, citation criterion omitted, T5 omitted) and the invariant-criteria analysis |
| `invariant_criteria_sensitivity.csv` | Table S4E |
| `rank_summary.csv`, `first_place_inference.csv`, `rank_point_contrasts.csv`, `figure2_rank_frequencies.csv` | Section 3.2 and Figure 2 |
| `criterion_omnibus.csv`, `criterion_contrasts.csv` | Section 3.3 and Table S1 |
| `matched_item_scores.csv`, `matched_composite_agreement.csv`, `matched_criterion_agreement.csv`, `matched_case_composites.csv`, `matched_rank_points.csv` | Section 3.6 and Tables S4A–S4D |
| `case_composite_scores.csv` | Composite score for each transcript |
| `citation_rating_changes.csv` | The seven RAG citation ratings that differ from the archived scores |

The figures shipped with the paper (Figure 2 and Figure S1) are in `07_figures/results/`. `07_figures/results/figure2_plot_data.csv` holds the Round 2 rank frequencies; the archived version is `figure2_archived_plot_data.csv`.

## Check

The results in this folder were regenerated from the repository files on 3 December 2026 and match every value reported in the revised manuscript and supplement. Figure export needs the `ggplot2` and `tidyr` packages.

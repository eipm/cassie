<p align="center">
    <img src="images/cassie_logo_red.svg" width="72" alt="CASSIE logo"><br>
    Clinician-facing decision support for chronic pelvic pain
</p>

# CASSIE: specialist-authored scaffolding for chronic pelvic pain decision support — study materials

[![Paper](https://img.shields.io/badge/paper-10.3390%2Fjpm16120634-B31B1B?style=flat)](https://doi.org/10.3390/jpm16120634) [![DOI](https://img.shields.io/badge/DOI-10.5281%2Fzenodo.24799970-blue.svg)](https://doi.org/10.5281/zenodo.24799970) [![Website](https://img.shields.io/badge/website-eipm.github.io%2Fcassie-B31B1B?style=flat)](https://eipm.github.io/cassie/) [![Data: CC BY 4.0](https://img.shields.io/badge/data-CC%20BY%204.0-lightgrey.svg)](LICENSE) [![Code: MIT](https://img.shields.io/badge/code-MIT-yellow.svg)](LICENSE-CODE)

Data and materials for the manuscript "Specializing Large Language Models for Low-Evidence Clinical Domains: A Comparative Evaluation of AI Agent CASSIE in Chronic Pelvic Pain", published in the *Journal of Personalized Medicine* (2026, 16(12), 634; [doi:10.3390/jpm16120634](https://doi.org/10.3390/jpm16120634)).

CASSIE (Conversational Agent for Supportive Solutions and Information about Endometriosis) is a voice-based, clinician-facing decision-support agent built on ElevenLabs with Claude Opus 4.8 as the reasoning model. Twenty synthetic chronic pelvic pain vignettes (10 diagnostic, 10 treatment) were each run once under five configurations, giving 100 conversations. Each transcript was scored by an LLM judge (Claude Sonnet 4.6, model ID `claude-sonnet-4-6`) on a 14-criterion rubric. A subset of 10 transcripts was also scored independently by two clinicians.

No patient data were used. All vignettes are synthetic.

## Configurations

| Code in files | Configuration |
|---|---|
| NoScaffold | No Scaffold (neutral system prompt) |
| Basic | Basic Prompt |
| Advanced | Advanced System Prompt |
| MCP | Advanced System Prompt + PubMed via Model Context Protocol |
| RAG | Advanced System Prompt + retrieval-augmented generation |

Vignettes V01–V10 are the diagnostic arm (Dx); V11–V20 are the treatment arm (Tx). V07 and V17 are the two red-flag scenarios (complex adnexal mass with features of possible malignancy).

## Contents

| Folder | Contents |
|---|---|
| `01_vignettes/` | The 20 vignettes and the two standardized five-question sequences (also in Appendix A of the paper). |
| `02_transcripts/` | All 100 conversation transcripts, one file per vignette × configuration, plus `transcript_manifest.csv`. |
| `03_rubric_and_judge_scores/` | The 14-criterion rubric as used by the judge, the original specialist weights and rationale, and the LLM judge's item-level scores and composite scores for all 100 transcripts (primary file, plus the archived scores used in a sensitivity analysis). |
| `04_clinician_review/` | Independent clinician scores for the 10-transcript subset (raters labelled Rater_A and Rater_B), alongside the LLM judge's scores, and the criterion weights of all three clinicians with their normalized average. |
| `05_reporting_checklist/` | Completed CHART checklist (Supplementary Table S3). |
| `06_analysis_code/` | R code, outputs and reproduction checks for all statistical analyses (raters anonymized). |
| `07_agent_configuration/` | ElevenLabs agent settings for the five configurations and the three system prompts (credentials and identifiers removed). |
| `08_rag_corpus/` | The documents in the RAG knowledge base, with PubMed IDs and bibliographic details (full texts are not redistributed). |
| `09_llm_judge/` | The LLM judge's code, the transcripts as it received them, and its scores and written rationales (including PubMed IDs checked) for all 100 transcripts. |
| `10_rag_rescore/` | Rescore of the citation criterion for the 20 RAG transcripts using the same judge setup as the other four configurations (no RAG reference list), with the code, full judge outputs, and request and PubMed-lookup logs. These scores are the ones used in the primary analysis. |

## Key files and variables

**`03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv`**: the scores used in the primary analysis, one row per transcript. All five configurations were scored with the same citation verification procedure: the 20 RAG citation scores come from the uniform rescore in `10_rag_rescore/`.
- `vignette`, `topic`, `task` (Dx/Tx), `red_flag` (1 = red-flag scenario), `arm` (configuration code), `scaffold` (0–4 ordinal)
- 14 criterion columns (see `rubric_14_criteria.csv` for scales and definitions)
- `raw_28`: unweighted sum of the 14 criteria (maximum 28)
- `unweighted_100`: `raw_28` ÷ 28 × 100, provided for transparency only
- `composite_three_expert_100`: the primary outcome in the paper. Each criterion score is divided by its maximum, multiplied by the three-clinician averaged weight (`weight_three_expert_normalized_avg_pct` in `04_clinician_review/criterion_weights_by_rater.csv`) and summed, giving a 0–100 score
- `composite_RJ_100`: the same composite with the original single-specialist (R.J.) weights, provided for transparency

**`03_rubric_and_judge_scores/judge_item_scores_100_transcripts_original_corpus_assisted.csv`**: the archived scores from the original scoring, in which RAG transcripts alone were scored with the RAG corpus reference list. Same columns. It differs from the primary file only in the citation score (and the totals) of seven RAG transcripts: V04, V05, V06, V12, V16, V19 and V20. The paper reports it as a sensitivity analysis.

`judge_raw_total_out_of_28_by_vignette.csv` and `judge_unweighted_percent_by_vignette.csv` are wide summaries of the primary file.

**`03_rubric_and_judge_scores/rubric_14_criteria.csv`**: criterion number, category, scale, the definition exactly as given to the judge, and the original specialist (R.J.) weight (1–10), normalized weight and rationale.

**`03_rubric_and_judge_scores/red_flag_scenarios_detail.csv`**: how each configuration escalated in the two red-flag scenarios (opening turn, condensed).

**`04_clinician_review/clinician_review_item_scores.csv`**: long format; `rater` (Rater_A, Rater_B, LLM_judge), `packet_code` (blinded code shown to raters), `vignette`, `configuration`, `criterion`, `score`.

**`04_clinician_review/criterion_weights_by_rater.csv`**: the 1–10 weight each independent clinician assigned to each criterion before reading any transcript, the original specialist (R.J.) weights, and `weight_three_expert_normalized_avg_pct`: each clinician's weights divided by their total (94, 111 and 119), then averaged, so each clinician contributes equally. These averaged weights define the primary composite.

## Notes on the judge

The judge scored each transcript in an independent session, blinded to configuration (transcript headers removed, agent speaker name standardized), returning structured scores through a tool call. For evidence accuracy and citation accuracy, the judge verified named studies and statistics against PubMed through the NCBI E-utilities API. In the original scoring, it was also given the RAG corpus reference list when scoring RAG transcripts. Because that procedure differed from the other configurations, the citation criterion for all 20 RAG transcripts was rescored without the list (`10_rag_rescore/`). The primary analysis uses the rescored values; the original values are kept as an archived sensitivity analysis. Judge settings are in `09_llm_judge/README.md`.

## Website

The website at [eipm.github.io/cassie](https://eipm.github.io/cassie/) is built from the files in this repository by [`scripts/build_site.py`](scripts/build_site.py) (MkDocs + Material). To preview it locally:

```bash
pip install -r website/requirements.txt
python3 scripts/build_site.py serve      # http://127.0.0.1:8000/
```

The study folders are never modified by the build; the site is generated into `build/`, which is not committed.

## Citation

If you use these materials, please cite the paper:

> De Barros V, Barot VD, Wang Y, Rubin JE, White RS, Lee EM, Mosadegh B, Sigaras A, Jotwani R. Specializing Large Language Models for Low-Evidence Clinical Domains: A Comparative Evaluation of AI Agent CASSIE in Chronic Pelvic Pain. *Journal of Personalized Medicine*. 2026;16(12):634. https://doi.org/10.3390/jpm16120634

To cite the materials themselves, use the Zenodo concept DOI [10.5281/zenodo.24799970](https://doi.org/10.5281/zenodo.24799970), which always resolves to the latest version. Citation metadata is in [`CITATION.cff`](CITATION.cff).

## Funding

The Nanette Laitman Education Scholar Award in Entrepreneurship at Weill Cornell Medicine.

## License

- Data, transcripts, prompts and documentation: [CC BY 4.0](LICENSE).
- Code (the LLM judge in `09_llm_judge/code/` and the analysis code in `06_analysis_code/`): [MIT](LICENSE-CODE).

Please cite the paper if you use these materials.

## Contact

Rohan Jotwani, MD, MBA (roj9068@med.cornell.edu), Department of Anesthesiology, NewYork-Presbyterian/Weill Cornell Medicine.

<p align="center">
  <a href="https://weill.cornell.edu/">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="images/wcm_logo_white.png">
      <img src="images/wcm_logo_color.png" alt="Weill Cornell Medicine" width="320">
    </picture>
  </a>
</p>

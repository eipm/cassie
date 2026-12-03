# Transcripts

100 Markdown files, one per vignette × configuration, named `V##_<condition>_<Dx|Tx>_<configuration>.md`. See `transcript_manifest.csv` for each file's vignette, the case code used in the manuscript (`manuscript_case`: D1–D10 = V01–V10, T1–T10 = V11–V20), task, condition and configuration, the name of the same transcript as given to the LLM judge (`judge_input_file`, in `09_llm_judge/judge_inputs/`), and, for the ten transcripts scored by clinicians, the blinded packet code (`clinician_packet_code`, as in `04_clinician_review/`).

Each file begins with a header (vignette, configuration, model, task) followed by the five-turn conversation. "Clinician" turns are the study team's spoken questions as transcribed by speech-to-text; "Cassie" turns are the agent's generated text. The header was removed before the transcripts were given to the LLM judge.

The V09 files carry the prefix `V09_centralsensitization_Dx` for historical reasons; V09 is the multifactorial diagnostic vignette (see `01_vignettes/README.md`).

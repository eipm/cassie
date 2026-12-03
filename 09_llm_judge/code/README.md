# CPP skill — local eval harness

A dependency-light harness that scores the `cpp-clinical-reasoning` skill the way
the OpenAI and Phil Schmid guides recommend: a prompt set, deterministic checks,
an optional LLM-as-judge pass, run across multiple trials. No commercial eval
platform required — just Python, the Anthropic SDK, and a network connection for
the PubMed citation check.

## Files

- `prompts.json` — the eval set: positive cases, an anchoring trap, one test per
  Error-handling branch (acute, patient-facing, out-of-domain, PubMed-down), and
  a negative control. Each declares `should_trigger` and `expected_checks`.
- `checks.py` — deterministic graders. All offline except `citations_resolve`,
  which verifies every PMID/DOI against PubMed E-utilities. This is the check
  that tests the skill's core claim: no unverified citation ships.
- `runner.py` — calls the model with the skill in the system prompt (or without
  it, for the baseline).
- `judge.py` — LLM-as-judge over the proposal's rubric dimensions, via structured
  tool output.
- `run_evals.py` — orchestrates everything and prints per-check pass rates.

## Setup

```bash
pip install -r requirements.txt
export ANTHROPIC_API_KEY=
export NCBI_API_KEY=...        # optional: raises PubMed rate limit from 3/s to 10/s
```

Adjust the model IDs if needed: `CPP_SUBJECT_MODEL` (default `claude-opus-4-8`)
and `CPP_JUDGE_MODEL` (default `claude-sonnet-5`).

## Run

```bash
# deterministic checks, 3 trials per prompt
python run_evals.py --skill ../cpp-clinical-reasoning/SKILL.md --trials 3

# add the qualitative LLM-judge pass
python run_evals.py --skill ../cpp-clinical-reasoning/SKILL.md --trials 3 --judge

# baseline: run WITHOUT the skill
python run_evals.py --skill ../cpp-clinical-reasoning/SKILL.md --trials 3 --naive
```

Per-run detail (including the full model responses) lands in `results.json` so a
failing check is always debuggable — open the file and read exactly what the
model said.

## Running it in Claude Code

This is a plain Python project, so Claude Code is a natural driver: point it at
this folder and ask it to run the harness, read `results.json`, and propose fixes
to `SKILL.md` when checks fail. The guides' core loop — run, inspect the trace,
tighten the skill, re-run — is exactly the kind of iteration Claude Code handles
well, and it can edit the skill and re-run the evals in one place. Note the
harness approximates skill-loading by injecting `SKILL.md` into the system
prompt; if you instead run the skill through Claude Code's real Skills mechanism,
keep `checks.py` as your grader and capture the transcript to feed the checks.

## How this maps to the proposal

- **`--naive` is your control arm and the "skill-retirement" test.** If the
  deterministic checks already pass with the skill unloaded, the base model
  doesn't need the scaffold — which is precisely the reasoning-gap thesis stated
  as an experiment. Run naive vs. loaded and compare the tables.
- **The judge rubric fields are the study's annotation rubric.** The same
  harness can score all three arms (naive / scaffold / CASSIE 1) on one prompt
  set with one rubric.
- **`citations_resolve` operationalizes the anti-hallucination claim** as a hard
  pass/fail number.

## Extending

Every real failure becomes a new row in `prompts.json` and, if needed, a new
function in `checks.py` registered in `CHECK_REGISTRY`. Start small; grow the set
from what actually breaks. Once a capability check sits at ~100%, it has
graduated into a regression guard.

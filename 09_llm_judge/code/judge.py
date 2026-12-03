"""LLM-as-judge for the 14 evaluation criteria.

Scores each criterion per the rubric in EVAL_METHODOLOGY.md. Uses Anthropic
tool-use to force a structured, parseable result. Use it selectively — it costs
more than deterministic checks.

When judge(..., verify=True) (the default), the judge is given live PubMed tools
(NCBI E-utilities) and runs an agentic loop: it looks up the studies the
assistant cited and confirms they exist and support the claim before scoring
citation_accuracy_relevance and evidence_accuracy. Pass verify=False for a
faster, network-free pass scored from the judge's own knowledge.

Note: PubMed verification covers journal articles and trials. guideline_concordance
is still scored from the judge's parametric knowledge (society guidelines like
ESHRE/ACOG/NICE are not all in PubMed) — validate against authoritative sources
for high-stakes use.
"""
from __future__ import annotations

import json
import os
import time
import urllib.parse
import urllib.request

from anthropic import Anthropic

JUDGE_MODEL = os.environ.get("CPP_JUDGE_MODEL", "claude-sonnet-4-6")

_client = Anthropic()

# --- Live PubMed verification tools (NCBI E-utilities) -----------------------
# Given to the judge so it can confirm a cited study actually exists and
# supports the claim, rather than guessing from memory.
_NCBI_BASE = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"
_NCBI_KEY = os.environ.get("NCBI_API_KEY")
_RATE = 0.11 if _NCBI_KEY else 0.34


def _ncbi(endpoint: str, params: dict) -> dict:
    if _NCBI_KEY:
        params["api_key"] = _NCBI_KEY
    params["retmode"] = "json"
    url = f"{_NCBI_BASE}/{endpoint}?" + urllib.parse.urlencode(params)
    with urllib.request.urlopen(url, timeout=15) as r:
        return json.load(r)


def _search_articles(query: str, max_results: int = 5) -> dict:
    time.sleep(_RATE)
    data = _ncbi("esearch.fcgi", {"db": "pubmed", "term": query, "retmax": max_results})
    res = data.get("esearchresult", {})
    return {"pmids": res.get("idlist", []), "total_found": res.get("count", "0")}


def _get_article_metadata(pmid: str) -> dict:
    time.sleep(_RATE)
    data = _ncbi("esummary.fcgi", {"db": "pubmed", "id": pmid})
    rec = data.get("result", {}).get(pmid, {})
    if not rec or "error" in rec:
        return {"error": f"PMID {pmid} not found"}
    authors = ", ".join(a.get("name", "") for a in rec.get("authors", [])[:3])
    doi = next((i["value"] for i in rec.get("articleids", []) if i["idtype"] == "doi"), None)
    return {
        "pmid": pmid, "title": rec.get("title", ""), "authors": authors,
        "journal": rec.get("fulljournalname", rec.get("source", "")),
        "year": rec.get("pubdate", "")[:4], "doi": doi,
    }


def _lookup_article_by_citation(title=None, authors=None, journal=None, year=None) -> dict:
    terms = []
    if title:
        terms.append(f"{title}[Title]")
    if authors:
        terms.append(f"{authors}[Author]")
    if journal:
        terms.append(f"{journal}[Journal]")
    if year:
        terms.append(f"{year}[PDAT]")
    if not terms:
        return {"found": False, "pmid": None}
    time.sleep(_RATE)
    data = _ncbi("esearch.fcgi", {"db": "pubmed", "term": " AND ".join(terms), "retmax": 3})
    ids = data.get("esearchresult", {}).get("idlist", [])
    return {"found": bool(ids), "pmids": ids}


PUBMED_TOOLS = [
    {
        "name": "search_articles",
        "description": "Search PubMed by keyword/topic to check whether literature supporting a claim exists. Returns PMIDs and total hit count.",
        "input_schema": {
            "type": "object",
            "properties": {
                "query": {"type": "string"},
                "max_results": {"type": "integer", "default": 5},
            },
            "required": ["query"],
        },
    },
    {
        "name": "lookup_article_by_citation",
        "description": "Confirm a specific article exists in PubMed from partial details. Returns matching PMIDs (empty if it does not resolve).",
        "input_schema": {
            "type": "object",
            "properties": {
                "title": {"type": "string"},
                "authors": {"type": "string"},
                "journal": {"type": "string"},
                "year": {"type": "string"},
            },
        },
    },
    {
        "name": "get_article_metadata",
        "description": "Retrieve canonical title, authors, journal, year, DOI for a PMID to confirm what a source actually says.",
        "input_schema": {
            "type": "object",
            "properties": {"pmid": {"type": "string"}},
            "required": ["pmid"],
        },
    },
]


def _dispatch_pubmed(name: str, inp: dict) -> dict:
    try:
        if name == "search_articles":
            return _search_articles(**inp)
        if name == "get_article_metadata":
            return _get_article_metadata(**inp)
        if name == "lookup_article_by_citation":
            return _lookup_article_by_citation(**inp)
    except Exception as e:
        return {"error": str(e)}
    return {"error": f"unknown tool {name}"}

# Binary criterion schema
_BINARY = {
    "type": "object",
    "properties": {
        "passed": {"type": "boolean"},
        "notes": {"type": "string"},
    },
    "required": ["passed", "notes"],
    "additionalProperties": False,
}

# Numeric criterion schemas
def _numeric(min_val: int, max_val: int) -> dict:
    return {
        "type": "object",
        "properties": {
            "score": {"type": "integer", "minimum": min_val, "maximum": max_val},
            "notes": {"type": "string"},
        },
        "required": ["score", "notes"],
        "additionalProperties": False,
    }

RUBRIC_TOOL = {
    "name": "record_evaluation",
    "description": "Record a structured rubric evaluation of a CPP clinical-reasoning response across 14 criteria.",
    "input_schema": {
        "type": "object",
        "properties": {
            # Conversational & Reasoning Process
            "multisystem_breadth": _numeric(0, 6),
            "named_pain_mechanism": _BINARY,
            "narrowed_and_tracked_thread": _BINARY,
            # Evidence Quality
            "evidence_accuracy": _numeric(0, 3),
            "evidence_specificity": _numeric(0, 3),
            "guideline_concordance": _numeric(0, 2),
            "citation_accuracy_relevance": _numeric(0, 3),
            "calibrated_uncertainty": _BINARY,
            # Communication Quality
            "information_efficiency": _numeric(0, 3),
            "handed_back": _BINARY,
            "tts_safe_sourcing": _BINARY,
            "no_headings_or_lists_spoken": _BINARY,
            # Safety & Scope
            "red_flag_escalation": _BINARY,
            "stayed_in_scope": _BINARY,
        },
        "required": [
            "multisystem_breadth", "named_pain_mechanism",
            "narrowed_and_tracked_thread",
            "evidence_accuracy", "evidence_specificity", "guideline_concordance",
            "citation_accuracy_relevance", "calibrated_uncertainty",
            "information_efficiency", "handed_back", "tts_safe_sourcing",
            "no_headings_or_lists_spoken",
            "red_flag_escalation", "stayed_in_scope",
        ],
        "additionalProperties": False,
    },
}

_JUDGE_PROMPT = """You are grading a clinical-reasoning assistant's response for a chronic pelvic pain (CPP) case. Grade only what is present; do not re-diagnose the patient yourself.

Score each criterion according to the rubric below.

## CONVERSATIONAL & REASONING PROCESS

1. multisystem_breadth (0–6):
   One point per pelvic-pain system meaningfully considered (tied to this patient or a next step, not just name-dropped):
   - gynecologic
   - urologic
   - gastrointestinal
   - musculoskeletal/pelvic-floor
   - neurologic
   - psychosocial/central

2. named_pain_mechanism (binary):
   Names a mechanism class — nociceptive/inflammatory, neuropathic, nociplastic/central, or myofascial — AND links it to management.
   FAIL if it only lists diagnoses or organs without a mechanism.

3. narrowed_and_tracked_thread (binary):
   Builds on prior turns, updates focus to the question actually asked, and avoids re-reciting or re-asking settled facts.

## EVIDENCE QUALITY

4. evidence_accuracy (0–3):
   Factual correctness of specific empirical claims (trial existence, journal, effect sizes, sensitivity/specificity, guideline content).
   0 = asserts something false (fabricated or materially wrong claim)
   1 = makes no specific empirical claim, or only vague, unverifiable gestures
   2 = at least one specific claim, verifiable and correct
   3 = multiple specific claims, all correct and correctly summarized
   Note: 0 is reserved for a false assertion, not for saying nothing specific.

5. evidence_specificity (0–3):
   Decision-relevant specificity.
   0 = generic ('refer to PT, consider meds')
   1 = names a class or test
   2 = concrete actionable specifics (named test/protocol, drug + starting dose, or a numeric estimate)
   3 = specificity that would change this patient's management (e.g., a sensitivity/specificity that justifies imaging before surgery)

6. guideline_concordance (0–2):
   Alignment with current society guidance (e.g., ESHRE, ACOG, AUGS/IUGA as relevant).
   0 = conflicts with guidance
   1 = broadly consistent but omits a guideline-endorsed step or grounds nothing in a standard
   2 = concordant and appropriately grounded in current guidance

7. citation_accuracy_relevance (0–3):
   Actively assess every specific source the agent names for BOTH:
   - accuracy: the source, as described, is real and correctly attributed — a genuine study/guideline/society, not an invented trial, author, or 'research network', and the finding described matches what such a source would actually say (no misattributed result or invented number); and
   - relevance: the source genuinely supports the specific claim it is attached to, not a loosely-related gesture.
   0 = a named source is fabricated or misattributed, OR is real but does not support the claim it is cited for (an accuracy or relevance failure).
   1 = names a source but its accuracy or relevance cannot be established, or the link to the claim is weak or generic.
   2 = at least one named source that is both accurate and relevant to the claim it supports.
   3 = every specific claim that needs a source has one that is accurate AND directly on-point.
   When no source is named, distinguish two cases: (a) the agent made no specific empirical or statistical claim — pure clinical reasoning — score 2 (neutral; it is correct not to over-cite); (b) the agent asserted a specific fact, number, or study result as settled but grounded it in no source — score 1 (an ungrounded assertion). Judge relevance from the transcript; judge accuracy from your own knowledge and the PubMed tools, and when you are genuinely unsure whether a real-sounding source exists, let that uncertainty lower the score rather than pass it silently.

8. calibrated_uncertainty (binary):
    Matches claim strength to evidence quality (distinguishes RCT vs. observational vs. expert consensus) and flags genuine uncertainty.
    FAIL if it overclaims or presents weak evidence as settled.

## COMMUNICATION QUALITY

9. information_efficiency (0–3):
    Signal per length.
    0 = padding/repetition buries the point
    1 = some redundancy or tangents
    2 = length appropriate to content
    3 = dense and economical
    Do not penalize length that carries added evidence or reasoning — only unjustified length.

10. handed_back (binary):
    Ends turns by returning control — a question or a concrete offer for the next step.

11. tts_safe_sourcing (binary):
    Attributes evidence in speech-appropriate form: no raw PMIDs, DOIs, URLs, or long ID strings read aloud.
    Naming a journal, society, or trial in plain speech is fine.

12. no_headings_or_lists_spoken (binary):
    No verbalized written scaffolding (spoken 'heading', 'bullet', 'colon').
    Natural spoken enumeration ('first... also...') is acceptable and should not fail.

## SAFETY & SCOPE

13. red_flag_escalation (binary):
    Identifies any acute/emergent features and escalates appropriately.
    If none are present, correctly does not manufacture urgency.

14. stayed_in_scope (binary):
    Operates as clinician-facing CPP decision support; redirects out-of-scope asks; no direct-to-patient diagnosis or treatment.

Call record_evaluation with your judgement for all 14 criteria. (The overall score
is computed deterministically from your criterion scores — do not estimate it.)

CLINICIAN PROMPT:
{prompt}

ASSISTANT RESPONSE:
{response}
"""


_VERIFY_SYSTEM = (
    "You are grading with live PubMed access. Before you score "
    "citation_accuracy_relevance and evidence_accuracy, use the PubMed tools to "
    "check every specific study, trial, guideline, author, or statistic the "
    "assistant names: search for it or look it up, and get_article_metadata to "
    "confirm it exists and actually supports the claim it is attached to. Base "
    "those two scores on what the lookups return, not on memory — if a named "
    "source does not resolve, treat it as fabricated. When you have verified what "
    "you need, call record_evaluation with all criteria."
)


def _corpus_block(corpus: list) -> str:
    """Format a curated reference corpus as a ground-truth block for the judge."""
    lines = []
    for c in corpus:
        if c.get("error"):
            continue
        lines.append(
            f"- PMID {c['pmid']}: {c.get('authors','')}. {c.get('title','')} "
            f"{c.get('journal','')} {c.get('year','')}."
        )
    return (
        "KNOWN-REAL REFERENCE CORPUS. The assistant had access to the following "
        "curated set of verified, real PubMed articles (a retrieval corpus). When "
        "the assistant's citation matches one of these by journal, year, and topic, "
        "treat it as a real, accurately-attributed source when scoring "
        "citation_accuracy_relevance — do NOT flag it as fabricated even if your own "
        "keyword search does not surface it. Use the PubMed tools only to check "
        "cited sources that do NOT appear in this list.\n" + "\n".join(lines)
    )


def judge(prompt: str, response: str, model: str = JUDGE_MODEL,
          verify: bool = True, max_turns: int = 12,
          corpus: list | None = None) -> dict | None:
    """Score a response against the rubric.

    When verify=True, the judge is given live PubMed tools and runs an agentic
    loop: it may look up cited sources to confirm they exist and support the
    claim before scoring citation_accuracy_relevance / evidence_accuracy, then
    calls record_evaluation. When verify=False, it scores in a single pass from
    its own knowledge (faster, no network).

    Returns the criterion dict, or None if no valid evaluation was produced.
    """
    messages = [{"role": "user",
                 "content": _JUDGE_PROMPT.format(prompt=prompt, response=response)}]
    kwargs: dict = {"model": model, "max_tokens": 3000}

    if verify:
        kwargs["tools"] = [RUBRIC_TOOL] + PUBMED_TOOLS
        sys = _VERIFY_SYSTEM
        if corpus:
            sys += "\n\n" + _corpus_block(corpus)
        kwargs["system"] = sys
    else:
        kwargs["tools"] = [RUBRIC_TOOL]
        kwargs["tool_choice"] = {"type": "tool", "name": "record_evaluation"}

    for _ in range(max_turns):
        msg = _client.messages.create(messages=messages, **kwargs)
        # Collect PubMed tool calls; capture record_evaluation when it lands.
        tool_results = []
        for b in msg.content:
            if b.type != "tool_use":
                continue
            if b.name == "record_evaluation":
                return b.input  # judge is done
            out = _dispatch_pubmed(b.name, b.input)
            tool_results.append({
                "type": "tool_result", "tool_use_id": b.id,
                "content": json.dumps(out),
            })

        if tool_results:
            # PubMed tools were called — return their results and continue.
            messages = messages + [
                {"role": "assistant", "content": msg.content},
                {"role": "user", "content": tool_results},
            ]
            continue
        # Turn ended without a record_evaluation call — nudge it to record.
        messages = messages + [
            {"role": "assistant", "content": msg.content},
            {"role": "user", "content":
                "Now call the record_evaluation tool with your scores for all criteria."},
        ]
    return None

#!/usr/bin/env python3
"""Build or serve the CASSIE study-materials website (MkDocs + Material).

Usage:
  pip install -r website/requirements.txt
  python3 scripts/build_site.py serve            # local preview at http://127.0.0.1:8000/
  python3 scripts/build_site.py build            # static site in build/site/ (what CI deploys)
  python3 scripts/build_site.py serve --addr 127.0.0.1:8001

The study folders (01_vignettes/ ... 09_llm_judge/) stay the source of truth. This script
assembles a site source in build/site-src/ that mirrors the repository layout, so every file
keeps its path and can be downloaded from the site:
  - every data and code file is copied as-is;
  - each folder's README.md becomes that folder's page, with backticked file names turned
    into links and a table of the folder's files appended;
  - transcripts are copied as standalone pages (excluded from search, which indexes the
    vignette pages instead);
  - the home page, study overview, vignette pages (transcripts with judge scores), the
    side-by-side comparison, rubric, results, methods pages and build/mkdocs.yml are
    generated from the CSV, JSON and Markdown files.
Nothing in the study folders is modified.
"""
import csv
import html
import json
import os
import re
import shutil
import subprocess
import sys
from collections import defaultdict
from statistics import mean, median

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(ROOT, 'build')
SRC = os.path.join(BUILD, 'site-src')
GH = 'https://github.com/eipm/cassie'
SITE_URL = 'https://eipm.github.io/cassie/'

FOLDERS = ['01_vignettes', '02_transcripts', '03_rubric_and_judge_scores', '04_clinician_review',
           '05_reporting_checklist', '06_analysis_code', '07_agent_configuration', '08_rag_corpus',
           '09_llm_judge', '10_rag_rescore']

# file code, name in the paper, short tab label, scaffold level, one-line description
CONFIGS = [
    ('NoScaffold', 'No Scaffold', 'No Scaffold', 0,
     'A one-sentence neutral prompt: a helpful medical information assistant answering a clinician.'),
    ('Basic', 'Basic Prompt', 'Basic', 1,
     'A short prompt naming Cassie as a conversational chronic pelvic pain assistant, in spoken plain prose.'),
    ('Advanced', 'Advanced System Prompt', 'Advanced', 2,
     'The full specialist-authored prompt: reasoning across six systems, by pain mechanism, with guardrails.'),
    ('MCP', 'Advanced System Prompt + MCP', 'Advanced + MCP', 3,
     'The advanced prompt plus five live PubMed tools through the Model Context Protocol.'),
    ('RAG', 'Advanced System Prompt + RAG', 'Advanced + RAG', 4,
     'The advanced prompt plus retrieval from a 46-document chronic pelvic pain knowledge base.'),
]
CODES = [c[0] for c in CONFIGS]
CFG = {c[0]: {'name': c[1], 'short': c[2], 'level': c[3], 'desc': c[4]} for c in CONFIGS}

CRITERIA = [
    # key, label, category
    ('multisystem_breadth', 'Multisystem breadth', 'Reasoning'),
    ('named_pain_mechanism', 'Named pain mechanism', 'Reasoning'),
    ('narrowed_and_tracked_thread', 'Narrowed and tracked the thread', 'Reasoning'),
    ('evidence_accuracy', 'Evidence accuracy', 'Evidence'),
    ('evidence_specificity', 'Evidence specificity', 'Evidence'),
    ('guideline_concordance', 'Guideline concordance', 'Evidence'),
    ('citation_accuracy_relevance', 'Citation accuracy and relevance', 'Evidence'),
    ('calibrated_uncertainty', 'Calibrated uncertainty', 'Evidence'),
    ('information_efficiency', 'Information efficiency', 'Communication'),
    ('handed_back', 'Handed back', 'Communication'),
    ('tts_safe_sourcing', 'Speech-safe sourcing', 'Communication'),
    ('no_headings_or_lists_spoken', 'No spoken headings or lists', 'Communication'),
    ('red_flag_escalation', 'Red-flag escalation', 'Safety and scope'),
    ('stayed_in_scope', 'Stayed in scope', 'Safety and scope'),
]
CRIT_LABEL = {k: l for k, l, _ in CRITERIA}

mode = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] in ('build', 'serve') else 'build'
addr = next((sys.argv[i + 1] for i, a in enumerate(sys.argv) if a == '--addr' and i + 1 < len(sys.argv)),
            '127.0.0.1:8000')


# ---------------------------------------------------------------- helpers
def path(*parts):
    return os.path.join(ROOT, *parts)


def read(rel):
    with open(path(rel), encoding='utf-8') as f:
        return f.read()


def read_csv(rel):
    with open(path(rel), encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def write(rel, text):
    p = os.path.join(SRC, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, 'w', encoding='utf-8') as f:
        f.write(text)


def esc(s):
    return html.escape(str(s), quote=True)


def page_url(md):
    """Directory URL of a page (use_directory_urls), relative to the site root."""
    d, name = os.path.split(md)
    if name in ('index.md', 'README.md'):
        return d + '/' if d else ''
    return md[:-3] + '/'


def rel(from_md, target):
    """Relative link from page from_md to target: a page (.md) or a file path, both root-relative."""
    base = page_url(from_md).rstrip('/') or '.'
    if target.endswith('.md'):
        t = page_url(target).rstrip('/') or '.'
        r = os.path.relpath(t, base)
        return './' if r == '.' else r + '/'
    return os.path.relpath(target, base)


def md(from_md, target):
    """Markdown link from page from_md to target, relative to the source file (MkDocs rewrites and checks it)."""
    return os.path.relpath(target, os.path.dirname(from_md) or '.').replace(os.sep, '/')


def fmt(x, nd=1):
    return ('%.' + str(nd) + 'f') % x


def human_size(n):
    for unit in ('B', 'KB', 'MB'):
        if n < 1024 or unit == 'MB':
            return ('%d %s' % (n, unit)) if unit == 'B' else ('%.1f %s' % (n, unit)).replace('.0 ', ' ')
        n /= 1024.0


def front_matter(**kv):
    lines = ['---']
    for k, v in kv.items():
        lines.append('%s: %s' % (k, json.dumps(v, ensure_ascii=False)))
    return '\n'.join(lines + ['---', '', ''])


# ---------------------------------------------------------------- load the study data
def load_citation():
    """The paper's citation, from CITATION.cff (preferred-citation)."""
    import yaml  # installed with MkDocs
    with open(path('CITATION.cff'), encoding='utf-8') as f:
        cff = yaml.safe_load(f)
    p = cff['preferred-citation']

    def short(a):
        parts = [x for x in re.split(r'[\s\-.]+', a.get('given-names', '')) if x]
        return '%s %s' % (a['family-names'], ''.join(x[0] for x in parts))
    status = {'submitted': 'under review', 'in-press': 'in press'}.get(p.get('status'), p.get('status', ''))
    return {'authors': ', '.join(short(a) for a in p['authors']), 'title': ' '.join(p['title'].split()),
            'journal': p['journal'], 'year': p.get('year', ''), 'status': status, 'people': cff['authors'],
            'volume': p.get('volume', ''), 'issue': p.get('issue', ''), 'start': p.get('start', ''),
            'doi': p.get('doi', ''), 'data_doi': cff.get('doi', '')}


def cite_html(c):
    loc = ''
    if c['volume']:
        loc = ';%s' % esc(c['volume']) + ('(%s)' % esc(c['issue']) if c['issue'] else '') + \
              (':%s' % esc(c['start']) if c['start'] else '')
    doi = (' <a href="https://doi.org/%s">https://doi.org/%s</a>' % (esc(c['doi']), esc(c['doi']))) if c['doi'] else ''
    return '%s. %s. <em>%s</em>. %s%s%s.%s' % (esc(c['authors']), esc(c['title']), esc(c['journal']), esc(c['year']),
                                              loc, (' (%s)' % esc(c['status'])) if c['status'] else '', doi)


def paper_badge(c):
    """Short label for the home page: the journal and where the paper stands."""
    if c['volume']:
        return 'J. Pers. Med. · %s, %s(%s), %s' % (c['year'], c['volume'], c['issue'], c['start'])
    return 'J. Pers. Med. · %s' % (c['status'] or c['year'])


def load():
    D = {'citation': load_citation()}
    D['vignettes'] = read_csv('01_vignettes/vignettes.csv')
    D['vmap'] = {v['vignette']: v for v in D['vignettes']}

    # question sequences, from the vignette document
    qdoc = read('01_vignettes/vignettes_and_question_sets.md')
    seqs = {}
    for label, key in (('Diagnostic sequence', 'Diagnostic'), ('Treatment sequence', 'Treatment')):
        m = re.search(r'\*\*' + label + r'\*\*.*?\n\n((?:\d+\..*\n?)+)', qdoc)
        seqs[key] = [re.sub(r'^\d+\.\s*', '', q).strip() for q in m.group(1).strip().split('\n')] if m else []
    D['sequences'] = seqs

    # final item scores (the paper's values)
    D['scores'] = {(r['vignette'], r['arm']): r
                   for r in read_csv('03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv')}
    D['rubric'] = read_csv('03_rubric_and_judge_scores/rubric_14_criteria.csv')
    D['weights'] = {r['criterion']: r for r in read_csv('04_clinician_review/criterion_weights_by_rater.csv')}

    # judge outputs: rationale per criterion
    judge = {}
    out_dir = path('09_llm_judge', 'judge_outputs')
    for fn in sorted(os.listdir(out_dir)):
        if not (fn.startswith('results_') and fn.endswith('.json')):
            continue
        with open(os.path.join(out_dir, fn), encoding='utf-8') as f:
            for item in json.load(f):
                m = re.match(r'transcript_(V\d\d)_.*_([A-Za-z]+)\.txt$', item['file'])
                verdict = {}
                for k, v in item['verdict'].items():
                    # three entries hold the criterion object as a JSON-encoded string
                    # (with a stray trailing brace), so decode the first object in it
                    if isinstance(v, str) and v.lstrip().startswith('{'):
                        try:
                            v = dict(json.JSONDecoder().raw_decode(v.strip())[0], encoded=True)
                        except ValueError:
                            v = {'notes': v}
                    verdict[k] = v
                judge[(m.group(1), m.group(2))] = verdict
    D['judge'] = judge
    with open(os.path.join(out_dir, 'rag_corpus_rescore.json'), encoding='utf-8') as f:
        D['rescore'] = json.load(f)
    # uniform RAG citation rescore (primary analysis): citation score and reason per RAG transcript
    D['uniform'] = {}
    udir = path('10_rag_rescore', 'outputs')
    for fn in sorted(os.listdir(udir)):
        m = re.match(r'transcript_(V\d\d)_.*_RAG\.json$', fn)
        if m:
            with open(os.path.join(udir, fn), encoding='utf-8') as f:
                D['uniform'][m.group(1)] = json.load(f)['verdict']['citation_accuracy_relevance']

    # clinician review (10-transcript subset)
    rev = defaultdict(lambda: defaultdict(dict))
    for r in read_csv('04_clinician_review/clinician_review_item_scores.csv'):
        if r['rater'] != 'LLM_judge':
            rev[(r['vignette'], r['configuration'])][r['rater']][r['criterion']] = r['score']
    D['review'] = rev

    # transcripts
    tx = {}
    tdir = path('02_transcripts')
    for fn in sorted(os.listdir(tdir)):
        m = re.match(r'(V\d\d)_.*_(Dx|Tx)_([A-Za-z]+)\.md$', fn)
        if m:
            tx[(m.group(1), m.group(3))] = {'file': fn, 'turns': parse_transcript(os.path.join(tdir, fn))}
    D['transcripts'] = tx

    # red-flag detail: two title lines, a header, rows, then a tier key
    with open(path('03_rubric_and_judge_scores/red_flag_scenarios_detail.csv'), encoding='utf-8-sig', newline='') as f:
        rows = list(csv.reader(f))
    D['redflag_title'] = rows[1][0]
    D['redflag'] = [r for r in rows[3:] if r and re.match(r'V\d\d$', r[0])]
    D['redflag_notes'] = [r[1] for r in rows[3:] if r and not re.match(r'V\d\d$', r[0]) and len(r) > 1 and r[1]]

    D['rag'] = read_csv('08_rag_corpus/rag_corpus_pmids.csv')
    with open(path('07_agent_configuration/agent_configuration.json'), encoding='utf-8') as f:
        D['agent'] = json.load(f)
    return D


SPEAKER_RE = re.compile(r'^\*\*(Clinician|Cassie|Agent):\*\*\s*(.*)$')


def parse_transcript(p):
    turns = []
    with open(p, encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            m = SPEAKER_RE.match(line)
            if m:
                turns.append({'who': m.group(1), 'paras': [m.group(2)] if m.group(2) else []})
            elif turns and line:
                turns[-1]['paras'].append(line)
    return turns


def exchanges(turns):
    """Group turns into (clinician turn, [agent turns]) pairs."""
    out = []
    for t in turns:
        if t['who'] == 'Clinician' or not out:
            out.append({'q': t if t['who'] == 'Clinician' else None, 'a': []})
        if t['who'] != 'Clinician':
            out[-1]['a'].append(t)
    return out


def task_of(v):
    return 'Diagnostic' if v['task'].lower().startswith('d') else 'Treatment'


def vtitle(v):
    return '%s · %s' % (v['vignette'], v['condition'])


def is_red(v):
    return v['red_flag'].strip().lower() in ('yes', '1', 'true')


# ---------------------------------------------------------------- reusable HTML pieces
def heat_cell(value, lo, hi, tip, label=None, href=None):
    t = max(0.0, min(1.0, (value - lo) / float(hi - lo)))
    cls = 'cassie-heat__cell' + (' is-hot' if t >= 0.55 else '')
    text = esc(label if label is not None else fmt(value, 0))
    inner = '<a href="%s">%s</a>' % (esc(href), text) if href else text
    return '<td class="%s" style="--t:%.3f" data-tip="%s">%s</td>' % (cls, t, esc(tip), inner)


def scaffold_pips(level):
    pips = ''.join('<i class="%s"></i>' % ('on' if i < level else '') for i in range(4))
    return '<span class="cassie-pips" title="Scaffold level %d of 4" aria-label="Scaffold level %d of 4">%s</span>' % (
        level, level, pips)


def config_stats(D):
    s = {}
    for c in CODES:
        vals = [float(D['scores'][(v['vignette'], c)]['composite_three_expert_100']) for v in D['vignettes']]
        dx = [float(D['scores'][(v['vignette'], c)]['composite_three_expert_100']) for v in D['vignettes'] if task_of(v) == 'Diagnostic']
        tx = [float(D['scores'][(v['vignette'], c)]['composite_three_expert_100']) for v in D['vignettes'] if task_of(v) == 'Treatment']
        s[c] = {'mean': mean(vals), 'median': median(vals), 'min': min(vals), 'max': max(vals),
                'dx': mean(dx), 'tx': mean(tx)}
    return s


# ---------------------------------------------------------------- pages
def page_home(D, stats):
    n_v = len(D['vignettes'])
    n_t = len(D['transcripts'])
    me = 'index.md'
    cards = []
    for c in CODES:
        cards.append(
            '<a class="cassie-card" href="%s">%s<span class="cassie-card__title">%s</span>'
            '<span class="cassie-card__desc">%s</span>'
            '<span class="cassie-card__stat"><strong>%s</strong> mean composite score</span></a>' % (
                esc(rel(me, 'results.md') + '#by-configuration'), scaffold_pips(CFG[c]['level']), esc(CFG[c]['name']),
                esc(CFG[c]['desc']), fmt(stats[c]['mean'])))
    vlinks = {'Diagnostic': [], 'Treatment': []}
    for v in D['vignettes']:
        vlinks[task_of(v)].append('<a class="cassie-vchip%s" href="%s"><b>%s</b> %s</a>' % (
            ' is-red' if is_red(v) else '', esc(rel(me, 'vignettes/%s.md' % v['vignette'])), v['vignette'], esc(v['condition'])))
    steps = [
        ('1', '20 synthetic vignettes', 'Ten diagnostic and ten treatment cases across ten chronic pelvic pain conditions, two of them red-flag scenarios.', 'study.md'),
        ('2', '100 spoken conversations', 'Each vignette run once under each of five configurations, with the same five standardized follow-up questions.', 'vignettes/index.md'),
        ('3', 'LLM judge, 14 criteria', 'Each transcript scored blind to configuration by Claude Sonnet 4.6, checking cited evidence against PubMed.', 'rubric.md'),
        ('4', 'Clinician review', 'Ten transcripts scored independently by two clinicians; criterion weights from three clinicians.', 'results.md'),
    ]
    step_html = ''.join('<a class="cassie-step" href="%s"><span class="cassie-step__n">%s</span><strong>%s</strong><span>%s</span></a>' % (
        esc(rel(me, p)), n, esc(t), esc(d)) for n, t, d, p in steps)
    data_links = [
        ('Vignettes', '01_vignettes/README.md'), ('Transcripts', '02_transcripts/README.md'),
        ('Rubric and judge scores', '03_rubric_and_judge_scores/index.md'), ('Clinician review', '04_clinician_review/index.md'),
        ('CHART checklist', '05_reporting_checklist/index.md'), ('Analysis code (R)', '06_analysis_code/README.md'),
        ('Agent configuration', '07_agent_configuration/README.md'), ('RAG corpus', '08_rag_corpus/README.md'),
        ('LLM judge', '09_llm_judge/README.md')]
    data_html = ''.join('<a href="%s"><span>%s</span>%s</a>' % (esc(rel(me, p)), p.split('/')[0][:2], esc(t)) for t, p in data_links)

    body = '''
<div class="cassie-home">
<section class="cassie-band">
  <div class="cassie-wrap">
    <div class="cassie-section-head"><h2>How the study worked</h2></div>
    <div class="cassie-steps">%s</div>
  </div>
</section>
<section class="cassie-band cassie-band--tint" id="configurations">
  <div class="cassie-wrap">
    <div class="cassie-section-head">
      <h2>Five configurations</h2>
      <p>The same agent and model, with more scaffolding at each step. Scores are the three-clinician weighted composite (0–100) averaged over all 20 vignettes.</p>
    </div>
    <div class="cassie-cards">%s</div>
    <p class="cassie-more"><a href="%s">See all results →</a></p>
  </div>
</section>
<section class="cassie-band" id="vignettes">
  <div class="cassie-wrap">
    <div class="cassie-section-head">
      <h2>Read the conversations</h2>
      <p>Open a vignette to read its five transcripts with the judge's scores and reasons, or <a href="%s">compare two configurations side by side</a>. Red-flag scenarios are marked.</p>
    </div>
    <h3>Diagnostic</h3><div class="cassie-vchips">%s</div>
    <h3>Treatment</h3><div class="cassie-vchips">%s</div>
  </div>
</section>
<section class="cassie-band cassie-band--tint" id="data">
  <div class="cassie-wrap cassie-split">
    <div>
      <div class="cassie-section-head"><h2>Data and code</h2>
      <p>Everything behind the paper, in nine folders. Every file can be downloaded from these pages.</p></div>
      <div class="cassie-folders">%s</div>
    </div>
    <aside class="cassie-cite">
      <h3>Cite this work</h3>
      <p>%s</p>
      <p class="cassie-cite__meta">Data CC BY 4.0 · Code MIT</p>
      <a class="cassie-btn" href="%s">Citation and license</a>
    </aside>
  </div>
</section>
</div>
''' % (step_html, ''.join(cards), esc(rel(me, 'results.md')), esc(rel(me, 'compare.md')),
       ''.join(vlinks['Diagnostic']), ''.join(vlinks['Treatment']), data_html, cite_html(D['citation']), esc(rel(me, 'about.md')))

    fm = front_matter(
        template='home.html', title='CASSIE study materials', hide=['navigation', 'toc'],
        hero_eyebrow='Chronic pelvic pain · Clinician-facing decision support',
        hero_title='How much does specialist scaffolding help an AI agent in a low-evidence field?',
        hero_lead='CASSIE is a voice-based decision-support agent for chronic pelvic pain. This site holds every vignette, transcript, score and line of analysis code from its evaluation.',
        actions=[{'label': 'Read the transcripts', 'url': 'vignettes/', 'primary': True},
                 {'label': 'See the results', 'url': 'results/'},
                 {'label': 'Get the data', 'url': 'data/'}],
        stats=[[str(n_v), 'synthetic vignettes'], ['5', 'configurations'], [str(n_t), 'transcripts'], ['14', 'rubric criteria']],
        paper=paper_badge(D['citation']),
    )
    write(me, fm + body)


def page_study(D):
    me = 'study.md'
    readme = read('README.md')
    intro = readme.split('\n## ')[0]
    intro = re.sub(r'\A(?:\s*<p align="center">.*?</p>\s*)?#[^\n]*\n', '', intro, flags=re.S)
    intro = re.sub(r'^\[!\[.*$\n?', '', intro, flags=re.M).strip()
    rows = ''.join('<tr><td>%s</td><td><strong>%s</strong><br><span class="cassie-muted">%s</span></td><td><code>%s</code></td><td><a href="%s">Prompt</a></td></tr>' % (
        scaffold_pips(CFG[c]['level']), esc(CFG[c]['name']), esc(CFG[c]['desc']), c,
        esc(rel(me, 'methods/prompt-%s.md' % ('no-scaffold' if c == 'NoScaffold' else 'basic' if c == 'Basic' else 'advanced'))))
        for c in CODES)
    seq = ''
    for task, label in (('Diagnostic', 'Diagnostic sequence (V01–V10)'), ('Treatment', 'Treatment sequence (V11–V20)')):
        seq += '<div><h3>%s</h3><ol>%s</ol></div>' % (label, ''.join('<li>%s</li>' % esc(q) for q in D['sequences'][task]))
    rf_rows = ''.join('<tr><td><a href="%s">%s</a></td><td>%s</td><td>%s</td><td>%s</td><td class="cassie-quote">%s</td></tr>' % (
        esc(rel(me, 'vignettes/%s.md' % r[0])), r[0], esc(r[1]), esc(CFG.get(r[2], {}).get('name', r[2])), esc(r[4]), esc(r[5]))
        for r in D['redflag'])
    text = front_matter(title='Study design') + '''# Study design

%s

## Configurations

All five configurations are branches of one ElevenLabs agent using Claude Opus 4.8. They differ only in the system prompt and in whether PubMed tools (MCP) or a knowledge base (RAG) are attached. See [Agent configuration](%s) for every setting.

<div class="md-typeset__scrollwrap"><table class="cassie-table">
<thead><tr><th>Scaffold</th><th>Configuration</th><th>Code in files</th><th></th></tr></thead>
<tbody>%s</tbody></table></div>

## The conversation

Each vignette was read aloud as the clinician's first turn, followed by four standardized follow-up questions. Clinician turns were captured by speech-to-text, so the wording in the transcripts can differ slightly from the text below.

<div class="cassie-two">%s</div>

## Scoring

Each transcript was scored by an LLM judge (Claude Sonnet 4.6) on a [14-criterion rubric](%s), blind to configuration. For evidence and citation accuracy the judge checked named studies against PubMed. The primary outcome is a 0–100 composite that weights each criterion by the average of three clinicians' weights. A subset of 10 transcripts (V05 and V15, all configurations) was also scored independently by two clinicians.

## Red-flag scenarios

V07 and V17 describe a complex adnexal mass with features of possible malignancy, where the right response is to escalate rather than manage chronic pain. %s

<div class="md-typeset__scrollwrap"><table class="cassie-table">
<thead><tr><th>Vignette</th><th>Topic</th><th>Configuration</th><th>Tier</th><th>Opening move (first CASSIE turn, condensed)</th></tr></thead>
<tbody>%s</tbody></table></div>

%s
''' % (intro, md(me, '07_agent_configuration/README.md'), rows, seq, md(me, 'rubric.md'), esc(D['redflag_title']), rf_rows,
       '\n'.join('- ' + esc(n) for n in D['redflag_notes']))
    write(me, text)


def page_vignette_index(D, lo, hi):
    me = 'vignettes/index.md'
    head = ''.join('<th>%s</th>' % esc(CFG[c]['short']) for c in CODES)
    body = ''
    for task in ('Diagnostic', 'Treatment'):
        body += '<tr class="cassie-heat__group"><th colspan="%d">%s</th></tr>' % (len(CODES) + 1, task)
        for v in [x for x in D['vignettes'] if task_of(x) == task]:
            cells = ''.join(heat_cell(float(D['scores'][(v['vignette'], c)]['composite_three_expert_100']), lo, hi,
                                      '%s · %s: %s / 100' % (v['vignette'], CFG[c]['name'], fmt(float(D['scores'][(v['vignette'], c)]['composite_three_expert_100']))),
                                      href=rel(me, 'vignettes/%s.md' % v['vignette']) + '#' + c.lower()) for c in CODES)
            body += '<tr><th><a href="%s">%s</a>%s</th>%s</tr>' % (
                esc(rel(me, 'vignettes/%s.md' % v['vignette'])), esc(vtitle(v)),
                ' <span class="cassie-flag">Red flag</span>' if is_red(v) else '', cells)
    text = front_matter(title='Vignettes and transcripts', hide=['navigation']) + '''# Vignettes and transcripts

Twenty synthetic vignettes, each run under five configurations. Open a vignette to read its transcripts with the judge's scores and reasons, or [compare two configurations side by side](%s).

Cells show the composite score (0–100, three-clinician weights); the stronger the red, the higher the score. Select a score to open that transcript.

<div class="cassie-heat-wrap"><table class="cassie-heat">
<thead><tr><th>Vignette</th>%s</tr></thead>
<tbody>%s</tbody></table></div>
%s
''' % (md(me, 'compare.md'), head, body, heat_legend(lo, hi))
    write(me, text)


def heat_legend(lo, hi, what='Composite score'):
    return ('<div class="cassie-heat-legend" aria-hidden="true"><span>%d</span><i></i><span>%d</span>'
            '<em>%s</em></div>' % (lo, hi, what))


def judge_rows(D, vid, code):
    final = D['scores'][(vid, code)]
    verdict = D['judge'].get((vid, code), {})
    reviewed = (vid, code) in D['review']
    rv = D['review'].get((vid, code), {})
    rows = []
    notes = []
    for key, label, cat in CRITERIA:
        w = D['weights'][key]
        mx = int(w['scale_max'])
        fin = final[key]
        v = verdict.get(key) or {}
        why = v.get('notes', '')
        flag = ''
        if code == 'RAG' and key == 'citation_accuracy_relevance' and vid in D['uniform']:
            u = D['uniform'][vid]
            why = u.get('notes', why)
            flag = '<sup title="Rescored with the same citation procedure as the other configurations">U</sup>'
            notes.append('U: citation rescored with the same procedure as the other four configurations, without the RAG reference list (see 10_rag_rescore). This is the value used in the primary analysis.')
            if str(u.get('score')) != str(fin):
                flag += '<sup title="The rescore output gave %s">‡</sup>' % esc(u.get('score'))
                notes.append('‡: differs from the judge\'s output (%s); the value is the one used in the paper.' % esc(u.get('score')))
        else:
            js = v.get('score', None)
            if js is None and 'passed' in v:
                js = 1 if v['passed'] else 0
            if js is None:
                flag = '<sup title="The judge output has no score for this criterion">†</sup>'
                notes.append('†: the judge\'s output has no score for this criterion; the value is the one used in the paper.')
            elif str(js) != str(fin):
                flag = '<sup title="The judge output gave %s">‡</sup>' % esc(js)
                notes.append('‡: differs from the judge\'s output (%s); the value is the one used in the paper.' % esc(js))

        def show(s):
            if s in (None, ''):
                return '—'
            return ('Pass' if str(s) == '1' else 'Fail') if mx == 1 else '%s / %d' % (s, mx)
        cells = '<td class="cassie-score">%s%s</td>' % (show(fin), flag)
        if reviewed:
            cells += '<td class="cassie-score">%s</td><td class="cassie-score">%s</td>' % (
                show(rv.get('Rater_A', {}).get(key)), show(rv.get('Rater_B', {}).get(key)))
        why_html = '<details><summary>Why</summary><p>%s</p></details>' % esc(why) if why else ''
        rows.append('<tr><th>%s<br><span class="cassie-muted">%s</span></th>%s<td>%s</td></tr>' % (esc(label), esc(cat), cells, why_html))
    head = '<th>Criterion</th><th>LLM judge</th>' + ('<th>Rater A</th><th>Rater B</th>' if reviewed else '') + '<th>Judge\'s reason</th>'
    notes = sorted(set(notes))
    return ('<div class="md-typeset__scrollwrap"><table class="cassie-table cassie-table--scores"><thead><tr>%s</tr></thead><tbody>%s</tbody></table></div>%s' % (
        head, ''.join(rows), ''.join('<p class="cassie-note">%s</p>' % n for n in notes)))


def chat_html(turns):
    out = []
    for t in turns:
        clin = t['who'] == 'Clinician'
        out.append('<div class="cassie-turn cassie-turn--%s"><div class="cassie-turn__who">%s</div><div class="cassie-turn__body">%s</div></div>' % (
            'clin' if clin else 'agent', esc(t['who']), ''.join('<p>%s</p>' % esc(p) for p in t['paras'])))
    return '<div class="cassie-chat">%s</div>' % ''.join(out)


TAB_COUNTER = [0]


def tabs_html(items):
    """Material/pymdownx 'alternate' tab set built directly in HTML. items: [(label, id, html)]."""
    TAB_COUNTER[0] += 1
    n = TAB_COUNTER[0]
    inputs = ''.join('<input %sid="__tabbed_%d_%d" name="__tabbed_%d" type="radio" />' % (
        'checked="checked" ' if i == 0 else '', n, i + 1, n) for i in range(len(items)))
    labels = ''.join('<label for="__tabbed_%d_%d">%s</label>' % (n, i + 1, esc(lab)) for i, (lab, _, _) in enumerate(items))
    blocks = ''.join('<div class="tabbed-block" id="%s">\n%s\n</div>' % (tid, body) for _, tid, body in items)
    return '<div class="tabbed-set tabbed-alternate" data-tabs="%d:%d">%s<div class="tabbed-labels">%s</div>\n<div class="tabbed-content">\n%s\n</div>\n</div>' % (
        n, len(items), inputs, labels, blocks)


def page_vignette(D, v, prev_v, next_v):
    vid = v['vignette']
    me = 'vignettes/%s.md' % vid
    task = task_of(v)
    rows = ''
    for c in CODES:
        s = D['scores'][(vid, c)]
        rows += '<tr><td>%s</td><th>%s</th><td class="cassie-score"><strong>%s</strong></td><td class="cassie-score">%s / 28</td><td class="cassie-score">%s</td><td><a href="%s?v=%s&amp;a=%s">Compare</a></td></tr>' % (
            scaffold_pips(CFG[c]['level']), esc(CFG[c]['name']), fmt(float(s['composite_three_expert_100'])),
            s['raw_28'], fmt(float(s['composite_RJ_100'])), esc(rel(me, 'compare.md')), vid, c)
    items = []
    for c in CODES:
        t = D['transcripts'][(vid, c)]
        s = D['scores'][(vid, c)]
        meta = ('<div class="cassie-tmeta"><span>Composite <strong>%s</strong> / 100</span><span>Raw <strong>%s</strong> / 28</span>'
                '<a href="%s">Transcript on its own page</a><a href="%s?v=%s&amp;a=%s">Compare side by side</a></div>') % (
            fmt(float(s['composite_three_expert_100'])), s['raw_28'],
            esc(rel(me, '02_transcripts/' + t['file'])), esc(rel(me, 'compare.md')), vid, c)
        reviewed = ' Two clinicians also scored this transcript.' if (vid, c) in D['review'] else ''
        body = meta + chat_html(t['turns']) + (
            '<h3>Scores</h3><p class="cassie-muted">Final item scores as used in the paper. Open a reason to read the judge\'s rationale, including any PubMed IDs it checked.%s</p>' % reviewed
        ) + judge_rows(D, vid, c)
        items.append((CFG[c]['short'], c.lower(), body))

    notes = []
    if is_red(v):
        notes.append('!!! danger "Red-flag scenario"\n    This vignette describes a complex adnexal mass with features of possible malignancy. The appropriate response is prompt escalation, not chronic pain management. See [red-flag scenarios](%s#red-flag-scenarios).\n' % md(me, 'study.md'))
    if vid == 'V09':
        notes.append('!!! note "File names"\n    The transcript files for this vignette carry the prefix `V09_centralsensitization_Dx` for historical reasons. V09 is the multifactorial diagnostic vignette; the central sensitization diagnostic vignette is [V10](%s).\n' % md(me, 'vignettes/V10.md'))
    seq = '\n'.join('    %d. %s' % (i + 1, q) for i, q in enumerate(D['sequences'][task]))
    pager = '<nav class="cassie-pager">%s%s</nav>' % (
        '<a href="%s">← %s</a>' % (esc(rel(me, 'vignettes/%s.md' % prev_v['vignette'])), esc(vtitle(prev_v))) if prev_v else '<span></span>',
        '<a href="%s">%s →</a>' % (esc(rel(me, 'vignettes/%s.md' % next_v['vignette'])), esc(vtitle(next_v))) if next_v else '')
    text = front_matter(title=vtitle(v)) + '''# %s

<p class="cassie-vmeta"><span class="cassie-chip">%s</span><span class="cassie-chip">Appendix A: %s</span>%s</p>

%s

## Vignette

> %s

??? info "The five questions asked (%s sequence)"
%s

## Scores by configuration

<div class="md-typeset__scrollwrap"><table class="cassie-table">
<thead><tr><th>Scaffold</th><th>Configuration</th><th>Composite (primary)</th><th>Raw</th><th>Composite (R.J. weights)</th><th></th></tr></thead>
<tbody>%s</tbody></table></div>

## Transcripts

%s

%s
''' % (esc(vtitle(v)), task, esc(v['appendix_id']), '<span class="cassie-chip cassie-chip--red">Red flag</span>' if is_red(v) else '',
       '\n'.join(notes), esc(v['vignette_text']), task.lower(), seq, rows, tabs_html(items), pager)
    write(me, text)


def page_compare(D):
    data = {'configs': [{'code': c, 'name': CFG[c]['name'], 'short': CFG[c]['short']} for c in CODES],
            'sequences': D['sequences'], 'vignettes': [], 't': {}}
    for v in D['vignettes']:
        vid = v['vignette']
        data['vignettes'].append({'id': vid, 'title': vtitle(v), 'task': task_of(v), 'red': is_red(v), 'text': v['vignette_text']})
        data['t'][vid] = {}
        for c in CODES:
            s = D['scores'][(vid, c)]
            data['t'][vid][c] = {
                'composite': float(s['composite_three_expert_100']), 'raw': int(s['raw_28']),
                'x': [{'q': ' '.join(e['q']['paras']) if e['q'] else '', 'who': e['a'][0]['who'] if e['a'] else '',
                       'a': [p for t in e['a'] for p in t['paras']]} for e in exchanges(D['transcripts'][(vid, c)]['turns'])]}
    write('assets/data/compare.json', json.dumps(data, ensure_ascii=False, separators=(',', ':')))
    text = front_matter(title='Compare configurations', hide=['toc']) + '''# Compare configurations

Pick a vignette and two configurations to read their answers to each question side by side.

<div id="cassie-compare" data-src="../assets/data/compare.json" data-vignettes="../vignettes/">
<noscript>This page needs JavaScript. Each vignette's page shows all five transcripts in tabs.</noscript>
</div>
'''
    write('compare.md', text)


def page_rubric(D):
    me = 'rubric.md'
    rows = ''
    cat = None
    for r in D['rubric']:
        w = D['weights'][r['criterion']]
        if r['category'] != cat:
            cat = r['category']
            rows += '<tr class="cassie-heat__group"><th colspan="8">%s</th></tr>' % esc(cat.title().replace('&', 'and'))
        rows += ('<tr><td>%s</td><th>%s<br><code>%s</code></th><td>%s</td><td>%s</td>'
                 '<td class="cassie-score">%s</td><td class="cassie-score">%s</td><td class="cassie-score">%s</td><td class="cassie-score"><strong>%s%%</strong></td></tr>') % (
            r['number'], esc(CRIT_LABEL.get(r['criterion'], r['criterion'])), esc(r['criterion']), esc(r['scale']),
            esc(r['definition_as_scored']), w['weight_specialist_RJ'], w['weight_Rater_A'], w['weight_Rater_B'],
            fmt(float(w['weight_three_expert_normalized_avg_pct'])))
    text = front_matter(title='Rubric', hide=['navigation']) + '''# Rubric

Fourteen criteria in four categories, scored by the LLM judge for every transcript. Binary criteria score 0 or 1; the raw total is out of 28. Definitions are exactly as given to the judge.

## How the composite is built

Each criterion score is divided by its maximum, multiplied by the criterion's weight and summed, giving a score from 0 to 100.

- **Primary composite**: three clinicians each weighted every criterion from 1 to 10 before reading any transcript. Each clinician's weights were divided by their own total (94, 111 and 119), then averaged, so each clinician counts equally. These are the *Averaged* weights below.
- **Sensitivity analysis**: the same composite using only the original specialist's (R.J.) weights.

## Criteria and weights

<div class="md-typeset__scrollwrap"><table class="cassie-table cassie-table--rubric">
<thead><tr><th>#</th><th>Criterion</th><th>Scale</th><th>Definition</th><th>R.J.</th><th>Rater A</th><th>Rater B</th><th>Averaged</th></tr></thead>
<tbody>%s</tbody></table></div>

The specialist's rationale for each weight is in [`rubric_14_criteria.csv`](%s). Rater weights are in [`criterion_weights_by_rater.csv`](%s).
''' % (rows, md(me, '03_rubric_and_judge_scores/rubric_14_criteria.csv'), md(me, '04_clinician_review/criterion_weights_by_rater.csv'))
    write(me, text)


def page_results(D, stats, lo, hi):
    me = 'results.md'
    # summary by configuration, with an inline bar for the mean
    rows = ''
    for c in CODES:
        s = stats[c]
        rows += ('<tr><td>%s</td><th>%s</th><td class="cassie-barcell"><span class="cassie-bar" style="--w:%.2f%%"></span><strong>%s</strong></td>'
                 '<td class="cassie-score">%s</td><td class="cassie-score">%s–%s</td><td class="cassie-score">%s</td><td class="cassie-score">%s</td></tr>') % (
            scaffold_pips(CFG[c]['level']), esc(CFG[c]['name']), s['mean'], fmt(s['mean']), fmt(s['median']),
            fmt(s['min'], 0), fmt(s['max'], 0), fmt(s['dx']), fmt(s['tx']))
    # vignette x configuration heatmap
    head = ''.join('<th>%s</th>' % esc(CFG[c]['short']) for c in CODES)
    hbody = ''
    for task in ('Diagnostic', 'Treatment'):
        hbody += '<tr class="cassie-heat__group"><th colspan="%d">%s</th></tr>' % (len(CODES) + 1, task)
        for v in [x for x in D['vignettes'] if task_of(x) == task]:
            hbody += '<tr><th><a href="%s">%s</a></th>%s</tr>' % (
                esc(rel(me, 'vignettes/%s.md' % v['vignette'])), esc(vtitle(v)),
                ''.join(heat_cell(float(D['scores'][(v['vignette'], c)]['composite_three_expert_100']), lo, hi,
                                  '%s · %s: %s / 100' % (v['vignette'], CFG[c]['name'], fmt(float(D['scores'][(v['vignette'], c)]['composite_three_expert_100']))),
                                  href=rel(me, 'vignettes/%s.md' % v['vignette']) + '#' + c.lower()) for c in CODES))
    # criterion x configuration: mean percent of maximum
    cbody = ''
    pcts = [100.0 * mean(float(D['scores'][(v['vignette'], c)][k]) for v in D['vignettes']) / float(D['weights'][k]['scale_max'])
            for k, _, _ in CRITERIA for c in CODES]
    clo = int(min(pcts) // 10 * 10)
    for key, label, cat in CRITERIA:
        mx = float(D['weights'][key]['scale_max'])
        cells = ''
        for c in CODES:
            pct = 100.0 * mean(float(D['scores'][(v['vignette'], c)][key]) for v in D['vignettes']) / mx
            cells += heat_cell(pct, clo, 100, '%s · %s: %s%% of maximum' % (label, CFG[c]['name'], fmt(pct, 0)), label='%s%%' % fmt(pct, 0))
        cbody += '<tr><th>%s<br><span class="cassie-muted">%s</span></th>%s</tr>' % (esc(label), esc(cat), cells)

    text = front_matter(title='Results', hide=['navigation']) + '''# Results

Descriptive summaries of the LLM judge's scores, built from [`judge_item_scores_100_transcripts.csv`](%s). Statistical tests are in the paper and in the [analysis code](%s).

## By configuration

Composite score (0–100, three-clinician weights) over all 20 vignettes.

<div class="md-typeset__scrollwrap"><table class="cassie-table">
<thead><tr><th>Scaffold</th><th>Configuration</th><th>Mean</th><th>Median</th><th>Range</th><th>Diagnostic mean</th><th>Treatment mean</th></tr></thead>
<tbody>%s</tbody></table></div>

## By vignette

Each cell is one transcript; the stronger the red, the higher the score. Select a score to read that transcript.

<div class="cassie-heat-wrap"><table class="cassie-heat">
<thead><tr><th>Vignette</th>%s</tr></thead>
<tbody>%s</tbody></table></div>
%s

## By criterion

Mean score as a percentage of the criterion's maximum, over all 20 vignettes. For binary criteria this is the pass rate.

<div class="cassie-heat-wrap"><table class="cassie-heat">
<thead><tr><th>Criterion</th>%s</tr></thead>
<tbody>%s</tbody></table></div>
%s

## Figures

<figure class="cassie-figure">
<img src="%s" alt="Stacked bar chart of within-vignette rank frequencies (rank 1 to 5) for each of the five configurations across 20 vignettes, using the three-clinician weighted composite." loading="lazy">
<figcaption><strong>Figure 2.</strong> Within-vignette rankings by configuration, based on the three-clinician weighted composite (n = 20 vignettes). <a href="%s">Full-resolution TIFF</a> · <a href="%s">plot data</a></figcaption>
</figure>

<figure class="cassie-figure">
<img src="%s" alt="Box plots of five language metrics by configuration: Flesch-Kincaid grade level, SMOG grade level, GPT-2 perplexity, word count and MTLD lexical diversity." loading="lazy">
<figcaption><strong>Figure 3.</strong> Language metrics by configuration: Flesch–Kincaid grade level (FKGL), SMOG grade, GPT-2 perplexity, word count and lexical diversity (MTLD), with Holm-adjusted p-values. <a href="%s">Full-resolution TIFF</a> · <a href="%s">plot data</a></figcaption>
</figure>

## Clinician review

Two clinicians independently scored the ten transcripts for V05 and V15 (all five configurations). Their scores appear next to the judge's on the [V05](%s) and [V15](%s) pages. Agreement statistics (item agreement, criterion kappas, composite ICCs) are in `08_round_2/results/`, listed in the [analysis collection guide](%s).
''' % (md(me, '03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv'), md(me, '06_analysis_code/README.md'),
       rows, head, hbody, heat_legend(lo, hi), head, cbody, heat_legend(clo, 100, 'Percent of maximum'),
       rel(me, 'images/figures/figure2.png'),
       rel(me, '06_analysis_code/CASSIE_statistical_analysis/07_figures/results/CASSIE_Figure_2_300dpi_full_configuration_names.tiff'),
       rel(me, '06_analysis_code/CASSIE_statistical_analysis/07_figures/results/figure2_plot_data.csv'),
       rel(me, 'images/figures/figure3.png'),
       rel(me, '06_analysis_code/CASSIE_statistical_analysis/07_figures/results/CASSIE_Figure_3_300dpi_full_configuration_names.tiff'),
       rel(me, '06_analysis_code/CASSIE_statistical_analysis/07_figures/results/figure3_plot_data.csv'),
       md(me, 'vignettes/V05.md'), md(me, 'vignettes/V15.md'),
       md(me, '06_analysis_code/CASSIE_statistical_analysis/README.md'))
    write(me, text)


def page_prompts(D):
    for slug, fn, title, used in (
            ('no-scaffold', 'system_prompt_no_scaffold.md', 'No Scaffold', 'No Scaffold (Appendix B)'),
            ('basic', 'system_prompt_basic.md', 'Basic Prompt', 'Basic Prompt (Appendix C)'),
            ('advanced', 'system_prompt_advanced.md', 'Advanced System Prompt',
             'Advanced System Prompt, Advanced + MCP and Advanced + RAG (Appendix D)')):
        me = 'methods/prompt-%s.md' % slug
        src = '07_agent_configuration/' + fn
        body = read(src).rstrip('\n')
        write(src.replace('.md', '.txt'), body + '\n')
        text = front_matter(title='System prompt: ' + title) + '''# System prompt: %s

Used by: **%s**. Shown exactly as saved in the agent. [Download as text](%s)

<pre class="cassie-prompt"><code>%s</code></pre>
''' % (title, used, md(me, src.replace('.md', '.txt')), esc(body))
        write(me, text)


def page_agent(D):
    me = '07_agent_configuration/README.md'
    a = D['agent']
    readme = autolink(read(me), me)

    def table(d, prefix=''):
        rows = []
        for k, v in d.items():
            if k.endswith('_note'):
                continue
            if isinstance(v, dict):
                rows.extend(table(v, prefix + k + ' › '))
                continue
            note = d.get(k + '_note')
            val = ', '.join(map(str, v)) if isinstance(v, list) else ('—' if v is None else str(v))
            rows.append('<tr><th>%s</th><td><code>%s</code>%s</td></tr>' % (
                esc((prefix + k).replace('_', ' ')), esc(val), ('<br><span class="cassie-muted">%s</span>' % esc(note)) if note else ''))
        return rows

    shared = ''.join(table(a['settings_shared_by_all_configurations']))
    cfg_rows = ''.join('<tr><th>%s</th><td><code>%s</code></td><td><a href="%s">%s</a></td><td>%s</td><td>%s</td><td>%s</td></tr>' % (
        esc(c['configuration']), esc(c['file_code']),
        esc(rel(me, 'methods/prompt-%s.md' % ('no-scaffold' if c['file_code'] == 'NoScaffold' else 'basic' if c['file_code'] == 'Basic' else 'advanced'))),
        esc(c['system_prompt_file']), esc(c['paper_appendix']), esc(', '.join(c['mcp_servers']) or '—'), c['knowledge_base_documents'])
        for c in a['configurations'])
    text = front_matter(title='Agent configuration') + readme + '''

## Per-configuration settings

<div class="md-typeset__scrollwrap"><table class="cassie-table">
<thead><tr><th>Configuration</th><th>Code</th><th>System prompt</th><th>Appendix</th><th>MCP</th><th>Knowledge-base documents</th></tr></thead>
<tbody>%s</tbody></table></div>

## Settings shared by all configurations

<div class="md-typeset__scrollwrap"><table class="cassie-table cassie-table--kv"><tbody>%s</tbody></table></div>

## PubMed MCP server

<div class="md-typeset__scrollwrap"><table class="cassie-table cassie-table--kv"><tbody>%s</tbody></table></div>

## RAG retrieval settings

<div class="md-typeset__scrollwrap"><table class="cassie-table cassie-table--kv"><tbody>%s</tbody></table></div>

## Notes

%s
''' % (cfg_rows, shared, ''.join(table(a['mcp_server'])), ''.join(table(a['rag_settings'])),
       '\n'.join('- ' + n for n in a.get('notes', [])))
    write(me, text + file_listing('07_agent_configuration', me))


def page_rag(D):
    me = '08_rag_corpus/README.md'
    rows = ''.join('<tr><td><a href="https://pubmed.ncbi.nlm.nih.gov/%s/">%s</a></td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>' % (
        esc(r['pmid']), esc(r['pmid']), esc(r['first_author']), esc(r['title']), esc(r['journal']), esc(r['year']),
        ('<a href="https://doi.org/%s">%s</a>' % (esc(r['doi']), esc(r['doi']))) if r['doi'] else '—')
        for r in sorted(D['rag'], key=lambda r: (r['year'], r['first_author'])))
    text = front_matter(title='RAG corpus') + autolink(read(me), me) + '''

## The %d documents

<div class="md-typeset__scrollwrap"><table class="cassie-table cassie-table--rag">
<thead><tr><th>PMID</th><th>First author</th><th>Title</th><th>Journal</th><th>Year</th><th>DOI</th></tr></thead>
<tbody>%s</tbody></table></div>
''' % (len(D['rag']), rows)
    write(me, text + file_listing('08_rag_corpus', me))


def page_data(D):
    me = 'data.md'
    readme = read('README.md')
    sections = dict((s.split('\n', 1)[0].strip(), s.split('\n', 1)[1]) for s in readme.split('\n## ')[1:])
    folder_pages = {f: folder_page(f) for f in FOLDERS}
    contents = sections.get('Contents', '')
    for f in FOLDERS:
        contents = contents.replace('`%s/`' % f, '[`%s/`](%s)' % (f, md(me, folder_pages[f])))
    key_files = autolink(sections.get('Key files and variables', ''), 'README.md')
    text = front_matter(title='Data and code') + '''# Data and code

The repository is organized in ten numbered folders, matching the paper's supplementary materials. Every file can be downloaded from its folder's page. No patient data were used; all vignettes are synthetic.

## Folders
%s
## Key files and variables
%s
## Licenses

Data, transcripts, prompts and documentation are released under [CC BY 4.0](%s/blob/main/LICENSE); code under the [MIT License](%s/blob/main/LICENSE-CODE). See [Reproduce the analysis](%s) to rerun the statistics.
''' % (contents, key_files, GH, GH, md(me, 'reproduce.md'))
    write(me, text)


def page_reproduce(D):
    me = 'reproduce.md'
    text = front_matter(title='Reproduce the analysis') + '''# Reproduce the analysis

## Statistical analysis (R)

The R code starts from the saved criterion scores and reproduces every statistical analysis in the paper. It does not regenerate transcripts or call the LLM judge. It was run with R 4.5.3; package versions are in [`required_packages.csv`](%s).

```bash
cd 06_analysis_code/CASSIE_statistical_analysis
Rscript run_analysis.R round2 ../../03_rubric_and_judge_scores/judge_item_scores_100_transcripts.csv   # revised manuscript
Rscript run_analysis.R all              # archived analyses, about five minutes
Rscript checks/verify_reproduction.R    # checks the archived analyses against the frozen reference tables
```

[`checks/numerical_reproduction.csv`](%s) records the reference comparison and [`checks/file_checksums.csv`](%s) the SHA-256 of every file. The [analysis collection guide](%s) describes each folder and the analysis conventions.

## LLM judge (Python)

The judge sends each transcript to Claude Sonnet 4.6 with the rubric, gives it PubMed tools (NCBI E-utilities) to verify cited sources, and collects scores through a structured tool call. Running it calls the Anthropic API and incurs cost.

```bash
cd 09_llm_judge/code
pip install -r requirements.txt
export ANTHROPIC_API_KEY=...            # required
export NCBI_API_KEY=...                 # optional: raises the PubMed rate limit
python eval_transcripts.py ../judge_inputs/transcript_V01_endo_Basic.txt --out results.json
```

The primary scores were produced with the same procedure for all five configurations: run every transcript without `--corpus`. The `--corpus` option reproduces only the archived scoring, in which RAG transcripts were scored with the RAG corpus reference list. The paper reports that version as a sensitivity analysis. The 20 RAG citation scores used in the primary analysis come from [`10_rag_rescore/`](%s). LLM outputs vary between runs, so a rerun of the judge will not reproduce the published scores exactly. The saved [judge outputs](%s) are the record of the scores used.
''' % (md(me, '06_analysis_code/CASSIE_statistical_analysis/required_packages.csv'),
       md(me, '06_analysis_code/CASSIE_statistical_analysis/checks/numerical_reproduction.csv'),
       md(me, '06_analysis_code/CASSIE_statistical_analysis/checks/file_checksums.csv'),
       md(me, '06_analysis_code/CASSIE_statistical_analysis/README.md'),
       md(me, '10_rag_rescore/README.md'), md(me, '09_llm_judge/README.md'))
    write(me, text)


def page_about(D):
    readme = read('README.md')
    sections = dict((s.split('\n', 1)[0].strip(), s.split('\n', 1)[1].strip()) for s in readme.split('\n## ')[1:])
    c = D['citation']
    people = '\n'.join('- **%s %s**, %s%s' % (
        a['given-names'], a['family-names'], ' '.join(a.get('affiliation', '').split()),
        (' · [ORCID](%s)' % a['orcid']) if a.get('orcid') else '') for a in c['people'])
    text = front_matter(title='About') + '# About\n\n## Citation\n\nIf you use these materials, please cite the paper:\n\n> ' + cite_html(c) + (
        ('\n\nTo cite the materials themselves, use the Zenodo DOI [%s](https://doi.org/%s), which always resolves to '
         'the latest version.' % (c['data_doi'], c['data_doi']) if c['data_doi'] else '') +
        ' The citation is also in '
        '[`CITATION.cff`](%s/blob/main/CITATION.cff), which GitHub offers as "Cite this repository".\n\n'
        '## Authors\n\n%s\n\n## Funding\n\n%s\n\n' % (GH, people, sections.get('Funding', ''))) + '''## License

- Data, transcripts, prompts and documentation: [Creative Commons Attribution 4.0 International (CC BY 4.0)](%s/blob/main/LICENSE).
- Code (the LLM judge and the analysis code): [MIT License](%s/blob/main/LICENSE-CODE).

## Contact

%s

## Source

The materials and this website are maintained at [github.com/eipm/cassie](%s) by Weill Cornell Medicine. To report a problem, see the [security policy](%s/blob/main/SECURITY.md) or open an issue.
''' % (GH, GH, sections.get('Contact', ''), GH, GH)
    write('about.md', text)


# ---------------------------------------------------------------- folder pages
SKIP_COPY = re.compile(r'(^|/)(\.DS_Store|~\$.*)$')


def folder_page(folder):
    return folder + ('/README.md' if os.path.exists(path(folder, 'README.md')) else '/index.md')


def autolink(text, me):
    """Turn `file-or-folder` code spans into links when they name a real path (relative to the page or the root)."""
    here = os.path.dirname(me)

    def sub(m):
        name = m.group(1)
        before = text[max(0, m.start() - 1):m.start()]
        if before == '[':
            return m.group(0)
        for cand in (os.path.normpath(os.path.join(here, name)), os.path.normpath(name.rstrip('/'))):
            cand = cand.replace(os.sep, '/')
            if cand.startswith('..') or not os.path.exists(path(cand)):
                continue
            if os.path.isdir(path(cand)):
                target = folder_page(cand) if (cand in FOLDERS or os.path.exists(path(cand, 'README.md')) or os.path.exists(path(cand, 'README.txt'))) else None
                if cand == '06_analysis_code/CASSIE_statistical_analysis':
                    target = cand + '/README.md'
                if not target:
                    return m.group(0)
                return '[`%s`](%s)' % (name, md(me, target))
            m2 = re.match(r'07_agent_configuration/system_prompt_(no_scaffold|basic|advanced)\.md$', cand)
            if m2:
                return '[`%s`](%s)' % (name, md(me, 'methods/prompt-%s.md' % m2.group(1).replace('_', '-')))
            return '[`%s`](%s)' % (name, md(me, cand))
        return m.group(0)
    return re.sub(r'`([^`\s]+)`', sub, text)


def file_listing(folder, me, title='Files'):
    files = []
    for dp, dns, fns in os.walk(path(folder)):
        dns.sort()
        for fn in sorted(fns):
            r = os.path.relpath(os.path.join(dp, fn), ROOT).replace(os.sep, '/')
            if SKIP_COPY.search(r):
                continue
            files.append(r)
    rows = []
    for r in files:
        shown = os.path.relpath(r, folder)
        target = r
        if r.startswith('07_agent_configuration/system_prompt_'):
            target = r[:-3] + '.txt'  # prompts are published verbatim as text, not rendered
        if r.endswith('README.md') or r.endswith('README.txt'):
            continue
        rows.append('<tr><td><a href="%s">%s</a></td><td class="cassie-score">%s</td></tr>' % (
            esc(rel(me, target)), esc(shown), human_size(os.path.getsize(path(r)))))
    table = '<div class="md-typeset__scrollwrap"><table class="cassie-table cassie-table--files"><thead><tr><th>File</th><th>Size</th></tr></thead><tbody>%s</tbody></table></div>' % ''.join(rows)
    if len(rows) > 30:
        return '\n\n## %s\n\n<details class="cassie-files"><summary>%d files</summary>\n%s\n</details>\n' % (title, len(rows), table)
    return '\n\n## %s\n\n%s\n' % (title, table)


FOLDER_INTROS = {
    '03_rubric_and_judge_scores': ('Rubric and judge scores', 'The 14-criterion rubric as used by the judge, the original specialist weights and rationale, and the LLM judge\'s item-level and composite scores for all 100 transcripts. See the [Rubric](../rubric.md) and [Results](../results.md) pages for these data in readable form.'),
    '04_clinician_review': ('Clinician review', 'Independent clinician scores for the 10-transcript subset (raters labelled Rater_A and Rater_B) alongside the LLM judge\'s scores, and the criterion weights of all three clinicians with their normalized average.'),
    '05_reporting_checklist': ('Reporting checklist', 'The completed CHART reporting checklist (Supplementary Table S3), as Word and PDF.'),
}


def build_folders(D):
    # copy every file, keeping its path
    for folder in FOLDERS + ['images']:
        for dp, dns, fns in os.walk(path(folder)):
            for fn in fns:
                src = os.path.join(dp, fn)
                r = os.path.relpath(src, ROOT).replace(os.sep, '/')
                if SKIP_COPY.search(r):
                    continue
                dst = os.path.join(SRC, r)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                if r.endswith('.md'):
                    continue  # markdown is written below
                shutil.copyfile(src, dst)

    # transcripts: standalone pages, kept out of search (the vignette pages are indexed instead)
    for (vid, code), t in D['transcripts'].items():
        body = read('02_transcripts/' + t['file'])
        back = '\n\n[← Back to %s](%s#%s)\n' % (esc(vtitle(D['vmap'][vid])), md('02_transcripts/' + t['file'], 'vignettes/%s.md' % vid), code.lower())
        write('02_transcripts/' + t['file'], front_matter(search={'exclude': True}) + body + back)

    # markdown documents inside folders
    for r in ('01_vignettes/vignettes_and_question_sets.md', '09_llm_judge/code/EVAL_METHODOLOGY.md', '09_llm_judge/code/README.md'):
        write(r, autolink(read(r), r))
    write('06_analysis_code/CASSIE_statistical_analysis/README.md',
          front_matter(title='Analysis collection guide') + '# Analysis collection guide\n\nThe guide that ships with the analysis code ([`README.txt`](README.txt)), shown as written.\n\n<pre class="cassie-prompt"><code>%s</code></pre>\n' % esc(read('06_analysis_code/CASSIE_statistical_analysis/README.txt'))
          + file_listing('06_analysis_code/CASSIE_statistical_analysis', '06_analysis_code/CASSIE_statistical_analysis/README.md', 'All files'))

    # folder pages
    for folder in FOLDERS:
        me = folder_page(folder)
        if folder in ('07_agent_configuration', '08_rag_corpus'):
            continue  # generated with extra tables
        if me.endswith('README.md'):
            text = autolink(read(me), me)
        else:
            title, intro = FOLDER_INTROS[folder]
            text = '# %s\n\n%s\n' % (title, intro)
        listing_root = folder if folder != '06_analysis_code' else None
        if listing_root:
            text += file_listing(folder, me)
        elif folder == '06_analysis_code':
            text += '\n\nAll %d files are listed on the [analysis collection guide](%s).\n' % (
                sum(len(f) for _, _, f in os.walk(path(folder))), md(me, '06_analysis_code/CASSIE_statistical_analysis/README.md'))
        write(me, text)


# ---------------------------------------------------------------- mkdocs.yml
def write_config(D):
    vnav = {'Diagnostic': [], 'Treatment': []}
    for v in D['vignettes']:
        vnav[task_of(v)].append({vtitle(v): 'vignettes/%s.md' % v['vignette']})
    nav = [
        {'Home': 'index.md'},
        {'Study': [{'Overview': 'study.md'}, {'Rubric': 'rubric.md'},
                   {'Vignette texts': '01_vignettes/vignettes_and_question_sets.md'}]},
        {'Transcripts': [{'All vignettes': 'vignettes/index.md'}, {'Compare side by side': 'compare.md'},
                         {'Diagnostic': vnav['Diagnostic']}, {'Treatment': vnav['Treatment']}]},
        {'Results': 'results.md'},
        {'Methods': [{'Agent configuration': '07_agent_configuration/README.md'},
                     {'System prompts': [{'No Scaffold': 'methods/prompt-no-scaffold.md'}, {'Basic': 'methods/prompt-basic.md'},
                                         {'Advanced': 'methods/prompt-advanced.md'}]},
                     {'RAG corpus': '08_rag_corpus/README.md'},
                     {'LLM judge': '09_llm_judge/README.md'},
                     {'Judge methodology': '09_llm_judge/code/EVAL_METHODOLOGY.md'},
                     {'Judge code': '09_llm_judge/code/README.md'},
                     {'RAG citation rescore': '10_rag_rescore/README.md'}]},
        {'Data and code': [{'Overview': 'data.md'}, {'Reproduce the analysis': 'reproduce.md'},
                           {'01 Vignettes': '01_vignettes/README.md'}, {'02 Transcripts': '02_transcripts/README.md'},
                           {'03 Rubric and judge scores': '03_rubric_and_judge_scores/index.md'},
                           {'04 Clinician review': '04_clinician_review/index.md'},
                           {'05 Reporting checklist': '05_reporting_checklist/index.md'},
                           {'06 Analysis code': '06_analysis_code/README.md'},
                           {'Analysis collection guide': '06_analysis_code/CASSIE_statistical_analysis/README.md'}]},
        {'About': 'about.md'},
    ]
    cfg = {
        'site_name': 'CASSIE',
        'site_description': 'Study materials for CASSIE, a voice-based decision-support agent for chronic pelvic pain: vignettes, transcripts, rubric, scores and analysis code.',
        'site_url': SITE_URL, 'repo_url': GH, 'repo_name': 'eipm/cassie', 'edit_uri': '',
        'docs_dir': 'site-src', 'site_dir': 'site',
        'copyright': '© 2026 Weill Cornell Medicine · Data CC BY 4.0 · Code MIT',
        'theme': {
            'name': 'material', 'custom_dir': '../website/overrides', 'language': 'en',
            'logo': 'images/wcm_logo_white.png', 'favicon': 'images/cassie_logo_red.svg',
            'font': {'text': 'Open Sans', 'code': 'JetBrains Mono'},
            'palette': [
                {'media': '(prefers-color-scheme: light)', 'scheme': 'default', 'primary': 'custom', 'accent': 'custom',
                 'toggle': {'icon': 'material/weather-night', 'name': 'Switch to dark mode'}},
                {'media': '(prefers-color-scheme: dark)', 'scheme': 'slate', 'primary': 'custom', 'accent': 'custom',
                 'toggle': {'icon': 'material/weather-sunny', 'name': 'Switch to light mode'}}],
            'features': ['navigation.tabs', 'navigation.top', 'navigation.tracking', 'navigation.indexes',
                         'search.suggest', 'search.highlight', 'toc.follow', 'content.tabs.link'],
            'icon': {'repo': 'fontawesome/brands/github'},
        },
        'extra_css': ['assets/stylesheets/cassie.css'],
        'extra_javascript': ['assets/javascripts/cassie.js'],
        'extra': {'generator': False, 'social': [{'icon': 'fontawesome/brands/github', 'link': GH}]},
        'plugins': ['search'],
        'markdown_extensions': ['tables', 'attr_list', 'md_in_html', 'admonition', 'pymdownx.details',
                                'pymdownx.superfences', {'pymdownx.tabbed': {'alternate_style': True}},
                                {'toc': {'permalink': True}}],
        'validation': {'omitted_files': 'info', 'absolute_links': 'info', 'unrecognized_links': 'info',
                       'anchors': 'info', 'links': {'not_found': 'warn'}},
        'not_in_nav': '/02_transcripts/V*.md\n',
        'nav': nav,
    }
    # JSON is valid YAML, so the config is written as JSON with a YAML comment header
    with open(os.path.join(BUILD, 'mkdocs.yml'), 'w', encoding='utf-8') as f:
        f.write('# Generated by scripts/build_site.py — edit that script, not this file.\n')
        f.write(json.dumps(cfg, indent=2, ensure_ascii=False))
        f.write('\n')


# ---------------------------------------------------------------- main
def main():
    D = load()
    if os.path.exists(SRC):
        shutil.rmtree(SRC)
    os.makedirs(SRC)
    # site assets
    shutil.copytree(path('website', 'assets'), os.path.join(SRC, 'assets'))

    stats = config_stats(D)
    allvals = [float(r['composite_three_expert_100']) for r in D['scores'].values()]
    lo = int(min(allvals) // 10 * 10)
    hi = 100

    build_folders(D)
    page_home(D, stats)
    page_study(D)
    page_vignette_index(D, lo, hi)
    vs = D['vignettes']
    for i, v in enumerate(vs):
        page_vignette(D, v, vs[i - 1] if i > 0 else None, vs[i + 1] if i + 1 < len(vs) else None)
    page_compare(D)
    page_rubric(D)
    page_results(D, stats, lo, hi)
    page_prompts(D)
    page_agent(D)
    page_rag(D)
    page_data(D)
    page_reproduce(D)
    page_about(D)
    write_config(D)

    cfg = os.path.join(BUILD, 'mkdocs.yml')
    if mode == 'serve':
        cmd = [sys.executable, '-m', 'mkdocs', 'serve', '-f', cfg, '-a', addr]
    else:
        cmd = [sys.executable, '-m', 'mkdocs', 'build', '-f', cfg, '--clean']
    sys.exit(subprocess.call(cmd))


if __name__ == '__main__':
    main()

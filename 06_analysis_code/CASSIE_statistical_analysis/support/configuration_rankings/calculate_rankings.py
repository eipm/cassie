from pathlib import Path
from fractions import Fraction
from collections import defaultdict
import csv,json,hashlib,shutil,statistics

O=Path(__file__).resolve().parents[2]/'05_configuration_rankings'/'data'
def read(name):
 with (O/name).open(newline='',encoding='utf-8-sig') as f:return list(csv.DictReader(f))
def write(name,rows):
 with (O/name).open('w',newline='') as f:
  w=csv.DictWriter(f,fieldnames=list(rows[0]));w.writeheader();w.writerows(rows)
conditions=['No Scaffold','Basic Prompt','Advanced System Prompt','Advanced System Prompt + MCP','Advanced System Prompt + RAG']
weightrows=read('inputs/clinician_validation_weights.csv');criteria=[r['criterion'] for r in weightrows]
maximum={r['criterion']:int(r['scale_max']) for r in weightrows}
weights={col:{r['criterion']:int(r[col]) for r in weightrows} for col in ['weight_RJ','weight_Rater_A','weight_Rater_B']}
raw=read('inputs/matched_item_scores.csv');ratings=defaultdict(dict);meta={}
for r in raw:
 key=(r['rater'],r['vignette'],r['condition']);assert r['criterion'] not in ratings[key]
 ratings[key][r['criterion']]=int(r['score']);meta[(r['vignette'],r['condition'])]=r['packet_code']
assert all(set(v)==set(criteria) for v in ratings.values())
panels=[('Rater_A_own','Rater_A','weight_Rater_A'),('Rater_B_own','Rater_B','weight_Rater_B'),('LLM_original_RJ','LLM_judge','weight_RJ'),('LLM_Rater_A_weights','LLM_judge','weight_Rater_A'),('LLM_Rater_B_weights','LLM_judge','weight_Rater_B')]

def rank_group(group):
 values=sorted({r['exact_units'] for r in group},reverse=True);position=1
 for val in values:
  tied=[r for r in group if r['exact_units']==val];n=len(tied)
  mid=Fraction(2*position+n-1,2)
  for r in tied:
   r.update(midrank=float(mid),rank_points=float(Fraction(6)-mid),occupied_rank_first=position,occupied_rank_last=position+n-1,tie_size=n,first_place=position==1,sole_first=position==1 and n==1,tied_first=position==1 and n>1,fractional_first_credit=float(Fraction(1,n)) if position==1 else 0.0)
  position+=n
 assert position==6 and sum(r['rank_points'] for r in group)==15
 return group
ranked=[]
for panel,rater,wcol in panels:
 ww=weights[wcol];den=6*sum(ww.values())
 for case in ['V05','V15']:
  group=[]
  for c in conditions:
   d=ratings[(rater,case,c)];u=sum(d[k]*ww[k]*(6//maximum[k]) for k in criteria)
   group.append(dict(panel=panel,rater=rater,weight_scheme=wcol,weight_sum=sum(ww.values()),vignette=case,packet_code=meta[(case,c)],condition=c,exact_units=u,units_denominator=den,score_100=float(Fraction(100*u,den))))
  ranked+=rank_group(group)
write('matched_ranked_scores.csv',ranked)

def summarize(rows):
 result=[];freq=[]
 for panel in dict.fromkeys(r['panel'] for r in rows):
  current=[r for r in rows if r['panel']==panel];cases=sorted({r['vignette'] for r in current})
  rr=[]
  for c in conditions:
   v=[r for r in current if r['condition']==c];assert len(v)==len(cases)
   points=sum(r['rank_points'] for r in v)
   rr.append(dict(panel=panel,condition=c,cases=len(cases),total_rank_points=points,mean_rank=statistics.mean(r['midrank'] for r in v),median_rank=statistics.median(r['midrank'] for r in v),sole_first=sum(r['sole_first'] for r in v),tied_first=sum(r['tied_first'] for r in v),any_first=sum(r['first_place'] for r in v),percent_any_first=100*sum(r['first_place'] for r in v)/len(cases),fractional_first_credit=sum(r['fractional_first_credit'] for r in v),mean_weighted_score=statistics.mean(r['score_100'] for r in v)))
   counts={k:Fraction(0) for k in range(1,6)}
   for r in v:
    for k in range(r['occupied_rank_first'],r['occupied_rank_last']+1):counts[k]+=Fraction(1,r['tie_size'])
   assert sum(counts.values())==len(cases)
   for k in range(1,6):freq.append(dict(panel=panel,condition=c,rank=k,frequency=float(counts[k])))
  for r in rr:
   higher=sum(q['total_rank_points']>r['total_rank_points'] for q in rr);tied=sum(q['total_rank_points']==r['total_rank_points'] for q in rr)
   r.update(overall_midrank=float(Fraction(2*(higher+1)+tied-1,2)),overall_competition_rank=higher+1,overall_tie_size=tied)
  assert sum(r['total_rank_points'] for r in rr)==15*len(cases)
  result+=rr
 return result,freq
summary,freq=summarize(ranked);write('matched_rank_summary.csv',summary);write('matched_rank_frequencies.csv',freq)
means=[]
for panel,_,_ in panels:
 rr=[r for r in summary if r['panel']==panel]
 totals={r['condition']:sum(x['exact_units'] for x in ranked if x['panel']==panel and x['condition']==r['condition']) for r in rr}
 for r in rr:
  greater=sum(v>totals[r['condition']] for v in totals.values());tied=sum(v==totals[r['condition']] for v in totals.values())
  means.append(dict(panel=panel,condition=r['condition'],mean_weighted_score=r['mean_weighted_score'],mean_score_midrank=float(Fraction(2*(greater+1)+tied-1,2)),rank_points_midrank=r['overall_midrank'],total_rank_points=r['total_rank_points']))
write('mean_score_order_secondary.csv',means)
# Reproduce the original judge's complete 20-case ranking as a separate reference.
full=read('inputs/archived_LLM_item_scores.csv');full_ranked=[];ww=weights['weight_RJ'];den=6*sum(ww.values())
for case in sorted({r['vignette'] for r in full}):
 group=[]
 for c in conditions:
  d=next(r for r in full if r['vignette']==case and r['condition']==c)
  u=sum(int(d[k])*ww[k]*(6//maximum[k]) for k in criteria)
  group.append(dict(panel='LLM_original_20_cases',rater='LLM_judge',weight_scheme='weight_RJ',weight_sum=sum(ww.values()),vignette=case,packet_code=meta.get((case,c),''),condition=c,exact_units=u,units_denominator=den,score_100=float(Fraction(100*u,den))))
 full_ranked+=rank_group(group)
fs,ff=summarize(full_ranked)
write('original_20_case_ranked_scores.csv',full_ranked);write('original_20_case_rank_summary.csv',fs)
orig={(r['vignette'],r['condition']):r for r in read('inputs/original_weighted_vignette_ranks.csv')}
for r in full_ranked:
 old=orig[(r['vignette'],r['condition'])]
 assert r['midrank']==float(old['midrank']) and r['rank_points']==float(old['rank_points'])
old_summary={r['condition']:r for r in read('inputs/original_weighted_rank_summary.csv')}
for r in fs:
 old=old_summary[r['condition']]
 for col in ['total_rank_points','mean_rank','sole_first','tied_first','fractional_first_credit']:assert abs(r[col]-float(old[col]))<1e-12
# Earlier RJ responses: rank only blinded codes, with no inferred configuration key.
rj=read('inputs/RJ_16_item_responses.csv');totals={s:sum(int(r['score']) for r in rj if r['sample']==s) for s in ['A','B','C','D']}
rjr=[]
for s,v in totals.items():
 higher=sum(x>v for x in totals.values());n=sum(x==v for x in totals.values())
 rjr.append(dict(sample=s,raw_total_16_item_rubric=v,maximum=28,midrank=float(Fraction(2*(higher+1)+n-1,2)),competition_rank=higher+1,tie_size=n,configuration='Unverified blinded code',pooled_with_final_ranking=False))
write('RJ_blinded_sample_order.csv',rjr)
proof={'primary_panels':['Rater_A_own','Rater_B_own','LLM_original_RJ'],'matched_cases':['V05','V15'],'matched_transcripts_per_panel':10,'rank_1_points':5,'rank_5_points':1,'ranking_input':'Exact integer units sum(score * weight * 6 / maximum), before display rounding','ties':'Average occupied ranks; points = 6 minus midrank; fractional rank-frequency allocation','overall_order':'Descending total rank points across the two cases; equal totals retain tied overall ranks','original_100_transcript_ranks_reproduced_exactly':True,'original_20_case_summary_reproduced_exactly':True,'points_per_case':15,'points_per_two_case_panel':30,'rank_frequencies_sum_to_two_at_each_position':all(sum(x['frequency'] for x in freq if x['panel']==panel and x['rank']==k)==2 for panel,_,_ in panels for k in range(1,6)),'no_inferential_tests_added':True,'RJ_named_configuration_order_available':False}
(O/'ranking_verification.json').write_text(json.dumps(proof,indent=2))
for panel,_,_ in panels[:3]:
 print('\n'+panel)
 for r in sorted((r for r in summary if r['panel']==panel),key=lambda r:(r['overall_midrank'],conditions.index(r['condition']))):print(r['overall_midrank'],r['condition'],'points',r['total_rank_points'],'firsts',r['any_first'],'mean score',round(r['mean_weighted_score'],2))
print('\nOriginal full 20-case ranking reproduced exactly.')

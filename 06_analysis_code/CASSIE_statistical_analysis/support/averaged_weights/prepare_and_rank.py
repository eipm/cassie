from pathlib import Path
from fractions import Fraction
from collections import defaultdict
import csv,json,math,statistics,shutil,hashlib
O=Path(__file__).resolve().parents[2]/'06_averaged_weights'/'data'
def read(n):
 with (O/n).open(newline='',encoding='utf-8-sig') as f:return list(csv.DictReader(f))
def write(n,rows):
 with (O/n).open('w',newline='') as f:
  w=csv.DictWriter(f,fieldnames=list(rows[0]));w.writeheader();w.writerows(rows)
w=read('inputs/clinician_validation_weights.csv');criteria=[r['criterion'] for r in w];maximum={r['criterion']:int(r['scale_max']) for r in w}
cols=['weight_RJ','weight_Rater_A','weight_Rater_B'];totals={c:sum(int(r[c]) for r in w) for c in cols};assert list(totals.values())==[94,111,119]
original=[Fraction(int(r['weight_RJ']),94) for r in w]
normalized=[sum(Fraction(int(r[c]),totals[c]) for c in cols)/3 for r in w]
raw=[Fraction(sum(int(r[c]) for c in cols),324) for r in w]
assert sum(normalized)==sum(raw)==sum(original)==1
schemes={'original_RJ':original,'average_normalized':normalized,'average_raw':raw}
coefficients={}
for s,ww in schemes.items():
 den=math.lcm(*(v.denominator for v in ww));coefficients[s]=(den,[int(v*den) for v in ww]);assert sum(coefficients[s][1])==den
weightrows=[]
for i,r in enumerate(w):
 row=dict(criterion=r['criterion'],scale_max=int(r['scale_max']),RJ_raw=int(r['weight_RJ']),Rater_A_raw=int(r['weight_Rater_A']),Rater_B_raw=int(r['weight_Rater_B']),RJ_normalized_percent=float(100*original[i]),Rater_A_normalized_percent=100*int(r['weight_Rater_A'])/111,Rater_B_normalized_percent=100*int(r['weight_Rater_B'])/119,average_normalized_percent=float(100*normalized[i]),arithmetic_mean_raw=float(Fraction(sum(int(r[c]) for c in cols),3)),average_raw_final_percent=float(100*raw[i]))
 for s in schemes:row[s+'_integer_weight']=coefficients[s][1][i]
 weightrows.append(row)
write('averaged_weights.csv',weightrows)
full=read('inputs/archived_LLM_item_scores.csv');matched=read('inputs/matched_item_scores.csv');conditions=['No Scaffold','Basic Prompt','Advanced System Prompt','Advanced System Prompt + MCP','Advanced System Prompt + RAG']
# Canonical source is complete 20 cases by 5 configurations.
assert len(full)==100 and len({(r['vignette'],r['condition']) for r in full})==100
rows=[]
for s,(den,ww) in coefficients.items():
 for r in full:
  units=sum(int(r[c])*ww[j]*(6//maximum[c]) for j,c in enumerate(criteria))
  rows.append(dict(weight_scheme=s,rater='LLM_judge',vignette=r['vignette'],condition=r['condition'],exact_units=units,units_denominator=6*den,score_100=float(Fraction(100*units,6*den))))
write('LLM_100_scores_all_schemes.csv',rows)
# Matching human data use each new common averaged weight vector on every rater.
by=defaultdict(dict)
for r in matched:by[(r['rater'],r['vignette'],r['condition'],r['packet_code'])][r['criterion']]=int(r['score'])
comp=[]
for s,(den,ww) in coefficients.items():
 for (rater,case,condition,code),v in by.items():
  assert set(v)==set(criteria)
  u=sum(v[c]*ww[j]*(6//maximum[c]) for j,c in enumerate(criteria))
  comp.append(dict(weight_scheme=s,rater=rater,vignette=case,condition=condition,packet_code=code,exact_units=u,units_denominator=6*den,score_100=float(Fraction(100*u,6*den))))
write('matched_10_composites_all_schemes.csv',comp)
# Exact midranks; primary ordering uses summed within-case points, as in the paper.
def rank_group(group):
 position=1
 for value in sorted({r['exact_units'] for r in group},reverse=True):
  tied=[r for r in group if r['exact_units']==value];n=len(tied);mid=Fraction(2*position+n-1,2)
  for r in tied:r.update(midrank=float(mid),rank_points=float(6-mid),occupied_first=position,occupied_last=position+n-1,tie_size=n,sole_first=int(position==1 and n==1),tied_first=int(position==1 and n>1),first_credit=float(Fraction(1,n)) if position==1 else 0.0)
  position+=n
 assert sum(r['rank_points'] for r in group)==15
 return group
ranked=[]
for s in schemes:
 for case in sorted({r['vignette'] for r in rows}):ranked+=rank_group([dict(r) for r in rows if r['weight_scheme']==s and r['vignette']==case])
write('LLM_20_case_ranked_scores.csv',ranked)
matched_ranked=[]
for s in schemes:
 for rater in ['Rater_A','Rater_B','LLM_judge']:
  for case in ['V05','V15']:matched_ranked+=rank_group([dict(r) for r in comp if r['weight_scheme']==s and r['rater']==rater and r['vignette']==case])
write('matched_case_ranked_scores.csv',matched_ranked)
def summary(ranked,group_cols):
 result=[];frequency=[]
 keys=list(dict.fromkeys(tuple(r[k] for k in group_cols) for r in ranked))
 for key in keys:
  rr=[r for r in ranked if tuple(r[k] for k in group_cols)==key];meta=dict(zip(group_cols,key));group=[]
  for c in conditions:
   v=[r for r in rr if r['condition']==c]
   group.append(dict(**meta,condition=c,cases=len(v),total_rank_points=sum(r['rank_points'] for r in v),mean_rank=statistics.mean(r['midrank'] for r in v),sole_first=sum(r['sole_first'] for r in v),tied_first=sum(r['tied_first'] for r in v),fractional_first_credit=sum(r['first_credit'] for r in v),mean_score=statistics.mean(r['score_100'] for r in v),sd_score=statistics.stdev(r['score_100'] for r in v)))
   for k in range(1,6):frequency.append(dict(**meta,condition=c,rank=k,frequency=float(sum(Fraction(1,r['tie_size']) for r in v if r['occupied_first']<=k<=r['occupied_last']))))
  for r in group:
   higher=sum(x['total_rank_points']>r['total_rank_points'] for x in group);tied=sum(x['total_rank_points']==r['total_rank_points'] for x in group)
   r.update(overall_midrank=float(Fraction(2*(higher+1)+tied-1,2)),overall_competition_rank=higher+1,overall_tie_size=tied)
  result+=group
 return result,frequency
summ,freq=summary(ranked,['weight_scheme']);write('LLM_20_case_summary.csv',summ);write('LLM_20_case_rank_frequencies.csv',freq)
ms,mf=summary(matched_ranked,['weight_scheme','rater']);write('matched_two_case_rank_summary.csv',ms);write('matched_two_case_rank_frequencies.csv',mf)
old={r['condition']:r for r in read('inputs/original_rank_summary.csv')}
for r in summ:
 if r['weight_scheme']=='original_RJ':
  for c in ['total_rank_points','mean_rank','sole_first','tied_first','fractional_first_credit']:assert abs(float(r[c])-float(old[r['condition']][c]))<1e-12
proof={'weight_provider_count':3,'weight_providers':['RJ','Rater_A','Rater_B'],'raw_weight_sums':totals,'primary_exploratory_average':'Normalize each clinician to sum 1, then average three normalized vectors','raw_average_sensitivity':'Average raw weights, then normalize; equivalent to summed raw weights divided by 324','clinician_influence_in_normalized_average':{c:1/3 for c in cols},'clinician_influence_in_raw_average':{c:totals[c]/324 for c in cols},'scheme_integer_denominators':{s:den for s,(den,_) in coefficients.items()},'LLM_item_scores_changed':False,'model_judge_rerun':False,'LLM_transcripts':100,'LLM_cases':20,'matched_human_cases':['V05','V15'],'RJ_scores_pooled_with_other_humans':False,'RJ_importance_weights_included':True,'original_RJ_rank_results_reproduced':True,'all_scheme_weights_sum_to_one':True,'all_full_study_rank_point_totals_300':all(sum(r['total_rank_points'] for r in summ if r['weight_scheme']==s)==300 for s in schemes)}
(O/'weighting_audit.json').write_text(json.dumps(proof,indent=2))
for s in schemes:
 print('\n'+s)
 for r in sorted([r for r in summ if r['weight_scheme']==s],key=lambda r:r['overall_midrank']):print(r['overall_midrank'],r['condition'],'mean',round(r['mean_score'],3),'points',r['total_rank_points'],'firsts',r['sole_first'])

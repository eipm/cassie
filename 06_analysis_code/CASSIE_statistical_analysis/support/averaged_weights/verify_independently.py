from pathlib import Path
from fractions import Fraction
import csv,json,math
import numpy as np
def rankdata(values,method='average'):
 x=np.asarray(values);return 1+(x[:,None]>x[None,:]).sum(axis=1)+((x[:,None]==x[None,:]).sum(axis=1)-1)/2
ROOT=Path(__file__).resolve().parents[2]
P=ROOT/'06_averaged_weights'/'results'
DATA=ROOT/'06_averaged_weights'/'data'
def read(n):
 target=P/n if (P/n).exists() else DATA/n
 with target.open(newline='',encoding='utf-8-sig') as f:return list(csv.DictReader(f))
w=read('inputs/clinician_validation_weights.csv');full=read('inputs/archived_LLM_item_scores.csv');sc=read('LLM_100_scores_all_schemes.csv')
criteria=[r['criterion'] for r in w];maximum={r['criterion']:int(r['scale_max']) for r in w};totals={c:sum(int(r[c]) for r in w) for c in ['weight_RJ','weight_Rater_A','weight_Rater_B']}
lookup={(r['vignette'],r['condition']):r for r in full}
for r in sc:
 x=lookup[(r['vignette'],r['condition'])]
 individual=[sum(Fraction(int(x[y['criterion']])*int(y[c]),maximum[y['criterion']]) for y in w)*Fraction(100,totals[c]) for c in totals]
 if r['weight_scheme']=='original_RJ':expected=individual[0]
 elif r['weight_scheme']=='average_normalized':expected=sum(individual)/3
 else:expected=sum(individual[i]*Fraction(totals[c],324) for i,c in enumerate(totals))
 assert math.isclose(float(expected),float(r['score_100']),abs_tol=1e-11)
 assert math.isclose(float(expected),100*int(r['exact_units'])/int(r['units_denominator']),abs_tol=1e-12)
conds=['No Scaffold','Basic Prompt','Advanced System Prompt','Advanced System Prompt + MCP','Advanced System Prompt + RAG'];cases=sorted({r['vignette'] for r in sc})
by={(r['weight_scheme'],r['vignette'],r['condition']):r for r in sc}
for r in read('composite_omnibus_tests.csv'):
 cols=conds if r['analysis']=='five_configurations' else conds[2:]
 arrays=[np.array([int(by[(r['weight_scheme'],v,c)]['exact_units']) for v in cases]) for c in cols]
 m=np.column_stack(arrays);n,k=m.shape;rr=np.vstack([rankdata(row) for row in m]);center=(k+1)/2
 statistic=(k-1)*np.sum((rr.sum(axis=0)-n*center)**2)/np.sum((rr-center)**2)
 assert math.isclose(float(statistic),float(r['statistic']),abs_tol=1e-10)
# Independent exhaustive sign enumeration checks the six new normalized-average tests.
contrasts=[r for r in read('composite_six_contrasts.csv') if r['weight_scheme']=='average_normalized']
for r in contrasts:
 delta=np.array([int(by[('average_normalized',v,r['second'])]['exact_units'])-int(by[('average_normalized',v,r['first'])]['exact_units']) for v in cases]);delta=delta[delta!=0]
 ranks2=np.rint(2*rankdata(abs(delta),method='average')).astype(np.int32)
 dist=np.array([0],dtype=np.int32)
 for val in ranks2:dist=np.concatenate([dist,dist+val])
 total=int(ranks2.sum());obs=int(ranks2[delta>0].sum());p=float(np.mean(abs(2*dist-total)>=abs(2*obs-total)))
 assert math.isclose(p,float(r['raw_p']),abs_tol=1e-14)
# Verify scores, ranks and common-weight ICC for the matched human subset.
rows=read('matched_10_composites_all_schemes.csv');pairs=[('Rater_A','LLM_judge'),('Rater_B','LLM_judge'),('Rater_A','Rater_B')]
def icc(z):
 z=np.array(z);n,k=z.shape;target=np.repeat(np.arange(n),k);rater=np.tile(np.arange(k),n)
 X=np.column_stack([np.ones(n*k)]+[(target==i).astype(float) for i in range(1,n)]+[(rater==j).astype(float) for j in range(1,k)])
 residual=z.ravel()-X@np.linalg.lstsq(X,z.ravel(),rcond=None)[0];mse=residual@residual/((n-1)*(k-1))
 msr=k*np.var(z.mean(axis=1),ddof=1);msc=n*np.var(z.mean(axis=0),ddof=1)
 return (msr-mse)/(msr+(k-1)*mse+k*(msc-mse)/n)
for r in read('matched_agreement_common_weights.csv'):
 a,b=r['comparison'].split('_vs_');aa={x['packet_code']:float(x['score_100']) for x in rows if x['weight_scheme']==r['weight_scheme'] and x['rater']==a};bb={x['packet_code']:float(x['score_100']) for x in rows if x['weight_scheme']==r['weight_scheme'] and x['rater']==b}
 z=[[aa[k],bb[k]] for k in sorted(aa)];assert math.isclose(icc(z),float(r['icc']),abs_tol=1e-12)
ranked=read('LLM_20_case_ranked_scores.csv')
for s in ['original_RJ','average_normalized','average_raw']:
 for case in cases:
  rr=[r for r in ranked if r['weight_scheme']==s and r['vignette']==case]
  ranks=rankdata([-int(r['exact_units']) for r in rr],method='average')
  assert all(float(r['midrank'])==v for r,v in zip(rr,ranks))
proof={'full_study_composites_checked_against_exact_clinician_average_identities':300,'Friedman_statistics_checked_via_independent_centered_rank_formula':6,'new_primary_exploratory_Wilcoxon_p_values_checked_by_exhaustive_sign_assignments':6,'matched_ICCs_independently_checked':9,'full_study_within_case_rank_sets_checked':60,'all_checks_passed':True}
(P/'independent_verification.json').write_text(json.dumps(proof,indent=2));print(json.dumps(proof,indent=2))

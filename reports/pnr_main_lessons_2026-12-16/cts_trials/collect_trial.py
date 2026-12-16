import json,os,re
from pathlib import Path
profile=os.environ['CTS_PROFILE'];run=Path('/foss/runs/grouper/librelane/classic/runs')/f'main_cts_{profile}'
states=sorted(run.glob('*/state_out.json'),key=lambda p:int(p.parent.name.split('-')[0]))
m=json.loads(states[-1].read_text())['metrics'] if states else {}
ss8=list(run.with_name(run.name+'_ss8').glob('*-openroad-stapostpnr/state_out.json'))
sm=json.loads(ss8[0].read_text())['metrics'] if ss8 else {}
cts=''.join(p.read_text() for p in run.glob('*-openroad-cts/*.log'))
checks=[]
for p in run.rglob('openroad-*.log'):
 for count,phase,unsafe in re.findall(r'DIODE_PDN: checked (\d+) diodes at (\S+); unsafe=(\d+)',p.read_text()):
  checks.append({'stage':str(p.parent.relative_to(run)),'count':int(count),'phase':phase,'unsafe':int(unsafe)})
ctsd=list(run.glob('*-openroad-cts/*.def'));dummy_count=len(re.findall(r'^[ \t]*- clkload',ctsd[0].read_text(),re.M)) if ctsd else None
record={'profile':profile,'origin_main':'a2069aa','placement_job':10560,'raw_exit':int(Path('/foss/runs/pnr.exit').read_text()),'last_stage':states[-1].parent.name if states else None,'sink':re.findall(r'Sink buffer is (\S+)\.',cts),'dummy_instances':dummy_count,'guard_checks':checks,
 'metrics':{k:v for k,v in m.items() if k.startswith(('timing__setup__ws__corner:','timing__hold__ws__corner:','design__max_slew_violation__count__corner:')) or k in ['design__instance__area__stdcell','design__instance__utilization','design__instance__utilization__stdcell','route__drc_errors','magic__drc_error__count','design__lvs_error__count','antenna__violating__nets']},
 'ss8':{k:v for k,v in sm.items() if k.endswith('__corner:max_ss_125C_3v00') and k.startswith(('timing__setup__ws','timing__hold__ws'))}}
Path('/foss/runs/result.json').write_text(json.dumps(record,indent=2)+'\n');print(json.dumps(record,indent=2))

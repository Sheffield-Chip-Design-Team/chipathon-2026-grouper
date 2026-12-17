import json,re,sys
from pathlib import Path
folder=Path(sys.argv[1]);records=[]
for corner in ['nom_tt_025C_3v30','min_ff_n40C_3v60','max_ss_125C_3v00']:
 s=(folder/f'rcx_sta.{corner}.log').read_text()
 p=re.findall(r'ECOSTA\s+rcx\s+\S+\s+setup_ws\s+([-\d.]+).*?hold_ws\s+([-\d.]+)',s)
 if len(p)!=1:raise RuntimeError(f'{corner}: missing or duplicate RCX timing')
 setup,hold=map(float,p[0]);records.append({'corner':corner,'setup_ws_ns':setup,'hold_ws_ns':hold,'frequency_mhz':8 if corner.startswith('max_ss') else 10})
Path(folder/'timing_summary.json').write_text(json.dumps(records,indent=2)+'\n')
print(json.dumps(records))
sys.exit(0 if all(x['hold_ws_ns']>=0.05 and x['setup_ws_ns']>=0.05 for x in records) else 3)

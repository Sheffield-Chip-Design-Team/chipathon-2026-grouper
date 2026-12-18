#!/usr/bin/env python3
"""Copy the views a LibreLane step's state_out.json points at into a staging
directory, and rewrite the paths, so another job can start from that step.
  stage_state.py <run dir on the NAS> <step glob> <out dir> <out dir as the container sees it>"""
import glob, json, os, re, shutil, sys
run, step, out, cont = sys.argv[1:5]
src = glob.glob(f"{run}/{step}/state_out.json")[0]
host = re.sub(r"(/srv/eda/runs/james/[^/]+/\d+)/.*", r"\1", run)
os.makedirs(out, exist_ok=True)
def fix(v):
    if isinstance(v, dict): return {k: fix(x) for k, x in v.items()}
    if isinstance(v, list): return [fix(x) for x in v]
    if isinstance(v, str) and v.startswith("/foss/runs/"):
        h = v.replace("/foss/runs", host, 1)
        if os.path.isfile(h):
            rel = h.split("/runs/")[-1].replace("/", "__")
            shutil.copy2(h, f"{out}/{rel}"); return f"{cont}/{rel}"
        print("missing", h)
    return v
s = json.load(open(src)); m = s.pop("metrics"); s = fix(s); s["metrics"] = m
json.dump(s, open(f"{out}/state.json", "w"), indent=1); print(src, "->", out, len(os.listdir(out)), "files")

import re,sys
def pins(f):
    t=open(f).read(); u=int(re.search(r'UNITS DISTANCE MICRONS (\d+)',t).group(1))
    die=re.search(r'DIEAREA \( (-?\d+) (-?\d+) \) \( (-?\d+) (-?\d+) \)',t).groups()
    p=t[t.index('\nPINS '):t.index('END PINS')]; out={}
    for blk in re.split(r'\n\s*- ',p)[1:]:
        n=blk.split()[0]; d=re.search(r'DIRECTION (\w+)',blk); use=re.search(r'USE (\w+)',blk)
        sh=[]
        for m in re.finditer(r'LAYER (\S+) \( (-?\d+) (-?\d+) \) \( (-?\d+) (-?\d+) \)\s+\+ (?:FIXED|PLACED) \( (-?\d+) (-?\d+) \) (\w+)',blk):
            l,a,b,c,e,x,y,o=m.groups(); a,b,c,e,x,y=[int(v)/u for v in (a,b,c,e,x,y)]
            if o=='N': r=(x+a,y+b,x+c,y+e)
            elif o=='S': r=(x-c,y-e,x-a,y-b)
            elif o=='E': r=(x+b,y-c,x+e,y-a)
            elif o=='W': r=(x-e,y+a,x-b,y+c)
            else: r=(x+a,y+b,x+c,y+e)
            sh.append((l,)+tuple(round(v,3) for v in r))
        out[n]=(d.group(1) if d else None, use.group(1) if use else None, sorted(sh))
    return out,[int(v)/u for v in die]
a,da=pins(sys.argv[1]); b,db=pins(sys.argv[2])
print("die",da,db); print("pins template",len(a),"final",len(b))
print("only template:",sorted(set(a)-set(b))[:20]); print("only final:",sorted(set(b)-set(a))[:20])
bad=0
for n in sorted(set(a)&set(b)):
    if a[n]!=b[n]:
        bad+=1
        if bad<=12: print("DIFF",n,"\n  T",a[n],"\n  F",b[n])
print("differing pins:",bad,"of",len(set(a)&set(b)))

import sys,os,difflib
A,B=sys.argv[1:3]
tot=0; rows=[]; files=set()
for base in (A,B):
    for root,_,fs in os.walk(base):
        for f in fs: files.add(os.path.relpath(os.path.join(root,f),base))
for rel in sorted(files):
    if rel=='manifest.json': continue
    pa=os.path.join(A,rel); pb=os.path.join(B,rel)
    try:
        a=open(pa).read().splitlines() if os.path.exists(pa) else []
        b=open(pb).read().splitlines() if os.path.exists(pb) else []
    except UnicodeDecodeError: continue
    if a==b: continue
    d=[l for l in difflib.unified_diff(a,b,lineterm='',n=0) if l[:1] in '+-' and not l.startswith(('+++','---'))]
    rows.append((len(d),rel)); tot+=len(d)
for n,r in sorted(rows,reverse=True): print(f"{n:6d} {r}")
print("changed files:",len(rows),"changed lines (+/-):",tot, "| total generated files:", len(files)-1)

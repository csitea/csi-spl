import json,sys,collections
g=collections.defaultdict(list)
for f in sys.argv[1:]:
  try:
    for x in json.load(open(f)): g[(x['visit'],x['arm'])].append(x)
  except Exception as e: print(f,e)
def m(a): a=sorted(a);n=len(a);return a[n//2] if n%2 else (a[n//2-1]+a[n//2])/2
def q(a): return f'{m(a):.0f} [{min(a):.0f}..{max(a):.0f}]'
for (v,a),r in sorted(g.items()):
  p=[sum(x['names'].get(k,0) for k in('V8.ParseFunction','V8.CompileIgnition','V8.CompileCode','V8.CompileIgnitionFinalization')) for x in r]
  print(f"{v:7}{a:12} n={len(r)} firstMsg {q([x['fm'] for x in r])} bars {q([x['sh'] for x in r if x.get('sh',0)>0] or [0])} busy {q([x['busy'] for x in r])} longtask>50 {q([x['tbt'] for x in r])} parse+compile {q(p)} bg {q([x.get('bg',0) for x in r])} js {m([x['js'] for x in r]):.0f}/{m([x['jsKB'] for x in r]):.0f}KB")

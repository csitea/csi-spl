import json,re,sys,gzip,zlib,collections
pub=sys.argv[1]
B='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';D={c:i for i,c in enumerate(B)}
def vlq(s):
  o=[];v=sh=0
  for c in s:
    d=D[c];v|=(d&31)<<sh
    if d&32: sh+=5
    else: o.append(-(v>>1) if v&1 else v>>1);v=sh=0
  return o
def attr(f):
  import os
  code=open(f'{pub}/_nuxt/{f}',encoding='utf8').read()
  if not os.path.exists(f'{pub}/_nuxt/{f}.map'): return {'(no map) '+f:[code]}
  m=json.load(open(f'{pub}/_nuxt/{f}.map'))
  lines=code.split('\n');out=collections.defaultdict(list);src=0
  for ln,seg in enumerate(m['mappings'].split(';')):
    if ln>=len(lines):break
    L=lines[ln];col=0;pc=0;cur='(glue)'
    for s in seg.split(','):
      if not s: continue
      v=vlq(s);col+=v[0]
      out[cur].append(L[pc:col]);pc=col
      if len(v)>1: src+=v[1];cur=m['sources'][src]
      else: cur='(glue)'
    out[cur].append(L[pc:])
  return out
def docset(h):
  t=open(f'{pub}/{h}').read()
  r=set()
  for l in re.findall(r'<link\b[^>]*rel="modulepreload"[^>]*>|<script\b[^>]*src=[^>]*>',t):
    x=re.search(r'(?:href|src)="/_nuxt/([^"]+\.js)"',l)
    if x:r.add(x.group(1))
  return r
def norm(s):
  s=s.split('?')[0];s=re.sub(r'.*node_modules/(?!.*node_modules/)','npm:',s);s=re.sub(r'^(\.\./)+','',s);return s
for h in sys.argv[2:]:
  fs=docset(h);tot=collections.Counter();raw=collections.Counter()
  for f in fs:
    a=attr(f);size=len(gzip.compress(open(f'{pub}/_nuxt/{f}','rb').read(),6))
    p={k:len(zlib.compress(''.join(v).encode(),6)) for k,v in a.items()};s=sum(p.values()) or 1
    for k,v in p.items(): tot[norm(k)]+=v*size/s;raw[norm(k)]+=len(''.join(a[k]).encode())
  print(h,len(fs),'chunks',round(sum(tot.values())/1024,1),'KB gz;',len(tot),'modules')
  for k,v in tot.most_common(26): print(f'  {v/1024:6.1f} gz {raw[k]/1024:7.1f} raw  {k}')
  json.dump({k:[v,raw[k]] for k,v in tot.items()},open(f'{pub}/../attr-{h}.json','w'))

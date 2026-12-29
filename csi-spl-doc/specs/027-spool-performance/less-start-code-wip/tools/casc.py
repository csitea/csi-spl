import os,sys,gzip,re
D='/tmp/claude-1004/s/468006579506/scratchpad/dist/'
def nx(r): return {f:open(D+r+'/_nuxt/'+f,'rb').read() for f in os.listdir(D+r+'/_nuxt') if f.endswith(('.js','.css'))}
for a,b in [('x-plain','x-edit'),('x-cmap','x-cmap2'),('x-gmap','x-gmap2')]:
  if not(os.path.isdir(D+a) and os.path.isdir(D+b)): print('missing',a,b);continue
  A,B=nx(a),nx(b);ch=[f for f in B if f not in A];g=lambda l:sum(len(gzip.compress(B[f],6)) for f in l)/1024
  print(a,'->',b,'changed',len(ch),'of',len(B),f'{g(ch):.0f} KB',sorted((-len(gzip.compress(B[f],6))//1024,f) for f in ch)[:5])
  t=open(D+b+'/200.html').read();m=re.search(r'<script type="importmap"[^>]*>(.*?)</script>',t);print('  importmap in html',len(m.group(1)) if m else None, [f for f in os.listdir(D+b+'/_nuxt') if 'map' in f.lower()][:3])

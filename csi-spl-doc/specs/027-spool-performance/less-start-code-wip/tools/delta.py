import os,re,gzip,subprocess,sys,glob
from concurrent.futures import ThreadPoolExecutor
C='/tmp/claude-1004/s/468006579506/scratchpad/ci/'
order=['bd8621bfe5','c7ec6b0e10','cd8dc9a7bf','f72cac727b','8494079962','e5a1b6e857','227deab6cc']
def nx(r): return {f:open(C+r+'/_nuxt/'+f,'rb').read() for f in os.listdir(C+r+'/_nuxt') if re.search(r'\.(js|css)$',f)}
import json
stat=lambda s:re.findall(r'(?:import|from)\s*"\./([\w-]+\.js)"',s)
def first(r,N):  # what a /channel visit fetches: 200.html's set + closure of the layout and channel page chunks (by content marks), en core catalogue
  t=open(C+r+'/index.html').read()
  s=set(re.findall(r'href="/_nuxt/([^"]+\.(?:js|css))"',''.join(re.findall(r'<link\b[^>]*rel="(?:modulepreload|stylesheet|preload)"[^>]*>',t))))|set(re.findall(r'<script\b[^>]*src="/_nuxt/([^"]+)"',t))
  return {f for f in s if f in N}
gz=lambda b:len(gzip.compress(b,6))
def norm(b): return re.sub(rb'[A-Za-z0-9_-]{8}\.(js|css)',b'H.\\1',b)
import tempfile
T=tempfile.mkdtemp(dir=os.environ['TMPDIR'])
def dcz(new,old):
  a=tempfile.mktemp(dir=T);b=a+'.o'
  open(a,'wb').write(new);open(b,'wb').write(old)
  n=len(subprocess.run(['zstd','-19','-q','-c','--patch-from='+b,a],capture_output=True).stdout);os.unlink(a);os.unlink(b);return n
prev=None
for r in order:
  N=nx(r);F=first(r,N)
  if prev:
    PN,PF,pr=prev;new=[f for f in F if f not in PN];allnew=[f for f in N if f not in PN]
    onorm={norm(b):f for f,b in PN.items()}
    casc=[f for f in new if norm(N[f]) in onorm]
    import difflib
    # dictionary: the previous release's home set as one blob (what the browser holds)
    olds=sorted(PF);blob=b''.join(PN[f] for f in olds)
    with ThreadPoolExecutor(3) as ex: d=list(ex.map(lambda f:dcz(N[f],blob),new))
    print(pr,'->',r,'| first screen',len(F),'files',sum(gz(N[f]) for f in F)//1024,'KB gz; changed',len(new),'=',sum(gz(N[f]) for f in new)/1024//1,'KB gz; only a hash inside changed',len(casc),'=',sum(gz(N[f]) for f in casc)//1024,'KB; with dictionary',round(sum(d)/1024,1),'KB | all files changed',len(allnew),'of',len(N))
  prev=(N,F,r)

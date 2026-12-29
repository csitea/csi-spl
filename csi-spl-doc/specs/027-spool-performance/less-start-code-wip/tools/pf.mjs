// usage: ARMS=name=dir,name=dir N=5 VISITS=first,repeat [CPU=4] node trace.mjs out.json
import {createRequire} from 'node:module';import {pathToFileURL} from 'node:url';import {createServer} from 'node:http';import {existsSync,readFileSync,statSync,writeFileSync} from 'node:fs';import {join,extname} from 'node:path';import {gzipSync} from 'node:zlib';import http2 from 'node:http2'
const HD='/tmp/claude-1004/s/468006579506/scratchpad/',H2=process.env.H1!=='1',SPKI='--ignore-certificate-errors-spki-list='+readFileSync(HD+'lab.spki','utf8').trim()
const require=createRequire('/opt/csi/csi-spl-wt/c-334/csi-spl-wui/package.json');const pp=(await import(pathToFileURL(require.resolve('puppeteer-core')).href)).default
const T={'.html':'text/html; charset=utf-8','.js':'text/javascript','.css':'text/css','.json':'application/json','.svg':'image/svg+xml','.png':'image/png','.webp':'image/webp','.woff2':'font/woff2'}
const PATH=process.env.P||'/channel/alerts',CPU=+(process.env.CPU||4),N=+(process.env.N||5),SEL=process.env.SEL||'article.msg[data-msg-id]'
const VIS=(process.env.VISITS||'first,repeat').split(',')
const DESK=process.env.DESK==='1'
const NET=process.env.NET==='0'?null:{offline:false,latency:150,downloadThroughput:1.6e6/8,uploadThroughput:750e3/8}
function serve(root){const c=new Map();const log=[];const h=(q,r)=>{const u=new URL(q.url,'http://x');if(q.method==='POST'){r.writeHead(202);r.end('{}');return}
 let f=null;for(const k of [u.pathname,u.pathname+'.html',join(u.pathname,'index.html')]){const g=join(root,k);if(existsSync(g)&&statSync(g).isFile()){f=g;break}}
 const miss=!f;f??=join(root,'200.html');if(!c.has(f))c.set(f,gzipSync(readFileSync(f)));const b=c.get(f);log.push({p:u.pathname,b:b.length,t:Date.now(),purpose:q.headers['sec-purpose']||''})
 r.writeHead(miss&&u.pathname.startsWith('/_nuxt/')?404:200,{'content-type':T[extname(f)]||'application/octet-stream','content-encoding':'gzip','cache-control':u.pathname.startsWith('/_nuxt/')?'public, max-age=31536000, immutable':'no-cache'});r.end(b)}
 const s=H2?http2.createSecureServer({key:readFileSync(HD+'lab.key'),cert:readFileSync(HD+'lab.crt'),allowHTTP1:true},h):createServer(h)
 return new Promise(ok=>s.listen(0,'127.0.0.1',()=>ok({base:(H2?'https':'http')+'://localhost:'+s.address().port,log,stop:()=>s.close()})))}
const CAT=['devtools.timeline','v8','disabled-by-default-v8.compile','blink.user_timing','toplevel']
const EV={'v8.compile':'compile','v8.compileModule':'compile','v8.produceCache':'compile','v8.produceModuleCache':'compile','V8.CompileCode':'compile_lazy','EvaluateScript':'evaluate','v8.evaluateModule':'evaluate','FunctionCall':'call','RunMicrotasks':'micro','Layout':'layout','UpdateLayoutTree':'style','ParseHTML':'html','MinorGC':'gc','MajorGC':'gc','V8.GCScavenger':'gc','TimerFire':'timer','FireIdleCallback':'idle'}
let RETRY=0;async function one(...a){for(let i=0;;i++){try{return await one1(...a)}catch(e){if(i>1||!/imeout/.test(String(e)))throw e;RETRY++;await Promise.all((await a[3].pages()).map(p=>p.close().catch(()=>0)));try{await a[0].newPage().then(p=>p.close())}catch{}}}}
async function one1(b,arm,visit,ctx){const p=await ctx.newPage();await p.setViewport(DESK?{width:1440,height:900}:{width:390,height:844,isMobile:true,hasTouch:true,deviceScaleFactor:3})
 await p.evaluateOnNewDocument((sel)=>{const st=()=>{const e=document.querySelector(sel);if(e){if(!window.__fm){window.__fm=performance.now();performance.mark('first-msg')}return}requestAnimationFrame(st)};requestAnimationFrame(st);window.__lt=[];new PerformanceObserver(l=>{for(const e of l.getEntries())window.__lt.push([e.startTime,e.duration])}).observe({type:'longtask',buffered:true})},SEL)
 const c=await p.createCDPSession();await c.send('Network.enable');if(NET)await c.send('Network.emulateNetworkConditions',NET);await c.send('Emulation.setCPUThrottlingRate',{rate:CPU})
 const from=arm.log.length;await p.tracing.start({categories:CAT})
 await p.goto(arm.base+PATH,{waitUntil:'domcontentloaded',timeout:20000});await p.waitForFunction('window.__fm',{timeout:25000})
 const fm=await p.evaluate(()=>window.__fm);const net=arm.log.slice(from).map(x=>({...x}))
 const buf=await p.tracing.stop();const res=await p.evaluate(()=>({fcp:performance.getEntriesByName('first-contentful-paint')[0]?.startTime,lt:window.__lt}))
 const tr=JSON.parse(new TextDecoder().decode(buf)).traceEvents
 const mark=tr.find(e=>e.name==='first-msg'),pid=mark.pid,tid=mark.tid,end=mark.ts,start=end-fm*1000
 const ev=tr.filter(e=>e.pid===pid&&e.tid===tid&&e.ph==='X'&&e.ts>=start&&e.ts<end).sort((a,b)=>a.ts-b.ts||b.dur-a.dur)
 const self={},st=[],NM={};const pop=()=>{const e=st.pop();const k=EV[e.name]||(e.name==='RunTask'||/ThreadControllerImpl|ThreadPool/.test(e.name)?'task_other':'other');NM[e.name]=(NM[e.name]||0)+(e.dur-e.kid)/1000;self[k]=(self[k]||0)+(e.dur-e.kid)/1000}
 for(const e of ev){e.kid=0;e.dur=Math.min(e.dur||0,end-e.ts);while(st.length&&st.at(-1).ts+st.at(-1).dur<=e.ts)pop();if(st.length)st.at(-1).kid+=e.dur;st.push(e)}while(st.length)pop()
 const busy=Object.entries(self).filter(([k])=>k!=='task_other').reduce((a,[,v])=>a+v,0)
 const cc={hit:0,miss:0,rej:0,bytes:0};for(const e of tr){if(e.pid!==pid)continue;const a=e.args?.data;if(/v8\.compileModule|v8\.compile$/.test(e.name)&&a){if(a.consumedCacheSize){cc.hit++;cc.bytes+=a.consumedCacheSize;if(a.cacheRejected)cc.rej++}else cc.miss++}};const evals=ev.filter(e=>e.name==='v8.evaluateModule').length,comp=ev.filter(e=>e.name==='v8.compileModule').length
 const js=net.filter(x=>x.p.startsWith('/_nuxt/')&&x.p.endsWith('.js'))
 await p.close();await new Promise(r=>setTimeout(r,200))
 return{names:NM,cc,net:process.env.NETLOG?net.map(x=>[x.p,x.b,x.t-net[0].t]):0,arm:arm.name,visit,fm,fcp:res.fcp,busy,self,evals,comp,js:js.length,jsKB:js.reduce((a,x)=>a+x.b,0)/1024,css:net.filter(x=>x.p.endsWith('.css')).length,all:net.length,allKB:net.reduce((a,x)=>a+x.b,0)/1024,tbt:res.lt.filter(x=>x[0]<fm).reduce((a,x)=>a+Math.max(0,x[1]-50),0)}}
const b=await pp.launch({executablePath:'/usr/bin/google-chrome',headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--disable-gpu','--disable-background-networking',SPKI]})
const arms=[];for(const a of process.env.ARMS.split(',')){const[i,d]=a.split('=');arms.push({name:i,...await serve(d)})}

import{mkdtempSync as mk}from'node:fs';
const arm=arms[0];for(const P2 of (process.env.PS||'/channel/alerts,/lobby,/').split(',')){const ctx=await b.createBrowserContext();const p=await ctx.newPage();await p.setViewport({width:390,height:844,isMobile:true,hasTouch:true,deviceScaleFactor:3});const c=await p.createCDPSession();await c.send('Network.enable');await c.send('Network.emulateNetworkConditions',NET);await c.send('Emulation.setCPUThrottlingRate',{rate:4});
await p.evaluateOnNewDocument((sel)=>{const f=()=>{if(document.querySelector(sel)){window.__fm=performance.now();return}requestAnimationFrame(f)};requestAnimationFrame(f)},'article.msg[data-msg-id], .spool-shell .sidebar, .channel-list, [data-pane=channels]');
const from=arm.log.length,t0=Date.now();await p.goto(arm.base+P2,{waitUntil:'domcontentloaded'});await p.waitForFunction('window.__fm',{timeout:30000}).catch(()=>0);const ready=Date.now()-t0;await new Promise(r=>setTimeout(r,12000));
const n=arm.log.slice(from),u=x=>x.filter(y=>y.p.startsWith('/_nuxt/')),pre=u(n.filter(x=>x.t-t0<=ready)),post=u(n.filter(x=>x.t-t0>ready)),kb=l=>(l.reduce((a,x)=>a+x.b,0)/1024).toFixed(0);
console.log(P2,'ready',ready,'ms | before:',pre.length,'files',kb(pre),'KB | after, no click:',post.length,'files',kb(post),'KB, last at',Math.max(...post.map(x=>x.t-t0)),'ms; marked prefetch',post.filter(x=>x.purpose).length);await ctx.close()}
await b.close();arms.forEach(a=>a.stop())

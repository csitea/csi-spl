import {readFileSync,writeFileSync,readdirSync,cpSync,rmSync} from 'node:fs';import {gzipSync} from 'node:zlib'
const S='/tmp/claude-1004/s/468006579506/scratchpad',src=process.argv[2]||'base',D=S+'/dist/'
const nx=D+src+'/_nuxt/',files=readdirSync(nx),js={};for(const f of files)if(f.endsWith('.js'))js[f]=readFileSync(nx+f,'utf8')
const stat=f=>[...js[f].matchAll(/(?:import|from)\s*"\.\/([\w-]+\.js)"/g)].map(m=>m[1])
const closure=roots=>{const s=new Set(),q=[...roots];while(q.length){const f=q.pop();if(!js[f]||s.has(f))continue;s.add(f);q.push(...stat(f))}return s}
const find=(re)=>Object.keys(js).filter(f=>re.test(js[f]))
const t1=JSON.parse(readFileSync(S+'/'+(process.env.LOG||'t3.json')));const net=t1.find(x=>x.visit==='first').net.map(x=>x[0].split('/').pop())
const html=readFileSync(D+src+'/200.html','utf8');const have=new Set([...html.matchAll(/rel="modulepreload"[^>]*href="\/_nuxt\/([^"]+)"|<script[^>]*src="\/_nuxt\/([^"]+)"/g)].map(m=>m[1]||m[2]))
const seenJs=net.filter(f=>js[f]&&!have.has(f)),seenCss=net.filter(f=>f.endsWith('.css')&&!html.includes('rel="stylesheet" href="/_nuxt/'+f)&&!f.startsWith('entry'))
const layout=find(/spool-shell/).filter(f=>net.includes(f)),page=find(/channel-load-older|channel-error|FeedHeader/)
// entry closure from the modules fetched: roots whose static closure explains most files
const cl=f=>[...closure([f])].filter(x=>!have.has(x)).length
const roots=seenJs.map(f=>[cl(f),f]).sort((a,b)=>b[0]-a[0]).slice(0,6);console.log('late js',seenJs.length,'late css',seenCss.length,'biggest closures',roots.map(r=>r.join(':')).join(' '))
const two=[...closure(roots.slice(0,2).map(r=>r[1]))].filter(f=>!have.has(f));console.log('closure of top two',two.length,'all fetched covered',seenJs.filter(f=>two.includes(f)).length)
const mk=(name,fn)=>{rmSync(D+name,{recursive:true,force:true});cpSync(D+src,D+name,{recursive:true});fn(D+name)}
const early=(list,css)=>{const code=`!function(){if(/^\\/(?:[a-z]{2}\\/)?channel\\//.test(location.pathname)){var h=document.head,a=${JSON.stringify([...list.map(f=>f.slice(0,-3))].join(' '))}.split(" "),c=${JSON.stringify(css.join(' '))}.split(" ");a.forEach(function(f){var l=document.createElement("link");l.rel="modulepreload";l.href="/_nuxt/"+f+".js";l.crossOrigin="";h.appendChild(l)});c.forEach(function(f){if(!f)return;var l=document.createElement("link");l.rel="preload";l.as="style";l.href="/_nuxt/"+f;l.crossOrigin="";h.appendChild(l)})}}()`;return`<script>${code}</script>`}
const put=(d,tag)=>{const p=d+'/200.html';const h=readFileSync(p,'utf8');const o=h.replace('</head>',tag+'</head>');console.log('200.html gz',gzipSync(h).length,'->',gzipSync(o).length);writeFileSync(p,o)}
mk(src+'-early',d=>put(d,early(seenJs,seenCss)))
const hint=(d,set)=>{for(const f of set)writeFileSync(d+'/_nuxt/'+f,'//# allFunctionsCalledOnLoad\n'+js[f])}
mk(src+'-hint',d=>hint(d,[...have,...seenJs]))
mk(src+'-both',d=>{put(d,early(seenJs,seenCss));hint(d,[...have,...seenJs])})
// grouping estimate: one file per layer against many
const sum=l=>l.reduce((a,f)=>a+gzipSync(js[f]).length,0);console.log('late js gz as',seenJs.length,'files',sum(seenJs),'as one',gzipSync(seenJs.map(f=>js[f]).join('\n')).length)

import {readFileSync,readdirSync} from 'node:fs';import {gzipSync,brotliCompressSync,constants as c} from 'node:zlib';import {join} from 'node:path'
const pub=process.argv[2]
const br=b=>brotliCompressSync(b,{params:{[c.BROTLI_PARAM_QUALITY]:11}}).length
const memo={};const size=f=>memo[f]??=(()=>{const b=readFileSync(join(pub,f));return{raw:b.length,gz:gzipSync(b).length,br:br(b)}})()
for(const h of ['200.html','index.html']){
 const t=readFileSync(join(pub,h),'utf8')
 const pick=(re)=>[...new Set([...t.matchAll(re)].map(m=>m[1]))]
 const links=[...t.matchAll(/<link\b[^>]*>/g)].map(m=>m[0])
 const by=r=>[...new Set(links.filter(l=>new RegExp(`rel="${r}"`).test(l)).map(l=>l.match(/href="([^"]+)"/)[1]))]
 const mp=by('modulepreload'),pf=by('prefetch'),pl=by('preload'),css=by('stylesheet'),sc=pick(/<script\b[^>]*src="([^"]+)"/g)
 const deferred=[...t.matchAll(/data-[a-z-]*prefetch[^=]*="?([^">]*)/g)].length
 const sum=l=>l.filter(x=>x.startsWith('/')).reduce((a,f)=>{const s=size(f);return{n:a.n+1,raw:a.raw+s.raw,gz:a.gz+s.gz,br:a.br+s.br}},{n:0,raw:0,gz:0,br:0})
 console.log(h,'doc',JSON.stringify({raw:t.length,gz:gzipSync(t).length,br:br(Buffer.from(t))}))
 console.log('  js first',JSON.stringify(sum([...new Set([...mp,...sc])].filter(x=>x.endsWith('.js')))))
 console.log('  css',JSON.stringify(sum(css)),'preload',JSON.stringify(sum(pl.filter(x=>!css.includes(x)))),pl.length)
 console.log('  prefetch links',JSON.stringify(sum(pf)),'deferredAttr',deferred)
}
const js=readdirSync(join(pub,'_nuxt')).filter(x=>/\.(js|css)$/.test(x));let T={n:0,raw:0,gz:0,br:0};for(const f of js){const s=size('/_nuxt/'+f);T.n++;T.raw+=s.raw;T.gz+=s.gz;T.br+=s.br};console.log('all js+css',JSON.stringify(T))

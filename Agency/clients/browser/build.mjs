import {build} from 'esbuild'
import {readdir,readFile,writeFile,copyFile,mkdir} from 'node:fs/promises'
import {resolve,join} from 'node:path'
import {execFileSync} from 'node:child_process'
const src=resolve(process.env.AGENCY_ROOT||'../..')
const base=join(src,'clients/browser')
const out=resolve(process.env.AGENCY_APP_OUTPUT||'public')
const common=join(src,'internal/studio/web')
await mkdir(out,{recursive:true})
const go=execFileSync('go',['env','GOROOT'],{encoding:'utf8'}).trim()
if(!process.env.AGENCY_SKIP_GO){
 execFileSync('go',['build','-trimpath','-buildvcs=false','-ldflags=-s -w','-o',join(out,'agency.wasm'),'./clients/browser'],
 {cwd:src,env:{...process.env,GOOS:'js',GOARCH:'wasm',CGO_ENABLED:'0'},stdio:'inherit'})
}
await copyFile(join(go,'lib/wasm/wasm_exec.js'),join(out,'go.js'))
await copyFile(join(go,'LICENSE'),join(out,'go-license.txt')).catch(()=>copyFile(join(go,'../LICENSE'),join(out,'go-license.txt')))
const aliases={'node:url':join(base,'url.js'),path:'path-browserify',stream:'stream-browserify','node:path':'path-browserify',
'node:stream':'stream-browserify','node:util':'util','node:events':'events','node:buffer':'buffer'}
await build({entryPoints:[join(base,'worker.js')],bundle:true,platform:'browser',format:'iife',
 alias:aliases,nodePaths:[resolve('node_modules')],minify:true,target:'es2022',outfile:join(out,'office-worker.js'),
 define:{'process.env.NODE_ENV':'"production"'}})
for(const name of await readdir(common)){
 const entry=join(common,name)
 if(/\.(css|js|html)$/.test(name)){
  let text=await readFile(entry,'utf8')
  text=text.replaceAll("'/agency_'","'./agency_'").replace(/(["'(])\/(?!\/|api\/)([A-Za-z0-9_-]+\.(?:js|woff2|png|svg|webp|css|jpg|wav))/g,'$1./$2')
  if(name==='index.html')text=text.replace('src="./app.js"','src="./browser.js"').replace('Connecting to your office…','Opening your private office in this browser…')
  await writeFile(join(out,name),text)
 }else await copyFile(entry,join(out,name))
}
await copyFile(join(base,'browser.js'),join(out,'browser.js'))

await copyFile('node_modules/@wllama/wllama/esm/wasm/wllama.wasm',join(out,'wllama.wasm'))
await copyFile('node_modules/@wllama/wllama-compat/wasm/wllama.wasm',join(out,'wllama-compat.wasm'))

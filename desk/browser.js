// A tab-local channel keeps the existing UI and every office permission check.
// Requests for static assets and approved external links use normal fetch.
const worker=new Worker(new URL('./office-worker.js',import.meta.url))
const requests=new Map()
const original=window.fetch.bind(window)
let serial=0
const showError=(message)=>{
 const target=document.querySelector('.boot p')||document.getElementById('alerts')
 target.textContent=message
}
worker.onerror=()=>showError('The office could not open. Reload this tab or try a browser with local storage enabled.')
worker.onmessage=({data:m})=>{
 if(m.kind==='session'){
  let tab
  try{tab=JSON.parse(sessionStorage.getItem('agency.tab'))}catch{}
  if(!tab?.id||tab.key?.length!==32){
   tab={id:crypto.randomUUID(),key:Array.from(crypto.getRandomValues(new Uint8Array(32)))}
   try{sessionStorage.setItem('agency.tab',JSON.stringify(tab))}catch{}
  }
  worker.postMessage({kind:'session',key:new Uint8Array(tab.key),id:tab.id})
  const status=document.createElement('div')
  status.className='private-browser-note'
  status.textContent='Private tab · Export important work before closing.'
  document.body.prepend(status)
 }else if(m.kind==='ready'){
  import('./app.js').catch(err=>showError('Could not open the interface. Please reload.'))
 }else if(m.kind==='error')showError(m.message)
 else if(m.kind==='reply'){
  const call=requests.get(m.id)
  if(!call)return
  requests.delete(m.id)
  call.close()
  if(m.error){call.reject(new Error(m.error));return}
  call.resolve(new Response([204,304,205].includes(m.status)?null:m.body,{status:m.status,headers:{'Content-Type':m.type,ETag:m.etag}}))
 }
}
window.EventSource=undefined
window.fetch=async (path,options={})=>{
 if(typeof path!=='string'||!path.startsWith('/api/'))return original(path,options)
 const headers=Object.fromEntries(new Headers(options.headers))
 const body=options.body==null ? new Uint8Array() : new Uint8Array(await new Response(options.body).arrayBuffer())
 const id=++serial,signal=options.signal
 signal?.throwIfAborted()
 return new Promise((resolve,reject)=>{
  const abort=()=>{requests.delete(id);worker.postMessage({kind:'abort',id});reject(signal.reason)}
  signal?.addEventListener('abort',abort,{once:true})
  requests.set(id,{resolve,reject,close:()=>signal?.removeEventListener('abort',abort)})
  worker.postMessage({id,kind:'api',method:options.method||'GET',path,headers,body},[body.buffer])
 })
}

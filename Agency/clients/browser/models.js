import { known, receive, stored } from './storage.js'
import { Wllama } from '@wllama/wllama'
import { sha256 } from '@noble/hashes/sha2.js'
import { bytesToHex } from '@noble/hashes/utils.js'
import packs from '../../internal/studio/starter-packs.json'

// Verification and inference both stay in dedicated workers. Only public model
// weights are requested here, using pinned revisions and no account tokens.
const fileUrl=(pack,file)=>'https://huggingface.co/'+pack.repo+'/resolve/'+pack.revision+'/'+encodeURIComponent(file.name)
const hosted=path=>new URL(path,self.location.href).href
const manifest=id=>{
 const pack=packs.find(p=>p.id===id)
 if(!pack)throw new Error('Unknown model')
 return pack
}
const present=new Set()
const cached=new Map()
let resolver,loaded,loading
function installStatus(pack,file,blob){
 cached.set(file.sha256,blob)
 if(pack.files.every(f=>cached.has(f.sha256)))present.add(pack.id)
}
async function checkFile(blob,file){
 if(blob?.size!==file.bytes)return false
 const hash=sha256.create()
 // WebKit limits data buffered by a multipart blob stream. Read small
 // independent slices, including after an interrupted download resumes.
 const stride=2<<20
 for(let offset=0;offset<blob.size;offset+=stride){
  hash.update(new Uint8Array(await blob.slice(offset,offset+stride).arrayBuffer()))
 }
 return bytesToHex(hash.digest())===file.sha256
}
// Each content-addressed weight is a browser-private file. A matching length
// is only a hint on reload, since the complete digest is checked before use.
let store
async function storage(){
 if(store===undefined)store=(async()=>{
  try{
   const root=await navigator.storage.getDirectory()
   return await root.getDirectoryHandle('agency-models-v1',{create:true})
  }catch{return null}
 })()
 return store
}
async function existing(directory,file){
 if(!directory)return stored(file)
 try{return await (await directory.getFileHandle(file.sha256)).getFile()}
 catch(err){if(err.name!=='NotFoundError')throw err}
}
export async function indexPacks(){
 const dir=await storage()
 if(!dir){
  for(const pack of packs)if((await Promise.all(pack.files.map(known))).every(Boolean))present.add(pack.id)
  return false
 }
 for(const pack of packs){
  const files=await Promise.all(pack.files.map(file=>existing(dir,file)))
  if(pack.files.every((f,i)=>files[i]?.size===f.bytes))present.add(pack.id)
 }
 return true
}
self.agencyInstalled=id=>present.has(id)
self.agencyFetchPack=async({id,idx,signal,report})=>{
 const pack=manifest(id),file=pack.files[idx]
 const dir=await storage()
 if(!dir){
  const blob=await receive(file,fileUrl(pack,file),signal,report,checkFile)
  installStatus(pack,file,blob)
  return true
 }
 const handle=await dir.getFileHandle(file.sha256,{create:true})
 const local=await handle.getFile()
 if(local.size===file.bytes&&await checkFile(local,file)){
  installStatus(pack,file,local);report(file.bytes);return true
 }
 present.delete(id)
 if(cached.has(file.sha256))cached.delete(file.sha256)
 const url=fileUrl(pack,file)
 let offset=local.size<file.bytes?local.size:0
 const headers=offset?{'Range':'bytes='+offset+'-'}:{}
 const response=await fetch(url,{signal,headers,mode:'cors',credentials:'omit',referrerPolicy:'no-referrer'})
 if(response.status===200)offset=0
 if(!response.ok||!response.body)throw new Error('Model download not available')
 const reader=response.body.getReader()
 const sink=await handle.createSyncAccessHandle()
 const hash=sha256.create()
 let received=0,update=0
 try{
  sink.truncate(offset)
  const buf=new Uint8Array(1<<20)
  while(received<offset){
   const chunk=buf.subarray(0,Math.min(buf.length,offset-received))
   const count=sink.read(chunk,{at:received})
   if(!count)throw new Error('Could not resume file')
   hash.update(chunk.subarray(0,count));received+=count
  }
  for(;;){
   const {done,value}=await reader.read()
   signal.throwIfAborted()
   if(done)break
   if(received+value.length>file.bytes)throw new Error('Download too large')
   hash.update(value)
   if(sink.write(value,{at:received})!==value.length)throw new Error('Insufficient local storage')
   received+=value.length
   if(performance.now()-update>240){report(received);update=performance.now()}
  }
  if(received!==file.bytes||bytesToHex(hash.digest())!==file.sha256){
   sink.truncate(0)
   throw new Error('Integrity check failed')
  }
  report(received)
 }finally{sink.flush();sink.close()}
 const verified=await handle.getFile()
 installStatus(pack,file,verified)
 return true
}
self.agencyUnload = id=>{
 if(id!==loaded)return
 const old=resolver;loaded=resolver=undefined
 loading=old.exit().catch(()=>{})
}
async function localModel(id,signal){
 if(loaded===id&&resolver)return resolver
 if(loaded)self.agencyUnload(loaded)
 await loading
 const pack=manifest(id)
 const files=[]
 for(const f of pack.files){
   if(!cached.has(f.sha256)){
    const blob=await existing(await storage(),f)
    if(!await checkFile(blob,f)){
      present.delete(id)
      throw new Error('Check the local model download')
    }
    installStatus(pack,f,blob)
   }
   files.push(cached.get(f.sha256))
 }
 signal.throwIfAborted()
 const model=new Wllama({default:hosted('wllama.wasm')},{suppressNativeLog:true,logger:{log(){},warn(){},error(){},debug(){}}})
 model.setCompat({wasm:hosted('wllama-compat.wasm')})
 try{
  await model.loadModel(files,{n_ctx:pack.context,n_threads:1,n_batch:128,n_ubatch:128,n_gpu_layers:0,mmproj_offload:false,reasoning:false,warmup:false,image_max_tokens:512})
 }catch(err){
  await model.exit().catch(()=>{})
  throw err
 }
 loaded=id
 resolver=model
 return model
}
self.agencyInfer=async({id,input,media,limit,grammar,signal,report})=>{
 const llm=await localModel(id,signal)
 const [system,text]=JSON.parse(input)
 const content=media ? [{type:media[0]===82?'audio':'image',data:media.buffer},...(text?[{type:'text',text}]:[])] : text
 const messages=[{role:'system',content:system},{role:'user',content}]
 const stream=await llm.createChatCompletion({messages,stream:true,temperature:0,...(grammar?{grammar}:{}),max_tokens:limit,abortSignal:signal,chat_template_kwargs:{enable_thinking:false}})
 let usage,output=0
 for await(const chunk of stream){
  signal.throwIfAborted()
  if(chunk.usage)usage=chunk.usage
  const delta=chunk.choices?.[0]?.delta?.content
  if(delta){report(delta);output++}
  if(chunk.choices?.[0]?.finish_reason==='length')throw new Error('Output limit reached')
 }
 return {input:usage?.prompt_tokens||0,output:usage?.completion_tokens||output}
}
self.agencySpeak=async({id,input,signal})=>{
 const llm=await localModel(id,signal)
 const [voice,words]=JSON.parse(input)
 const data=await llm.createSpeech({input:words,voice,lang:'en',response_format:'wav',abortSignal:signal})
 return new Uint8Array(data.audio)
}

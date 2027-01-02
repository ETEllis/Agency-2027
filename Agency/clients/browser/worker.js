import {indexPacks} from './models.js'
import { memfs } from 'memfs'
import { Buffer } from 'buffer'
import { posix } from 'path-browserify'

const scope = globalThis
const {fs} = memfs()
const stdout = (fd, chunk) => {
  if (fd === 2 && scope.debugOffice) console.error(new TextDecoder().decode(chunk).slice(0,512))
  return chunk.length
}
const writeSync = fs.writeSync.bind(fs)
const write = fs.write.bind(fs)
fs.writeSync = (fd,chunk,...rest) => fd < 3 ? stdout(fd,chunk) : writeSync(fd,chunk,...rest)
fs.write = (fd,b,off,len,pos,callback) => fd < 3 ? callback(null,stdout(fd,b.subarray(off,off+len))) :
  write(fd,b,off,len,pos,callback)
scope.Buffer=Buffer
scope.fs=fs
scope.path=posix
scope.process={cwd:()=>"/",getuid:()=>1000,geteuid:()=>1000,getgid:()=>1000,getegid:()=>1000,
 getgroups:()=>[1000],getpid:()=>1,getppid:()=>0,pid:1,ppid:0,env:{},platform:'browser',umask:()=>0o077}
importScripts('./go.js')

const fail = error => scope.postMessage({kind:'error',message:error.message??String(error)})
let db, pending=Promise.resolve()
function request(req){
 return new Promise((resolve,reject)=>{req.onsuccess=()=>resolve(req.result);req.onerror=()=>reject(req.error)})
}
function read(key){return request(db.transaction('local').objectStore('local').get(key))}
async function put(key,value){
 const tx=db.transaction('local','readwrite')
 const done=new Promise((ok,no)=>{tx.oncomplete=ok;tx.onabort=()=>no(tx.error);tx.onerror=()=>no(tx.error)})
 tx.objectStore('local').put(value,key)
 await done
}
async function openOffice(){
 const durableFiles=await indexPacks()
 for(const action of ['agencyFetchPack','agencyInfer','agencySpeak']){
  const fn=scope[action]
  scope[action]=async options=>{
   try{return await fn(options)}
   catch(err){console.warn('Agency local operation',action,err.name);throw err}
  }
 }
 // Private browsing may forbid persisting a CryptoKey. Give such a tab
 // its own short-lived key instead of losing the entire first-run flow.
 const temporary=!durableFiles
 let session
 if(temporary){
  session=await new Promise(resolve=>{
   scope.onmessage=({data})=>{if(data.kind==='session')resolve(data)}
   scope.postMessage({kind:'session'})
  })
 }
 const open=indexedDB.open('agency-office-'+scope.location.pathname+(temporary?'-'+session.id:''),1)
 open.onupgradeneeded=()=>open.result.createObjectStore('local')
 db=await request(open)
 // The durable state is sealed using a browser-held, nonextractable key.
 // Never persist API credentials or a native office's permanent owner token here.
 let key=temporary?await crypto.subtle.importKey('raw',session.key,'AES-GCM',false,['encrypt','decrypt']):await read('seal')
 if(temporary)session.key.fill(0)
 if (!key) {
   key=await crypto.subtle.generateKey({name:'AES-GCM',length:256},false,['encrypt','decrypt'])
   await put('seal',key)
 }
 scope.agencyKey=crypto.getRandomValues(new Uint8Array(32))
 const before=await read('checkpoint')
 if(before){
   const bytes=await crypto.subtle.decrypt({name:'AES-GCM',iv:before.iv},key,before.data)
   scope.agencyData=new Uint8Array(bytes)
 }
 scope.agencyCheckpoint=bytes=>{
   pending=pending.then(async()=>{
    const iv=crypto.getRandomValues(new Uint8Array(12))
    const data=await crypto.subtle.encrypt({name:'AES-GCM',iv},key,bytes)
    await put('checkpoint',{iv,data})
   }).catch(fail)
 }
 scope.onmessage=({data})=>scope.agencyLocal?.(data)
 const go=new Go()
 go.env={HOME:'/office',TMPDIR:'/tmp',GOMAXPROCS:'1',GOMEMLIMIT:'192MiB'}
 fs.mkdirSync('/tmp',{mode:0o700,recursive:true})
 const res=await fetch('./agency.wasm')
 if(!res.ok)throw new Error('The browser office failed to download.')
 const mod=await WebAssembly.instantiate(await res.arrayBuffer(),go.importObject)
 await go.run(mod.instance)
}
if(navigator.locks){
 navigator.locks.request('agency-'+scope.location.pathname,{ifAvailable:true},async lock=>{
  if(!lock)throw new Error('This office is already open in another tab. Return to it to continue.')
  await openOffice()
 }).catch(fail)
} else openOffice().catch(fail)

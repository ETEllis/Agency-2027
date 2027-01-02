// On browsers where origin-private file handles aren't available, keep
// immutable model chunks in IndexedDB. Leave complete chunks in place on pause.
let opening
const partSize=4<<20
function database(){
 if(!opening)opening=new Promise((resolve,reject)=>{
  const req=indexedDB.open('agency-model-files-v1',1)
  req.onupgradeneeded=()=>req.result.createObjectStore('packs')
  req.onsuccess=()=>resolve(req.result)
  req.onerror=()=>reject(req.error)
 })
 return opening
}
async function operation(method,id,chunk){
 const db=await database()
 const tx=db.transaction('packs',method==='get'?'readonly':'readwrite')
 const store=tx.objectStore('packs')
 return new Promise((done,reject)=>{
  const req=method==='put'?store.put(chunk,id):store[method](id)
  tx.oncomplete=()=>done(req.result)
  tx.onabort=()=>reject(tx.error)
  tx.onerror=()=>reject(tx.error)
 })
}
export async function known(file){
 return await operation('get',file.sha256)===file.bytes
}
async function progress(file){
 return (await operation('get',file.sha256))||0
}
export async function stored(file){
 const total=await progress(file),parts=[]
 for(let pos=0;pos<total;pos+=partSize){
  const part=await operation('get',file.sha256+'-'+pos)
  if(part?.byteLength!==Math.min(total-pos,partSize)){
   await operation('delete',file.sha256)
   return new Blob()
  }
  parts.push(part)
 }
 return new Blob(parts)
}
export async function receive(file,url,signal,report,verify){
 let offset=await progress(file)
 if(offset>=file.bytes){
  const present=await stored(file)
  if(await verify(present,file)){report(file.bytes);return present}
  offset=0
 }
 const response=await fetch(url,{headers:offset?{Range:'bytes='+offset+'-'}:{},signal,credentials:'omit',referrerPolicy:'no-referrer'})
 if(!response.ok||!response.body)throw new Error('Unavailable model')
 if(response.status===200)offset=0
 const rd=response.body.getReader()
 let chunk=new Uint8Array(partSize),used=0
 while(true){
  const {value,done}=await rd.read()
  signal.throwIfAborted()
  if(done)break
  if(offset+used+value.length>file.bytes)throw new Error('Unexpected size')
  for(let i=0;i<value.length;){
   const n=Math.min(value.length-i,chunk.length-used)
   chunk.set(value.subarray(i,i+n),used)
   used+=n;i+=n
   if(used===partSize||offset+used===file.bytes){
    await operation('put',file.sha256+'-'+offset,chunk.slice(0,used))
    offset+=used
    await operation('put',file.sha256,offset)
    report(offset)
    used=0
   }
  }
 }
 const blob=await stored(file)
 if(!await verify(blob,file)){
  await operation('delete',file.sha256)
  throw new Error('Incomplete download')
 }
 return blob
}

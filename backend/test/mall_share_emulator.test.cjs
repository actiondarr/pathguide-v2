'use strict';
const {test,before,after}=require('node:test'), assert=require('node:assert/strict');
const {randomBytes,createHash}=require('node:crypto');
const {createRequire}=require('node:module');
const host=process.env.FIRESTORE_EMULATOR_HOST, project=process.env.GCLOUD_PROJECT;
// Explicit local-only guard. Never create real profiles or call production.
if(!/^127\.0\.0\.1:\d+$/.test(host||'') || !/^demo-[a-z0-9-]+$/.test(project||''))
  throw Error('Loopback Firestore emulator AND demo project required');
const f=require('../functions/mall_share_entry');
const lib=require('../functions/mall_share'), localRequire=createRequire(require.resolve('../functions'));
const {getFirestore}=localRequire('firebase-admin/firestore');
const db=getFirestore();
const prefix='s2-'+randomBytes(6).toString('hex');
const owner=prefix+'-owner',bob=prefix+'-b',c=prefix+'-c';
const src='s2-example-map', shareId=lib.hash(Buffer.from('PathGuide mall share v1|'+owner+'|'+src)).slice(0,32);
function pkg(revision,source=src,tail=lib.CHUNK+100) {
 const manifest=Buffer.from(JSON.stringify({sourceVersion:revision,sourceRevision:revision,document:{id:source,name:'Synthetic mall'},images:[]}));
 const header=Buffer.alloc(44);header.write('PGMALL01');header.writeUInt32BE(manifest.length,8);
 createHash('sha256').update(manifest).digest().copy(header,12);return Buffer.concat([header,manifest,Buffer.alloc(tail,revision)]);
}
function call(uid,op,data={},overrides={}) {
 return f.mallShare.run({auth:{uid,token:{firebase:{sign_in_provider:'google.com'}}},app:{appId:'synthetic'},
 data:{expectedUid:uid,op,shareId,...data},...overrides});
}
const err=code=>e=>e.code===code;
const start=(data,rev=0,recipients=[bob])=>({digest:lib.hash(data),byteLength:data.length,expectedRevision:rev,recipientUids:recipients,label:'Synthetic mall'});
async function upload(buf,meta=start(buf)) {
 await call(owner,'begin',meta);
 for(let off=0;off<buf.length;off+=lib.CHUNK) await call(owner,'put',{...meta,index:off/lib.CHUNK,data:buf.subarray(off,off+lib.CHUNK).toString('base64')});
 return call(owner,'publish',meta);
}
const key=row=>({digest:row.digest,version:row.version,revision:row.revision});
let v1,v2,orig;
before(async()=>{await Promise.all([owner,bob,c].map(u=>db.doc('users/'+u).set({status:'active'})));});
after(async()=>{await db.terminate();});
test('unknown signed-out, non-Google and missing app identity fail before store access',async()=>{
 await assert.rejects(call(owner,'list',{kind:'owned'},{auth:null}),err('unauthenticated'));
 await assert.rejects(call(owner,'list',{kind:'owned'},{auth:{uid:owner,token:{firebase:{sign_in_provider:'anonymous'}}}}),err('unauthenticated'));
 await assert.rejects(call(owner,'list',{kind:'owned'},{app:null}),err('failed-precondition'));
 await assert.rejects(call(owner,'list',{kind:'owned',expectedUid:bob}),err('permission-denied'));
});
test('incomplete or mis-hashed package never becomes visible; larger than cloud limit rejected',async()=>{
 const bytes=pkg(1), m=start(bytes);await call(owner,'begin',m);
 await assert.rejects(call(owner,'publish',m),err('failed-precondition'));
 assert.equal((await call(bob,'list',{kind:'received'})).shares.length,0);
 await assert.rejects(call(owner,'begin',{...m,byteLength:lib.MAX+1}),err('invalid-argument'));
 const altered={...m,digest:'f'.repeat(64)};
 await assert.rejects(upload(bytes,altered),err('data-loss'));
});
test('publish two chunks and download exactly the bytes only for named member',async()=>{
 orig=pkg(1);v1=await upload(orig);assert.equal(v1.version,1);assert.equal(v1.sourceId,src);
 assert.equal((await call(owner,'list',{kind:'owned'})).shares[0].shareId,shareId);
 const inbox=(await call(bob,'list',{kind:'received'})).shares;assert.equal(inbox.length,1);
 assert.deepEqual(inbox[0].recipientUids,[]);assert.equal((await call(c,'list',{kind:'received'})).shares.length,0);
 const chunks=[];for(let i=0;i<2;i++) chunks.push(Buffer.from((await call(bob,'get',{...key(v1),index:i})).data,'base64'));
 assert.deepEqual(Buffer.concat(chunks),orig);
 await assert.rejects(call(c,'get',{...key(v1),index:0}),err('permission-denied'));
 await assert.rejects(call(bob,'members',{expectedRevision:1,recipientUids:[c]}),err('permission-denied'));
});
test('only newer revision of the same map can replace current; stale writes and reads are rejected',async()=>{
 await assert.rejects(upload(pkg(2,'another-map'),start(pkg(2,'another-map'),1)),err('invalid-argument'));
 await assert.rejects(upload(orig,start(orig,1)),err('failed-precondition'));
 const next=pkg(2);v2=await upload(next,start(next,1));
 assert.equal(v2.version,2);assert.equal(v2.revision,2);
 await assert.rejects(call(bob,'get',{...key(v1),index:1}),err('aborted'));
 assert.equal((await call(bob,'verify',{...key(v1),ownerUid:owner})).state,'different');
 assert.equal((await call(bob,'verify',{...key(v2),ownerUid:owner})).state,'current');
 await assert.rejects(call(owner,'members',{expectedRevision:1,recipientUids:[]}),err('aborted'));
});
test('revoking before next chunk rejects remaining reads/verification; local copies are not erased',async()=>{
 await call(bob,'get',{...key(v2),index:0});
 const r=await call(owner,'members',{expectedRevision:v2.revision,recipientUids:[c]});
 await assert.rejects(call(bob,'get',{...key(v2),index:1}),err('permission-denied'));
 await assert.rejects(call(bob,'verify',{...key(v2),ownerUid:owner}),err('permission-denied'));
 assert.equal((await call(bob,'list',{kind:'received'})).shares.length,0);
 assert.equal((await call(c,'list',{kind:'received'})).shares.length,1);
 v2=r;
});
test('recipient and owner account deletion deny access immediately; cleanup removes grants and artifacts',async()=>{
 const svc=lib.makeService(db);
 await db.doc('account_deletions/'+c).set({schemaVersion:1});
 await assert.rejects(call(c,'status',key(v2)),err('permission-denied'));
 await svc.purge(c);
 const changed=(await call(owner,'list',{kind:'owned'})).shares[0];assert.deepEqual(changed.recipientUids,[]);
 await call(owner,'members',{expectedRevision:changed.revision,recipientUids:[bob]});
 await db.doc('account_deletions/'+owner).set({schemaVersion:1});
 assert.equal((await call(bob,'list',{kind:'received'})).shares.length,0);
 await assert.rejects(call(bob,'status',key(changed)),err('permission-denied'));
 await svc.purge(owner);
 assert.equal((await db.doc('mallPublishedShares/'+shareId).get()).exists,false);
 assert.equal((await db.collection('users/'+owner+'/mallShareArtifacts').get()).empty,true);
});

test('a concurrent owner edit cannot silently restore revoked permissions; bounded work stops before reads',async()=>{
 const u=prefix+'-race',v=prefix+'-peer',original=pkg(3,'race-map');
 await Promise.all([u,v].map(x=>db.doc('users/'+x).set({status:'active'})));
 const m={...start(original,0,[v]),shareId:lib.hash(Buffer.from('PathGuide mall share v1|'+u+'|race-map')).slice(0,32)};
 await call(u,'begin',m);
 for(let i=0;i<Math.ceil(original.length/lib.CHUNK);i++)await call(u,'put',{...m,index:i,data:original.subarray(i*lib.CHUNK,(i+1)*lib.CHUNK).toString('base64')});
 const row=await call(u,'publish',m);
 const race=await Promise.allSettled([[],[v]].map(recipientUids=>call(u,'members',{shareId:m.shareId,expectedRevision:row.revision,recipientUids})));
 assert.equal(race.filter(r=>r.status==='fulfilled').length,1);assert.equal(race.find(r=>r.status==='rejected').reason.code,'aborted');
 await db.doc('users/'+u+'/mallSharePrivate/requests').set({day:new Date().toISOString().slice(0,10),units:4096});
 await assert.rejects(call(u,'list',{kind:'owned'}),err('resource-exhausted'));
});

test('an active member sees version-only changes and loses the listener on removal', async t => {
  const {initializeTestEnvironment, assertFails} = require('@firebase/rules-unit-testing');
  const {doc, collection, getDocs, getDocFromServer, setDoc, onSnapshot} = require('firebase/firestore');
  const env = await initializeTestEnvironment({projectId: project, firestore: {
    host:'127.0.0.1', port:Number(host.split(':')[1]),
    rules:require('node:fs').readFileSync(require('node:path').join(__dirname,'../firestore.rules'),'utf8'),
  }});
  t.after(() => env.cleanup());
  const sender = prefix+'-fresh-owner', reader=prefix+'-fresh-reader';
  await Promise.all([sender,reader].map(uid=>db.doc('users/'+uid).set({status:'active'})));
  const id=lib.hash(Buffer.from('PathGuide mall share v1|'+sender+'|'+src)).slice(0,32);
  async function send(n) {
    const body=pkg(n,src,16), meta={...start(body,n-1,[reader]),shareId:id};
    await call(sender,'begin',meta);
    await call(sender,'put',{...meta,index:0,data:body.toString('base64')});
    return call(sender,'publish',meta);
  }
  await send(1);
  const client=uid=>env.authenticatedContext(uid,{firebase:{sign_in_provider:'google.com'}}).firestore();
  const path='mallShareSignals/'+id, receiver=client(reader), ref=doc(receiver,path);
  await assertFails(getDocFromServer(doc(client('uninvited'),path)));
  await assertFails(getDocFromServer(doc(receiver,'mallPublishedShares/'+id)));
  await assertFails(getDocs(collection(receiver,'mallShareSignals')));
  await assertFails(setDoc(ref,{version:3,revision:3}));
  const events = [];
  let resolve;
  const unsubscribe=onSnapshot(ref,{includeMetadataChanges:true},snap=>{
    if (!snap.metadata.fromCache) { events.push(snap.data()); resolve?.(); }
  },e=>{events.push(e.code);resolve?.();});
  t.after(unsubscribe);
  async function next(){
    if (!events.length) await new Promise((ok,fail)=>{
      const alarm=setTimeout(()=>fail(Error('no server event')),6000);
      resolve=()=>{clearTimeout(alarm);ok();};
    });
    return events.shift();
  }
  assert.deepEqual(await next(),{version:1,revision:1});
  await send(2);
  assert.deepEqual(await next(),{version:2,revision:2});
  await call(sender,'members',{shareId:id,recipientUids:[],expectedRevision:2});
  assert.equal(await next(),'permission-denied');
  await assertFails(getDocFromServer(ref));
});

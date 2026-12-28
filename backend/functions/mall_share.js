'use strict';
// Private, server-only package transport. Firestore rules remain deny-by-default.
// Never download through a public URL or trust an offline client-side ACL.
const {createHash,randomBytes} = require('node:crypto');
const {TextDecoder} = require('node:util');
const MAX = 32 * 1024 * 1024, CHUNK = 384 * 1024, CAP = 256 * 1024 * 1024;
const UID = /^[A-Za-z0-9_-]{1,128}$/, ID = /^[0-9a-f]{32}$/, HASH = /^[0-9a-f]{64}$/;
class ShareError extends Error { constructor(code) { super(code); this.code=code; } }
function demand(ok, code='invalid-argument') { if (!ok) throw new ShareError(code); }
function integer(n,min,max) { return Number.isSafeInteger(n)&&n>=min&&n<=max; }
function validUid(v) { return typeof v==='string'&&UID.test(v); }
function audience(x, owner) {
  demand(Array.isArray(x) && x.length<=8 && x.every(u=>validUid(u)&&u!==owner) && new Set(x).size===x.length);
  return [...x].sort();
}
function author(request) {
  demand(!!request.app, 'failed-precondition');
  const uid=request.auth?.uid;
  demand(validUid(uid)&&request.auth?.token?.firebase?.sign_in_provider==='google.com','unauthenticated');
  demand(uid===request.data?.expectedUid,'permission-denied'); return uid;
}
function info(row, uid) {
  return Object.fromEntries(['ownerUid','shareId','label','version','revision','digest','byteLength','sourceId','sourceRevision'].map(k=>[k,row[k]])
    .concat([['recipientUids',uid===row.ownerUid?row.recipientUids:[]]]));
}
const hash = bytes=>createHash('sha256').update(bytes).digest('hex');
function readHeader(buf,totalSize) {
  demand(buf.length>=44 && buf.subarray(0,8).equals(Buffer.from('PGMALL01')));
  const length=buf.readUInt32BE(8);
  demand(length>0&&length<=1024*1024&&44+length<=totalSize&&44+length<=buf.length);
  const body=buf.subarray(44,44+length);
  demand(hash(body)===buf.subarray(12,44).toString('hex'));
  let m;try { m=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(body)); } catch {throw new ShareError('invalid-argument');}
  demand(m && m.document && typeof m.document.id==='string' && m.document.id.length>0&&m.document.id.length<=128 &&
    integer(m.sourceRevision,1,2147483647)&&integer(m.sourceVersion,1,2147483647));
  const mall=m.document.mall;
  const count=key=> Array.isArray(mall?.[key]) ? mall[key].length : null;
  return {sourceId:m.document.id,sourceRevision:m.sourceRevision,
    summary:{floorCount:count('floors'),shopCount:count('shops'),entranceCount:mall?count('gates')??0:null,
      shopNames:Array.isArray(mall?.shops)?mall.shops.filter(s=>typeof s?.name==='string'&&s.name.length<=120)
        .slice(0,32).map(s=>s.name):[]}};

}
function makeService(db, clock=Date.now) {
  const user=uid=>db.doc('users/'+uid), guard=uid=>db.doc('account_deletions/'+uid);
  const shares=db.collection('mallPublishedShares');
  const signal=id=>db.collection('mallShareSignals').doc(id);
  // Invalidate listeners in the same transaction as the ACL or version edit.
  // No name, member ids, content or route identifiers in the document body.
  function publishRow(t, rowRef, after) {
    t.set(rowRef,after);
    t.set(signal(rowRef.id),{version:after.version,revision:after.revision});
  }
  const ref=(uid,digest)=>user(uid).collection('mallShareArtifacts').doc(digest);
  const counter=uid=>user(uid).collection('mallSharePrivate').doc('budget');
  const piece=(ref,i)=>ref.collection('parts').doc(String(i));
  async function active(t,uid) {
    const [a,g]=await Promise.all([t.get(user(uid)),t.get(guard(uid))]);
    demand(a.data()?.status==='active'&&!g.exists,'permission-denied');
  }
  async function canRead(t,r,who) {
    const row=(await t.get(r)).data();
    demand(row&&(row.ownerUid===who||row.recipientUids.includes(who)),'permission-denied');
    await active(t,who); if(row.ownerUid!==who) await active(t,row.ownerUid);
    return row;
  }
  // Only one current invitation per map; no bearer token is retained in
  // Firestore. Approval/acceptance and the ordinary member ACL are atomic.
  const invites=db.collection('mallShareInvites');
  const tokenPattern=/^[A-Za-z0-9_-]{43}$/;
  const liveInvite=(i,row)=>i&&row&&i.ownerUid===row.ownerUid&&
    i.version===row.version&&i.digest===row.digest&&i.open&&
    (i.expiresAt===null||clock()<i.expiresAt);
  const management=i=>i?Object.fromEntries(['inviteId','version','open','maxApplicants',
    'requiresApproval','allowedUid','expiresAt','applications','ownerLabel'].map(k=>[k,i[k]])):null;
  function close(t,id){t.delete(invites.doc(id));}
  async function inviteOperation(who,d) {
    const op=d.op;
    if(op==='invite-preview'||op==='invite-join'){
      demand(typeof d.token==='string'&&tokenPattern.test(d.token)&&
        Buffer.from(d.token,'base64url').toString('base64url')===d.token,'permission-denied');
      const tokenHash=hash(Buffer.from(d.token));
      return db.runTransaction(async t=>{
        await active(t,who);
        const found=(await t.get(invites.where('tokenHash','==',tokenHash).limit(1))).docs[0];
        const i=found?.data();
        demand(i&&i.ownerUid!==who,'permission-denied');
        const rowRef=shares.doc(found.id), row=(await t.get(rowRef)).data();
        demand(liveInvite(i,row)&&(!i.allowedUid||i.allowedUid===who),'permission-denied');
        await active(t,i.ownerUid);
        const applied=i.applications.find(a=>a.uid===who);
        demand(applied?.state!=='denied','permission-denied');
        if(op==='invite-preview') {
          let summary=row.summary;
          // A legacy published map's manifest is still server-held. Read
          // only the bounded header from verified, immutable chunks.
          if(!summary||summary.floorCount===null||!Array.isArray(summary.shopNames)) {
            const header=[];
            for(let index=0;index<Math.min(Math.ceil(row.byteLength/CHUNK),Math.ceil((1024*1024+44)/CHUNK));index++){
              const part=(await t.get(piece(ref(row.ownerUid,row.digest),index))).data()?.data;
              demand(part,'data-loss');header.push(part);
            }
            summary=readHeader(Buffer.concat(header),row.byteLength).summary;
          }
          demand(summary&&[summary.floorCount,summary.shopCount,summary.entranceCount].every(x=>integer(x,0,32768)),'data-loss');
          return {...info(row,who),...summary,ownerLabel:i.ownerLabel,
            requiresApproval:i.requiresApproval,expiresAt:i.expiresAt,
            state:row.recipientUids.includes(who)?'joined':applied?.state||'available'};
        }
        demand(d.version===row.version&&d.digest===row.digest,'aborted');
        if(row.recipientUids.includes(who))return {state:'joined'};
        if(applied?.state==='pending')return {state:'pending'};
        demand(!applied&&i.applications.length<i.maxApplicants,'resource-exhausted');
        const state=i.requiresApproval?'pending':'joined';
        if(state==='joined'){
          demand(row.recipientUids.length<8,'resource-exhausted');
          publishRow(t,rowRef,{...row,recipientUids:audience([...row.recipientUids,who],row.ownerUid),revision:row.revision+1});
        }
        t.set(found.ref,{...i,applications:[...i.applications,{uid:who,state}],applicationUids:[...(i.applicationUids||[]),who]});
        return {state};
      });
    }
    demand(typeof d.shareId==='string'&&ID.test(d.shareId));
    const rowRef=shares.doc(d.shareId), slot=invites.doc(d.shareId);
    return db.runTransaction(async t=>{
      await active(t,who);
      const row=(await t.get(rowRef)).data(), i=(await t.get(slot)).data();
      demand(row&&row.ownerUid===who,'permission-denied');
      if(op==='invite-manage')return management(i)||{};
      if(op==='invite-create'){
        demand(integer(d.maxApplicants,1,8)&&
          (d.expiresInHours===null||integer(d.expiresInHours,1,720))&&
          typeof d.requiresApproval==='boolean'&&
          (d.allowedUid==null||(validUid(d.allowedUid)&&d.allowedUid!==who))&&
          typeof d.ownerLabel==='string'&&d.ownerLabel.trim()===d.ownerLabel&&d.ownerLabel.length>0&&d.ownerLabel.length<=80);
        demand(d.expectedRevision===row.revision,'aborted');
        if(d.allowedUid)await active(t,d.allowedUid);
        const token=randomBytes(32).toString('base64url'), inviteId=randomBytes(16).toString('hex');
        const next={inviteId,tokenHash:hash(Buffer.from(token)),ownerUid:who,version:row.version,
          digest:row.digest,open:true,maxApplicants:d.maxApplicants,requiresApproval:d.requiresApproval,
          allowedUid:d.allowedUid||null,expiresAt:d.expiresInHours===null?null:clock()+3600000*d.expiresInHours,
          ownerLabel:d.ownerLabel,applications:[],applicationUids:[]};
        t.set(slot,next);return {...management(next),token};
      }
      demand(i&&d.inviteId===i.inviteId,'aborted');
      if(op==='invite-close'){t.set(slot,{...i,open:false});return {ok:true};}
      demand(op==='invite-decide'&&liveInvite(i,row)&&i.requiresApproval,'permission-denied');
      demand(typeof d.allow==='boolean'&&validUid(d.applicantUid)&&d.expectedRevision===row.revision,'aborted');
      const applicant=i.applications.find(a=>a.uid===d.applicantUid);
      demand(applicant?.state==='pending','failed-precondition');
      let after=row;
      if(d.allow){
        await active(t,applicant.uid);
        const members=Array.from(new Set([...row.recipientUids,applicant.uid]));
        demand(members.length<=8,'resource-exhausted');
        after={...row,recipientUids:audience(members,who),revision:row.revision+1};
        publishRow(t,rowRef,after);
      }
      t.set(slot,{...i,applications:i.applications.map(a=>a.uid===applicant.uid?{...a,state:d.allow?'joined':'denied'}:a)});
      return info(after,who);
    });
  }
  async function handle(request) {
    const who=author(request), d=request.data, op=d.op;
    demand(['begin','put','publish','members','list','status','get','verify','invite-create','invite-preview','invite-join','invite-manage','invite-close','invite-decide'].includes(op));
    // Per-account work budget is charged before fan-out. In particular an
    // interrupted digest check is not an unlimited free re-read of all parts.
    // This bounds application work; it is not a project-wide billing cap.
    const cost=op==='invite-preview'?6:op==='list'?26:op==='publish'?4+Math.ceil((integer(d.byteLength,45,MAX)?d.byteLength:MAX)/CHUNK):1;
    await db.runTransaction(async t=>{
      await active(t,who);
      const meter=user(who).collection('mallSharePrivate').doc('requests'),day=new Date().toISOString().slice(0,10);
      const old=(await t.get(meter)).data();
      const units=(old?.day===day?old.units:0)+cost;demand(units<=4096,'resource-exhausted');
      t.set(meter,{day,units});
    });
    if(op.startsWith('invite-')) return inviteOperation(who,d);
    if(op==='list') {
      demand(d.kind==='owned'||d.kind==='received');
      demand(d.after==null || (typeof d.after==='string'&&ID.test(d.after)));
      return db.runTransaction(async t=>{
        await active(t,who);
        let q=shares.where(d.kind==='owned'?'ownerUid':'recipientUids',d.kind==='owned'?'==':'array-contains',who)
          .orderBy('__name__').limit(12);
        if(d.after) q=q.startAfter(d.after);
        const results=(await t.get(q)).docs;
        const out=[];
        for (const s of results) {
          const row=s.data();
          if(row.ownerUid!==who) {
            try { await active(t,row.ownerUid); } catch(e) { if(e.code==='permission-denied')continue;throw e; }
          }
          out.push(info(row,who));
        }
        return {shares:out,after:results.length===12?results.at(-1).id:null};
      });
    }
    demand(typeof d.shareId==='string'&&ID.test(d.shareId));
    const rowRef=shares.doc(d.shareId);
    if(op==='status'||op==='get'||op==='verify') {
      return db.runTransaction(async t=>{
        const row=await canRead(t,rowRef,who);
        if(op==='verify') {
          demand(row.ownerUid===d.ownerUid,'permission-denied');
          return {state:row.version===d.version&&row.digest===d.digest?'current':'different'};
        }
        demand(d.version===row.version && d.revision===row.revision && d.digest===row.digest,'aborted');
        if(op==='status') return info(row,who);
        const n=Math.ceil(row.byteLength/CHUNK); demand(integer(d.index,0,n-1));
        const part=(await t.get(piece(ref(row.ownerUid,row.digest),d.index))).data()?.data;
        demand(part&&part.length===Math.min(CHUNK,row.byteLength-d.index*CHUNK),'data-loss');
        const day=new Date().toISOString().slice(0,10);
        const meter=user(who).collection('mallSharePrivate').doc('downloads');
        const previous=(await t.get(meter)).data();
        const bytes=(previous?.day===day?previous.bytes:0)+part.length;
        demand(bytes<=CAP,'resource-exhausted');
        t.set(meter,{day,bytes});return {data:part.toString('base64')};
      });
    }
    demand(['begin','put','publish','members'].includes(op));
    demand(integer(d.expectedRevision,0,2147483646));
    const digest=d.digest, size=d.byteLength;
    if(op!=='members') { demand(typeof digest==='string'&&HASH.test(digest)&&integer(size,45,MAX)); }
    if(op==='begin'||op==='publish') {
      demand(typeof d.label==='string'&&d.label.trim()===d.label&&d.label.length>0&&d.label.length<=80);
      audience(d.recipientUids,who);
    }
    if(op==='members') audience(d.recipientUids,who);
    async function writeGate(t) {
      await active(t,who);
      const row=(await t.get(rowRef)).data();
      demand(!row||row.ownerUid===who,'permission-denied');
      demand((row?.revision||0)===d.expectedRevision,'aborted');
      return row;
    }
    if(op==='begin') return db.runTransaction(async t=>{
      await writeGate(t);
      await Promise.all(audience(d.recipientUids,who).map(u=>active(t,u)));
      const a=ref(who,digest), old=(await t.get(a)).data();
      if(old) {demand(old.byteLength===size,'data-loss');return {ready:old.ready===true};}
      const meter=counter(who), used=(await t.get(meter)).data()||{};
      demand((used.bytes||0)+size<=CAP && (used.objects||0)<128,'resource-exhausted');
      t.set(meter,{...used,bytes:(used.bytes||0)+size,objects:(used.objects||0)+1});
      t.create(a,{byteLength:size,ready:false});return {ready:false};
    });
    if(op==='put') {
      demand(integer(d.index,0,Math.ceil(size/CHUNK)-1));
      const target=Math.min(CHUNK,size-d.index*CHUNK);
      demand(typeof d.data==='string'&&d.data.length===Math.ceil(target/3)*4);
      const buf=Buffer.from(d.data,'base64');demand(buf.length===target&&buf.toString('base64')===d.data);
      return db.runTransaction(async t=>{
        await writeGate(t);
        const a=ref(who,digest), meta=(await t.get(a)).data();
        demand(meta&&meta.byteLength===size,'failed-precondition');
        const p=piece(a,d.index), existing=(await t.get(p)).data();
        if(existing) demand(existing.data.equals(buf),'already-exists');
        else {demand(!meta.ready,'failed-precondition');t.create(p,{data:buf});}
        return {ok:true};
      });
    }
    if(op==='members') return db.runTransaction(async t=>{
      const before=await writeGate(t);demand(before,'not-found');
      const members=audience(d.recipientUids,who);
      await Promise.all(members.map(u=>active(t,u)));
      const after={...before,recipientUids:members,revision:before.revision+1};
      publishRow(t,rowRef,after);close(t,d.shareId);return info(after,who);
    });
    // Chunks are create-only; no open transaction spans a full 32 MiB package.
    // Check ownership BEFORE reading any artifacts and check permissions/revision
    // again atomically when making the new version visible.
    const a=ref(who,digest);
    const meta=await db.runTransaction(async t=>{
      await writeGate(t);const v=(await t.get(a)).data();demand(v&&v.byteLength===size,'failed-precondition');return v;
    });
    let source;
    if(meta.ready) source={sourceId:meta.sourceId,sourceRevision:meta.sourceRevision,summary:meta.summary||null};
    else {
      const sum=createHash('sha256'), headerChunks=[];
      for(let i=0;i<Math.ceil(size/CHUNK);i++) {
        const item=(await piece(a,i).get()).data()?.data;
        demand(item&&item.length===Math.min(CHUNK,size-i*CHUNK),'failed-precondition');sum.update(item);
        if(i*CHUNK<1024*1024+44)headerChunks.push(item);
      }
      demand(sum.digest('hex')===digest,'data-loss');source=readHeader(Buffer.concat(headerChunks),size);
    }
    return db.runTransaction(async t=>{
      const before=await writeGate(t);
      demand(hash(Buffer.from("PathGuide mall share v1|"+who+"|"+source.sourceId)).slice(0,32)===d.shareId);
      const members=audience(d.recipientUids,who);
      await Promise.all(members.map(u=>active(t,u)));
      const m=(await t.get(a)).data();demand(m&&m.byteLength===size,'failed-precondition');
      if(before) demand(source.sourceId===before.sourceId && source.sourceRevision>before.sourceRevision,'failed-precondition');
      if(!before) {
        const meter=counter(who), count=(await t.get(meter)).data()||{};
        demand((count.shares||0)<32,'resource-exhausted');t.set(meter,{...count,shares:(count.shares||0)+1});
      }
      const after={ownerUid:who,shareId:d.shareId,label:d.label,version:(before?.version||0)+1,revision:(before?.revision||0)+1,digest,byteLength:size,recipientUids:members,...source};
      t.set(a,{...m,...source,ready:true});publishRow(t,rowRef,after);close(t,d.shareId);return info(after,who);
    });
  }
  async function purge(uid) {
    demand(validUid(uid));demand((await guard(uid).get()).exists,'failed-precondition');
    for(const owner of [true,false]) {
      while(true) {
        const q=await shares.where(owner?'ownerUid':'recipientUids',owner?'==':'array-contains',uid).limit(32).get();
        if(q.empty)break;
        for(const s of q.docs) await db.runTransaction(async t=>{
          const row=(await t.get(s.ref)).data();if(!row)return;
          if(row.ownerUid===uid){ t.delete(s.ref); t.delete(signal(s.id)); close(t,s.id); }
          else if(row.recipientUids.includes(uid)){publishRow(t,s.ref,{...row,recipientUids:row.recipientUids.filter(u=>u!==uid),revision:row.revision+1});close(t,s.id);}
        });
      }
    }
    // Pending requests or designated invites can contain a deleted UID even
    // when that person never joined. Close them conservatively on deletion.
    for(const [field,cmp] of [['allowedUid','=='],['applicationUids','array-contains']]){
      for(;;){
        const batch=await invites.where(field,cmp,uid).limit(32).get();
        if(batch.empty)break;
        for(const item of batch.docs)await db.runTransaction(async t=>{
          const current=(await t.get(item.ref)).data();
          if(current&&(current.allowedUid===uid||current.applicationUids?.includes(uid)))t.delete(item.ref);
        });
      }
    }
    // Firestore does not remove subcollections when a parent document is deleted.
    await db.recursiveDelete(user(uid).collection('mallShareArtifacts'));
    await db.recursiveDelete(user(uid).collection('mallSharePrivate'));
  }
  return {handle,purge};
}
module.exports={makeService,ShareError,MAX,CHUNK,hash,readHeader};

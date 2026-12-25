'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const sharp=require('sharp');
const trial=require('../reading_trial');
const oldScene=require('../scene_trial');
const api=require('../reading_chat');
const provider=require('../reading_chat_provider');
const now=1000,id=n=>n.toString(16).padStart(32,'0');
const env={READING_CHAT_ENABLED:'true',READING_AI_ENABLED:'true',READING_AI_UID:'uid',
  READING_AI_TRIAL_ID:'reading-existing',READING_AI_MAX_REQUESTS:'20',READING_AI_BUDGET_MICRO_USD:'25000',
  READING_AI_EXPIRES_MS:'90000',QWEN_INPUT_USD_PER_MILLION:'0.2',QWEN_OUTPUT_USD_PER_MILLION:'1.6'};
const ledgerPath='reading_analysis_trials/reading-existing';
const oldEnv={SCENE_TRIAL_ID:env.READING_AI_TRIAL_ID,SCENE_TRIAL_UID:'uid',SCENE_TRIAL_MAX_REQUESTS:'20',
  SCENE_TRIAL_BUDGET_MICRO_USD:'25000',QWEN_INPUT_USD_PER_MILLION:'0.2',QWEN_OUTPUT_USD_PER_MILLION:'1.6'};
const cfg=trial.configure(oldEnv);
function existing() {
  return {fingerprint:cfg.fingerprint,count:1,spentMicroUsd:52,ids:[id(1)],inFlight:null,halted:false,
    reservedMicroUsd:0,maxRequests:20,budgetMicroUsd:25000,lastStatus:'complete',notBillingCap:true};
}
function dbFor(ledger=existing()) {
  const docs=new Map([['users/uid',{status:'active'}],[ledgerPath,structuredClone(ledger)]]);
  let serial=Promise.resolve();
  return {docs,doc:path=>path,runTransaction(fn) {
    const op=serial.then(async()=>{const writes=[];
      const value=await fn({get:async path=>({exists:docs.has(path),data:()=>structuredClone(docs.get(path))}),
        set:(path,value)=>writes.push([path,structuredClone(value)])});
      for (const [path,value] of writes) docs.set(path,value);
      return value;});serial=op.catch(()=>{});return op;
  }};
}
const request=(data={},n=2)=>({app:{appId:'test'},auth:{uid:'uid',token:{firebase:{sign_in_provider:'google.com'}}},
  data:{schemaVersion:1,requestId:id(n),expectedUid:'uid',consent:true,messages:[{role:'user',text:'what is this?'}],...data}});
const answer=(text='答覆',p=100,c=20)=>({usage:{prompt_tokens:p,completion_tokens:c,total_tokens:p+c},
  choices:[{finish_reason:'stop',message:{content:JSON.stringify({answer:text})}}]});
const json=(v,status=200)=>new Response(JSON.stringify(v),{status,headers:{'content-type':'application/json'}});
const settings=(db,overrides={})=>({db,env,key:()=> 'mock-only',now:()=>now,
  fetcher:async()=>assert.fail('unexpected provider request'),...overrides});
test('exact existing reading fingerprint and old balance preserved; native text-only and multi-turn user/assistant roles',async()=>{
  assert.equal(cfg.fingerprint,oldScene.configure(oldEnv).fingerprint);
  const db=dbFor(), history=[{role:'user',text:'first private text'},{role:'assistant',text:'first answer'},
    {role:'user',text:'follow-up private question'}];
  let calls=0;
  const result=await api.handle(request({messages:history}),settings(db,{fetcher:async(url,opts)=>{
    calls++; assert.equal(url,'https://ap-southeast-1.maas.qwencloudapi.com/compatible-mode/v1/chat/completions');
    assert.equal(opts.redirect,'error'); assert.equal(opts.headers.Authorization,'Bearer mock-only');
    const body=JSON.parse(opts.body);
    assert.equal(body.model,'qwen3-vl-plus'); assert.equal(body.stream,false); assert.equal(body.enable_thinking,false);
    assert.equal(body.max_tokens,4096);assert(!('tools' in body));
    assert.deepEqual(body.messages.slice(1),history.map(({role,text})=>({role,content:text})));
    assert.equal(db.docs.get(ledgerPath).reservedMicroUsd,8192);
    return json(answer());}}));
  assert.deepEqual(result,{requestId:id(2),answer:'答覆'});assert.equal(calls,1);
  const state=db.docs.get(ledgerPath); assert.equal(state.spentMicroUsd,104);assert.equal(state.count,2);
  assert.deepEqual(state.ids,[id(1),id(2)]);assert.equal(state.fingerprint,cfg.fingerprint);assert.equal(state.inFlight,null);
  assert.doesNotMatch(JSON.stringify([...db.docs]),/private text|first answer|private question|答覆|mock-only/);
});
test('optional image encoded after removing metadata and attached to current user turn only',async()=>{
  const db=dbFor(),image=await sharp({create:{width:64,height:48,channels:3,background:'#f0a020'}}).jpeg().toBuffer();
  const messages=[{role:'user',text:'第一個問題'},{role:'assistant',text:'第一個答覆'},{role:'user',text:'相中見到乜？'}];
  const r=await api.handle(request({messages,image:{mimeType:'image/jpeg',jpegBase64:image.toString('base64')}}),settings(db,{
    fetcher:async(_,opts)=>{
      const history=JSON.parse(opts.body).messages.slice(1);
      assert.deepEqual(history.slice(0,2),messages.slice(0,2).map(({role,text})=>({role,content:text})));
      assert.equal(history[2].role,'user');const parts=history[2].content;
      assert.equal(parts[1].text,messages[2].text);assert.equal(parts[0].type,'image_url');
      const bytes=Buffer.from(parts[0].image_url.url.split(',')[1],'base64');
      const metadata=await sharp(bytes).metadata();
      assert.equal(metadata.format,'jpeg');assert.equal(metadata.width,64);assert.equal(metadata.height,48);
      assert.equal(metadata.exif,undefined);return json(answer('可見內容'));
    }}));
  assert.equal(r.answer,'可見內容');
  assert.doesNotMatch(JSON.stringify([...db.docs]),/相中見到乜|可見內容|jpegBase64/);
});
test('App Check, Google auth, allowlist and user lifecycle deny before provider',async()=>{
  for (const [r,expected] of [
    [{...request(),app:null},'unauthenticated'],
    [{...request(),auth:null},'unauthenticated'],
    [{...request(),auth:{uid:'uid',token:{firebase:{sign_in_provider:'password'}}}},'unauthenticated'],
    [request({expectedUid:'wrong'}),'permission-denied'],
  ]) {const db=dbFor();await assert.rejects(api.handle(r,settings(db,{key:()=>assert.fail('key accessed')})),{code:expected});
    assert.deepEqual(db.docs.get(ledgerPath),existing());}
  for (const deleted of [true,false]) {const db=dbFor();if(deleted)db.docs.set('account_deletions/uid',{status:'pending'});
    else db.docs.set('users/uid',{status:'deleting'});
    await assert.rejects(api.handle(request(),settings(db)),{code:'permission-denied'});
    assert.deepEqual(db.docs.get(ledgerPath),existing());}
});
test('disabled chat, disabled reading, expiry, unknown provider and provider config overrides fail closed',async()=>{
  for(const override of [{READING_CHAT_ENABLED:'false'},{READING_AI_ENABLED:'false'},{READING_AI_EXPIRES_MS:'1000'},
    {READING_CHAT_PROVIDER:'deepseek-flash'},{READING_CHAT_MODEL:'unapproved'},{READING_CHAT_BASE_URL:'https://example.invalid'}]) {
    const db=dbFor();await assert.rejects(api.handle(request(),settings(db,{env:{...env,...override},key:()=>assert.fail('key accessed')})),{code:'failed-precondition'});
    assert.deepEqual(db.docs.get(ledgerPath),existing());
  }
  assert.throws(()=>provider.requireCapability({capabilities:{text:true,image:false}},true),{code:'failed-precondition'});
  assert.doesNotThrow(()=>provider.requireCapability({capabilities:{text:true,image:false}},false));
});
test('strict schema prohibits provider/key/client system roles, image types, control characters and excessive context',async()=>{
  const twelve=Array.from({length:13},(_,i)=>({role:i%2?'assistant':'user',text:'x'}));
  const tooManyBytes=Array.from({length:5},(_,i)=>({role:i%2?'assistant':'user',text:'測'.repeat(300)}));
  for(const data of [{consent:false},{schemaVersion:2},{requestId:'bad'},{model:'evil'},{key:'secret'},{baseUrl:'https://example.invalid'},
    {messages:[{role:'system',text:'x'}]},{messages:[{role:'user',text:'x'},{role:'assistant',text:'x'}]},
    {messages:[{role:'user',text:'x',foo:1}]},{messages:[{role:'user',text:'\0'}]},
    {messages:[{role:'user',text:'x'.repeat(1201)}]},{messages:twelve},{messages:tooManyBytes},
    {image:null},{image:{mimeType:'image/png',jpegBase64:'YQ=='}},{image:{mimeType:'image/jpeg',jpegBase64:'YQ=='}}]) {
    const db=dbFor();await assert.rejects(api.handle(request(data),settings(db,{key:()=>assert.fail('key accessed')})),{code:'invalid-argument'});
    assert.deepEqual(db.docs.get(ledgerPath),existing());
  }
  const longImage=await sharp({create:{width:1281,height:32,channels:3,background:'white'}}).jpeg().toBuffer();
  await assert.rejects(api.handle(request({image:{mimeType:'image/jpeg',jpegBase64:longImage.toString('base64')}}),settings(dbFor())),{code:'invalid-argument'});
});
test('existing ledger required; missing, changed fingerprint/id, insufficient reserve, count and in-flight cannot allocate/reset',async()=>{
  const missing=dbFor();missing.docs.delete(ledgerPath);
  await assert.rejects(api.handle(request(),settings(missing)),{code:'failed-precondition'});
  assert.equal(missing.docs.has(ledgerPath),false);
  for(const [changes,code] of [[{fingerprint:'different'},'failed-precondition'],[{spentMicroUsd:17000},'resource-exhausted'],
    [{count:20,ids:Array.from({length:20},(_,i)=>id(i+1))},'resource-exhausted'],[{inFlight:id(1)},'resource-exhausted'],
    [{halted:true,lastStatus:'usage-unknown'},'resource-exhausted']]) {
    const old={...existing(),...changes},db=dbFor(old);
    await assert.rejects(api.handle(request(),settings(db)),{code});
    assert.deepEqual(db.docs.get(ledgerPath),old);
  }
  const changedId=dbFor();
  await assert.rejects(api.handle(request(),settings(changedId,{env:{...env,READING_AI_TRIAL_ID:'new-unapproved'}})),{code:'failed-precondition'});
  assert.equal(changedId.docs.has('reading_analysis_trials/new-unapproved'),false);
});
test('duplicate request never charges again, even simultaneous calls and differing text',async()=>{
  const db=dbFor();let calls=0;
  const run=r=>api.handle(r,settings(db,{fetcher:async()=>{
    calls++;await new Promise(resolve=>setTimeout(resolve,10));return json(answer());}}));
  const out=await Promise.allSettled([run(request()),run(request({messages:[{role:'user',text:'different text'}]}))]);
  assert.equal(out.filter(x=>x.status==='fulfilled').length,1);
  assert.equal(out.filter(x=>x.status==='rejected')[0].reason.code,'resource-exhausted');
  assert.equal(calls,1);assert.equal(db.docs.get(ledgerPath).count,2);
  const snapshot=structuredClone(db.docs.get(ledgerPath));
  await assert.rejects(run(request()),{code:'resource-exhausted'});assert.equal(calls,1);
  assert.deepEqual(db.docs.get(ledgerPath),snapshot);
});
test('network failure or invalid usage conservatively charges once, halts allowance with no retry',async()=>{
  for(const fetcher of [async()=>{throw Error('offline');},async()=>json({...answer(),usage:null}),
    async()=>json(answer('too large usage',9000,20))]){
    const db=dbFor();let calls=0;
    await assert.rejects(api.handle(request(),settings(db,{fetcher:async(...args)=>{calls++;return fetcher(...args);}})),
      error=>['unavailable','data-loss'].includes(error.code));
    assert.equal(calls,1);
    const state=db.docs.get(ledgerPath);assert.equal(state.count,2);assert.equal(state.spentMicroUsd,52+8192);
    assert.equal(state.halted,true);assert.equal(state.lastStatus,'usage-unknown');
    await assert.rejects(api.handle(request({},3),settings(db)),{code:'resource-exhausted'});
  }
});
test('valid usage but malformed/untrusted reply is rejected and charged only known usage',async()=>{
  for(const payload of [
    {...answer(),choices:[{finish_reason:'stop',message:{content:'bad JSON'}}]},
    {...answer(),choices:[{finish_reason:'stop',message:{content:'{"answer":"ok"}',tool_calls:[{}]}}]},
    answer('x'.repeat(1201)),{...answer(),choices:[{finish_reason:'length',message:{content:'{"answer":"cut"}'}}]},
  ]){
    const db=dbFor();await assert.rejects(api.handle(request(),settings(db,{fetcher:async()=>json(payload)})),{code:'data-loss'});
    const state=db.docs.get(ledgerPath);assert.equal(state.spentMicroUsd,104);assert.equal(state.lastStatus,'rejected');
  }
});
test('cancellation before send does not allocate; cancellation racing with provider retains known cost and never returns answer',async()=>{
  const before=new AbortController();before.abort();const db=dbFor();
  await assert.rejects(api.handle(request(),settings(db,{signal:before.signal,key:()=>assert.fail('key accessed')})),{code:'cancelled'});
  assert.deepEqual(db.docs.get(ledgerPath),existing());
  const during=new AbortController();let calls=0;
  await assert.rejects(api.handle(request(),settings(db,{signal:during.signal,fetcher:async()=>{
    calls++;during.abort();return json(answer());}})),{code:'cancelled'});
  assert.equal(calls,1);assert.equal(db.docs.get(ledgerPath).count,2);assert.equal(db.docs.get(ledgerPath).spentMicroUsd,104);
});
test('account deletion after provider prevents response despite known charge',async()=>{
  const db=dbFor();await assert.rejects(api.handle(request(),settings(db,{fetcher:async()=>{
    db.docs.set('account_deletions/uid',{status:'pending'});return json(answer());}})),{code:'permission-denied'});
  assert.equal(db.docs.get(ledgerPath).count,2);assert.equal(db.docs.get(ledgerPath).spentMicroUsd,104);
});
test('isolated readingChat discovery exposes only callable, original secret and App Check; normal entry retains old functions',()=>{
  const {spawnSync}=require('node:child_process'),path=require('node:path');
  const script="const f=require('./'); const e=f.readingChat.__endpoint; console.log(JSON.stringify({names:Object.keys(f),secrets:e.secretEnvironmentVariables?.map(v=>v.key),region:e.region,callable:!!e.callableTrigger}));";
  const discover=flag=>{const r=spawnSync(process.execPath,['-e',script],{cwd:path.join(__dirname,'..'),
    env:{...process.env,READING_CHAT_DEPLOY_ONLY:flag,SCENE_DESCRIPTION_DEPLOY_ONLY:'false',
      FIREBASE_CONFIG:JSON.stringify({projectId:'demo-pathguide-chat',storageBucket:'demo-pathguide-chat.appspot.com'})},encoding:'utf8'});
    assert.equal(r.status,0,r.stderr);return JSON.parse(r.stdout.trim());};
  const isolated=discover('true');assert.deepEqual(isolated.names,['readingChat']);assert.deepEqual(isolated.secrets,['DASHSCOPE_API_KEY']);
  assert.deepEqual(isolated.region,['asia-east2']);assert(isolated.callable);
  const normal=discover('false');for(const name of ['describeScene','computeWalkingRoute','getPhotoConsent','setPhotoConsent','submitPhoto','deletePhotoAccountData','expirePhotoCandidates','removeLatePhotoObjects','listPhotoProgress','readingChat'])assert(normal.names.includes(name),name);
});

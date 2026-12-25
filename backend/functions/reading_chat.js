'use strict';
const providerApi=require('./reading_chat_provider');
// Exact isolated copy of authorized legacy scene_trial.js (reading variant)
// preserves the reading ledger fingerprint/output reservation and old menu
// settlement semantics. Existing scene module and endpoint are not changed.
const trial=require('./reading_trial');
const chatBudget=require('./reading_chat_budget');
const COLLECTION='reading_analysis_trials';
const MAX_MESSAGES=11, MAX_TEXT_CHARS=1200, MAX_TOTAL_BYTES=4000;
const OUTPUT_BOUND=trial.FULL_PHOTO_OUTPUT_BOUND;
class ReadingChatFailure extends Error {
  constructor(code) {super(code);this.code=code;}
}
const check=(ok,code='invalid-argument')=>{if(!ok)throw new ReadingChatFailure(code);};
function checkAbort(signal) {check(!signal?.aborted,'cancelled');}
function validateMessages(messages) {
  check(Array.isArray(messages)&&messages.length>=1&&messages.length<=MAX_MESSAGES&&messages.length%2===1);
  let bytes=0;
  const clean=messages.map((m,i)=>{
    check(m&&typeof m==='object'&&!Array.isArray(m)&&Object.keys(m).length===2&&
      Object.hasOwn(m,'role')&&Object.hasOwn(m,'text')&&m.role===(i%2===0?'user':'assistant')&&
      typeof m.text==='string'&&m.text.trim().length>0&&m.text.length<=MAX_TEXT_CHARS);
    // Keep ordinary line breaks but reject non-printing control characters.
    check(!/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u.test(m.text));
    bytes+=Buffer.byteLength(m.text);
    return {role:m.role,text:m.text};
  });
  check(bytes<=MAX_TOTAL_BYTES);
  return clean;
}
function validateAnswer(payload) {
  const choice=payload?.choices?.[0], message=choice?.message;
  check(!payload?.error&&Array.isArray(payload?.choices)&&payload.choices.length===1&&choice?.finish_reason==='stop'&&
    payload?.model==='deepseek-flash'&&message?.role==='assistant'&&message?.refusal==null&&message?.tool_calls==null&&
    message?.function_call==null&&message?.server_tool_calls==null&&message?.annotations==null&&
    message?.reasoning_content==null&&typeof message?.content==='string','data-loss');
  let answer;
  try {answer=JSON.parse(message.content);} catch (_) {check(false,'data-loss');}
  check(answer&&typeof answer==='object'&&!Array.isArray(answer)&&Object.keys(answer).length===1&&
    Object.hasOwn(answer,'answer')&&typeof answer.answer==='string'&&answer.answer.trim().length>0&&
    answer.answer.length<=MAX_TEXT_CHARS&&!/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u.test(answer.answer),'data-loss');
  return answer.answer;
}
async function requireActive(tx,db,uid) {
  const profile=await tx.get(db.doc('users/'+uid));
  const guard=await tx.get(db.doc('account_deletions/'+uid));
  check(profile.data()?.status==='active'&&!guard.exists,'permission-denied');
}
async function handle(request,{db,env,key,fetcher=fetch,signal,now=Date.now}) {
  const uid=request.auth?.uid,data=request.data;
  check(request.app?.appId&&typeof uid==='string'&&uid.length>0&&uid.length<=128&&!uid.includes('/')&&
    request.auth.token?.firebase?.sign_in_provider==='google.com','unauthenticated');
  check(env.READING_CHAT_ENABLED==='true'&&env.READING_AI_ENABLED==='true','failed-precondition');
  check(uid===env.READING_AI_UID&&uid===data?.expectedUid,'permission-denied');
  const fields=['schemaVersion','requestId','expectedUid','consent','messages'];
  check(data&&typeof data==='object'&&!Array.isArray(data)&&fields.every(k=>Object.hasOwn(data,k))&&
    Object.keys(data).every(k=>fields.includes(k)||k==='image')&&data.schemaVersion===1&&data.consent===true&&
    typeof data.requestId==='string'&&/^[a-f0-9]{32}$/.test(data.requestId));
  const messages=validateMessages(data.messages);
  const provider=providerApi.resolveProvider(env);
  const hasImage=Object.hasOwn(data,'image');
  providerApi.requireCapability(provider,hasImage);
  const config=trial.configure({
    SCENE_TRIAL_ID:env.READING_AI_TRIAL_ID,SCENE_TRIAL_UID:uid,
    SCENE_TRIAL_MAX_REQUESTS:env.READING_AI_MAX_REQUESTS,SCENE_TRIAL_BUDGET_MICRO_USD:env.READING_AI_BUDGET_MICRO_USD,
    QWEN_INPUT_USD_PER_MILLION:env.QWEN_INPUT_USD_PER_MILLION,QWEN_OUTPUT_USD_PER_MILLION:env.QWEN_OUTPUT_USD_PER_MILLION,
  });
  const expires=Number(env.READING_AI_EXPIRES_MS);
  check(Number.isSafeInteger(expires)&&now()<expires,'failed-precondition');
  checkAbort(signal);
  const image=hasImage?await providerApi.cleanImage(data.image):null;
  const token=key(); providerApi.validateKey(token);
  const ref=db.doc(COLLECTION+'/'+config.id),requestId=data.requestId;
  checkAbort(signal);
  await db.runTransaction(async tx=>{
    await requireActive(tx,db,uid);
    const old=(await tx.get(ref)).data();
    // Existing approved reading allowance only. Do not initialize a missing
    // ledger or reset budget/count/fingerprint in this new feature.
    check(old&&typeof old==='object','failed-precondition');
    check(now()<expires,'failed-precondition');
    checkAbort(signal);
    tx.set(ref,trial.allocate(old,requestId,config,now(),OUTPUT_BOUND));
  });
  let metrics,answer,complete=false;
  try {
    checkAbort(signal);
    const result=await providerApi.requestChat({provider,messages,image,maxTokens:OUTPUT_BOUND},{key:token,fetcher,signal});
    metrics=result.metrics;
    // No answer without trustworthy token accounting. Invalid or unknown
    // usage charges the reserve, halts further allowance, never retries.
    check(chatBudget.conservativeCharge(metrics.usage)!==null,'data-loss');
    // Non-thinking requested. If provider unexpectedly reasons, still settle its
    // reported billed tokens but do not surface any reasoning or answer.
    check(metrics.usage.reasoning_tokens===0,'data-loss');
    if(result.cancelled)throw new ReadingChatFailure(result.cancelled);
    checkAbort(signal);
    answer=validateAnswer(result.payload);
    complete=true;
  } finally {
    await chatBudget.settle(db,config,requestId,{usage:metrics?.usage,status:complete?'complete':'rejected'},COLLECTION);
  }
  await db.runTransaction(tx=>requireActive(tx,db,uid));
  checkAbort(signal);
  return {requestId,answer};
}
module.exports={handle,ReadingChatFailure,validateMessages,MAX_MESSAGES,MAX_TEXT_CHARS,MAX_TOTAL_BYTES};

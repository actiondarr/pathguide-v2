'use strict';
// Chat-only settlement against the exact original Qwen reading ledger schema.
// Keep legacy fingerprint, count, IDs, reservation, expiry and all stop/window
// semantics. The old analyzeMenu continues its original Qwen accounting.
// DeepSeek official peak cache-miss 0.30 USD/M input and 1.20 USD/M output.
// Deliberately do not discount off-peak or cache hits: this is a conservative
// shared local estimate, not the provider bill or a hard billing cap.
const trial=require('./reading_trial');
const RESERVE_MICRO_USD=8192; // original allocation for the 4096-token output bound
const MAX_CONSERVATIVE_MICRO_USD=Math.ceil((trial.INPUT_BOUND*3+trial.FULL_PHOTO_OUTPUT_BOUND*12)/10);
if (MAX_CONSERVATIVE_MICRO_USD>RESERVE_MICRO_USD) throw new Error('reading reserve insufficient');
function conservativeCharge(usage) {
  if (!usage||!['prompt_tokens','completion_tokens','total_tokens','prompt_cache_hit_tokens','prompt_cache_miss_tokens','reasoning_tokens']
    .every(k=>Number.isSafeInteger(usage[k])&&usage[k]>=0)||
    usage.prompt_tokens>trial.INPUT_BOUND||usage.completion_tokens>trial.FULL_PHOTO_OUTPUT_BOUND||
    usage.total_tokens!==usage.prompt_tokens+usage.completion_tokens||
    usage.prompt_tokens!==usage.prompt_cache_hit_tokens+usage.prompt_cache_miss_tokens||
    usage.reasoning_tokens>usage.completion_tokens) return null;
  return Math.ceil((usage.prompt_tokens*3+usage.completion_tokens*12)/10);
}
async function settle(db,config,requestId,result,collection) {
  const ref=db.doc(collection+'/'+config.id);
  await db.runTransaction(async tx=>{
    const old=(await tx.get(ref)).data();
    if (!old||old.fingerprint!==config.fingerprint||old.inFlight!==requestId||
      old.reservedMicroUsd!==RESERVE_MICRO_USD||!Array.isArray(old.ids)||
      old.ids.length!==old.count||!old.ids.includes(requestId)||
      !Number.isSafeInteger(old.spentMicroUsd)||old.spentMicroUsd<0||
      old.spentMicroUsd+RESERVE_MICRO_USD>config.budgetMicroUsd) {
      throw new trial.TrialFailure('failed-precondition');
    }
    const cost=conservativeCharge(result?.usage),known=cost!==null&&cost<=RESERVE_MICRO_USD;
    const charged=known?cost:RESERVE_MICRO_USD;
    tx.set(ref,{...old,inFlight:null,reservedMicroUsd:0,
      spentMicroUsd:old.spentMicroUsd+charged,
      halted:!!old.window||old.recovery?.status==='consumed'||!known||charged>RESERVE_MICRO_USD,
      ...(old.window?{window:{...old.window,status:!known?'halted':old.count>=old.window.maxCount?'consumed':old.window.status}}:{}),
      lastStatus:known?result.status:'usage-unknown',notBillingCap:true});
  });
}
module.exports={settle,conservativeCharge,RESERVE_MICRO_USD,MAX_CONSERVATIVE_MICRO_USD};

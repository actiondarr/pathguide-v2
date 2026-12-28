'use strict';
// Test-only stdio bridge. Never serves HTTP, reads credentials, or accepts a
// real project. Firebase Auth + App Check are SIMULATED. Firestore is real SDK.
const {createRequire}=require('node:module'),{randomBytes}=require('node:crypto');
if(!/^127\.0\.0\.1:\d+$/.test(process.env.FIRESTORE_EMULATOR_HOST||'')||
   !/^demo-[a-z0-9-]+$/.test(process.env.GCLOUD_PROJECT||''))throw Error('Local demo emulator required');
const f=require('../functions/mall_share_entry');
const {getFirestore}=createRequire(require.resolve('../functions'))('firebase-admin/firestore');
const db=getFirestore(),prefix='flow-'+randomBytes(5).toString('hex'),ids=[prefix+'-a',prefix+'-b',prefix+'-c'];
async function main(){
 await Promise.all(ids.map(uid=>db.doc('users/'+uid).set({status:'active'})));
 process.stdout.write(JSON.stringify({ids})+'\n');
 const lines=require('node:readline').createInterface({input:process.stdin,terminal:false});
 for await(const line of lines) {
   try {
    const data=JSON.parse(line);const uid=data.expectedUid;
    if(!ids.includes(uid))throw Error('Only this run’s synthetic identities');
    const value=await f.mallShare.run({data,auth:{uid,token:{firebase:{sign_in_provider:'google.com'}}},app:{appId:'synthetic'}});
    process.stdout.write(JSON.stringify({value})+'\n');
   } catch(e){process.stdout.write(JSON.stringify({error:e.code||'unavailable'})+'\n');}
 }
 await db.terminate();
}
main().catch(e=>{console.error(e.message);process.exitCode=1;});

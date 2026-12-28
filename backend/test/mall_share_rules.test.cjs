'use strict';
const {test,after}=require('node:test');
const {assertFails,initializeTestEnvironment}=require('@firebase/rules-unit-testing');
const {doc,getDocFromServer,setDoc}=require('firebase/firestore');
const {readFileSync}=require('node:fs'),{join}=require('node:path');
const host=process.env.FIRESTORE_EMULATOR_HOST, project=process.env.GCLOUD_PROJECT;
if(!/^127\.0\.0\.1:\d+$/.test(host||'')||!/^demo-[a-z0-9-]+$/.test(project||''))throw Error('Local demo emulator required');
let env;after(async()=>{if(env)await env.cleanup();});
test('cloud package data and grants are inaccessible through the client Firestore SDK, even to the owner',async()=>{
 env=await initializeTestEnvironment({projectId:project,firestore:{host:'127.0.0.1',port:Number(host.split(':')[1]),rules:readFileSync(join(__dirname,'../firestore.rules'),'utf8')}});
 for(const uid of ['owner','invited','other',null]){
   const client=(uid?env.authenticatedContext(uid,{firebase:{sign_in_provider:'google.com'}}):env.unauthenticatedContext()).firestore();
   for(const path of ['mallPublishedShares/test-share','mallShareInvites/test-share','users/owner/mallShareArtifacts/test-digest/parts/0']){
     const ref=doc(client,path);
     await assertFails(getDocFromServer(ref));
     await assertFails(setDoc(ref,{ignored:'test'}));
   }
 }
});

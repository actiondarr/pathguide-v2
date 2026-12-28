'use strict';
const {getApps,initializeApp}=require('firebase-admin/app');
const {getFirestore}=require('firebase-admin/firestore');
const {onCall,HttpsError}=require('firebase-functions/v2/https');
const {onDocumentCreated}=require('firebase-functions/v2/firestore');
const {makeService,ShareError}=require('./mall_share');
if(!getApps().length) initializeApp();
const service=makeService(getFirestore()),region='asia-east2';
exports.mallShare=onCall({region,enforceAppCheck:true,minInstances:0,maxInstances:2,concurrency:4,memory:'512MiB',timeoutSeconds:180},
  async request=>{
    try { return await service.handle(request); }
    catch(e) { throw new HttpsError(e instanceof ShareError?e.code:'unavailable','Mall sharing request could not be completed.'); }
  });
// Works for both old clients that delete the parent profile directly and the
// callable account deletion path. The tombstone denies access immediately.
exports.purgeMallShares=onDocumentCreated({region,document:'account_deletions/{uid}',retry:true,maxInstances:1,timeoutSeconds:540},
  e=>service.purge(e.params.uid));

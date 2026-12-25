'use strict';
const {onCall,HttpsError}=require('firebase-functions/v2/https');
const {defineSecret}=require('firebase-functions/params');
const {handle}=require('./reading_chat');
const allowedCodes=new Set(['invalid-argument','unauthenticated','permission-denied','failed-precondition',
  'resource-exhausted','data-loss','deadline-exceeded','cancelled','unavailable']);
exports.createReadingChatFunction=(db,options)=>{
  const secret=defineSecret('DASHSCOPE_API_KEY');
  return onCall({...options,region:'asia-east2',enforceAppCheck:true,timeoutSeconds:75,secrets:[secret]},async request=>{
    try {
      return await handle(request,{db,env:process.env,key:()=>secret.value()});
    } catch(error) {
      // Never expose provider response, key, user text, images or raw errors.
      const code=allowedCodes.has(error?.code)?error.code:'unavailable';
      throw new HttpsError(code,'智能閱讀 AI 對話未完成；沒有自動重試。取消後上游仍可能計費。');
    }
  });
};

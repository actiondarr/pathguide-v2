'use strict';
// Optional isolated discovery, so future explicit readingChat-only deployment
// doesn't load unrelated Qwen/Routes/scene secrets or touch existing callables.
const {initializeApp}=require('firebase-admin/app');
const {getFirestore}=require('firebase-admin/firestore');
initializeApp();
exports.readingChat=require('./reading_chat_function').createReadingChatFunction(getFirestore(),{
  region:'asia-east2',enforceAppCheck:true,maxInstances:2,concurrency:4,memory:'512MiB',timeoutSeconds:75,
});

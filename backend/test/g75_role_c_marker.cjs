'use strict';
// Real client listener, synthetic authenticated test identity, loopback only.
// The only watched document contains a version + revision, not route data.
const { initializeTestEnvironment } = require('@firebase/rules-unit-testing');
const { doc, onSnapshot } = require('firebase/firestore');

async function run() {
  const host = process.env.FIRESTORE_EMULATOR_HOST || '';
  const projectId = process.env.GCLOUD_PROJECT || '';
  const [uid, shareId] = process.argv.slice(2);
  if (!/^127\.0\.0\.1:\d+$/.test(host) || !/^demo-[a-z0-9-]+$/.test(projectId) ||
      !/^flow-[0-9a-f]{10}-[abc]$/.test(uid || '') || !/^[a-f0-9]{32}$/.test(shareId || '')) {
    throw Error('Role C requires the local demo emulator and synthetic bridge identities');
  }
  const env = await initializeTestEnvironment({ projectId, firestore: { host: '127.0.0.1', port: Number(host.split(':')[1]) } });
  const db = env.authenticatedContext(uid, { firebase: { sign_in_provider: 'google.com' } }).firestore();
  const emit = row => process.stdout.write(JSON.stringify(row) + '\n');
  let seenServer = false;
  const stop = onSnapshot(doc(db, 'mallShareSignals', shareId), { includeMetadataChanges: true }, snapshot => {
    if (snapshot.metadata.hasPendingWrites || snapshot.metadata.fromCache) {
      if (seenServer) emit({ state: 'unverified' });
      return;
    }
    seenServer = true;
    const value = snapshot.data();
    if (!value || !Number.isInteger(value.version) || !Number.isInteger(value.revision) || value.revision < 1) {
      emit({ state: 'unverified' }); return;
    }
    emit({ state: 'marker', version: value.version, revision: value.revision });
  }, error => emit({ state: error.code === 'permission-denied' ? 'denied' : 'unverified' }));
  process.stdin.resume();
  process.stdin.on('end', async () => { stop(); await env.cleanup(); });
}
run().catch(() => { process.stderr.write('Local role C marker unavailable\n'); process.exitCode = 1; });

// Run with STORE_APK_FIXTURE set to a signed Store Picking release APK.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import '../web/store_apk_release.js';

const origin = 'https://example.supabase.co';
const destination = 'https://example.storage.supabase.co/storage/v1/upload/resumable';
const path = 'com.alainpharmacy.mobile_order_picking/17/test.apk';

test('reads a verified release and rejects altered signed content', {
  skip: !process.env.STORE_APK_FIXTURE,
}, async () => {
  const apk = new Uint8Array(await readFile(process.env.STORE_APK_FIXTURE));
  const inspected = JSON.parse(await storeApkRelease.inspect(apk));
  assert.equal(inspected.ok, true);
  const meta = JSON.parse(inspected.value);
  assert.deepEqual(meta.abis, ['arm64-v8a','armeabi-v7a','x86_64']);
  assert.equal(meta.apk_file_size, apk.length);
  apk[100] ^= 1;
  assert.deepEqual(JSON.parse(await storeApkRelease.inspect(apk)), {
    ok: false, message: 'The signed APK content has been changed.',
  });
});

test('retries an interrupted TUS upload from the last committed offset', async () => {
  const storage = new Map();
  globalThis.sessionStorage = {
    getItem: key => storage.get(key) ?? null,
    setItem: (key, value) => storage.set(key, value),
    removeItem: key => storage.delete(key),
  };
  const bytes = new Uint8Array(6 * 1024 * 1024 + 16);
  const config = JSON.stringify({origin, path, token: 'test-token', key: 'test-key'});
  let received = 0;
  let starts = 0;
  let failLast = true;
  const notices = [];
  const original = globalThis.fetch;
  globalThis.fetch = async (url, request) => {
    assert.ok(url === destination || url === destination + '/test');
    switch (request.method) {
      case 'POST':
        starts++;
        assert.equal(request.headers['x-upsert'], 'false');
        return new Response(null, {status: 201, headers: {Location: destination + '/test'}});
      case 'HEAD':
        return new Response(null, {headers: {'Upload-Offset': received, 'Upload-Length': bytes.length}});
      case 'PATCH':
        assert.equal(Number(request.headers['Upload-Offset']), received);
        if (received && failLast) {
          failLast = false;
          return new Response(null, {status: 503});
        }
        received += request.body.length;
        return new Response(null, {status: 204, headers: {'Upload-Offset': received}});
      default:
        throw new Error('Unexpected request');
    }
  };
  try {
    const progress = offset => notices.push(offset);
    assert.equal(JSON.parse(await storeApkRelease.upload(bytes, config, progress)).ok, false);
    assert.equal(storage.size, 1);
    assert.equal(JSON.parse(await storeApkRelease.upload(bytes, config, progress)).ok, true);
    assert.deepEqual(notices, [0, 6 * 1024 * 1024, 6 * 1024 * 1024, bytes.length]);
    assert.equal(starts, 1);
    assert.equal(storage.size, 0);
  } finally {
    globalThis.fetch = original;
    delete globalThis.sessionStorage;
  }
});

test('checks exact signed download origin, path, size and digest', async () => {
  const bytes = new TextEncoder().encode('APK test content');
  const digest = Buffer.from(await crypto.subtle.digest('SHA-256', bytes)).toString('hex');
  const config = JSON.stringify({origin, path, digest, size: bytes.length});
  const exact = origin + '/storage/v1/object/sign/app-updates/' + path + '?token=test';
  const original = globalThis.fetch;
  let reads = 0;
  globalThis.fetch = async url => {
    assert.equal(url.href, exact);
    reads++;
    return new Response(bytes);
  };
  try {
    assert.equal(JSON.parse(await storeApkRelease.verifyStored(config, exact.replace(origin,'https://wrong.example'))).ok,false);
    assert.equal(reads, 0);
    assert.equal(JSON.parse(await storeApkRelease.verifyStored(config, exact)).ok,true);
    bytes[0] ^= 1;
    assert.equal(JSON.parse(await storeApkRelease.verifyStored(config, exact)).ok,false);
  } finally {
    globalThis.fetch = original;
  }
});

test('drop zone accepts one APK and rejects wrong, multiple, empty and disabled drops', async () => {
  function zone(enabled) {
    const ownerDocument = new EventTarget();
    const element = {style: {}, ownerDocument, setAttribute() {},
      getBoundingClientRect: () => ({left: 10, top: 20, width: 720, height: 250, right: 730, bottom: 270})};
    const delivered = [];
    const binding = storeApkRelease.bindDropZone(element, enabled, (...args) => delivered.push(args));
    return {
      binding, delivered,
      dispatch: async (type, files, x = 40, y = 50, intercepted = true) => {
        const dataTransfer = {files, types: ['Files'], dropEffect: 'none'};
        const evt = Object.assign(new Event(type, {cancelable: true}), {clientX: x, clientY: y, dataTransfer});
        ownerDocument.dispatchEvent(evt);
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(evt.defaultPrevented, intercepted);
        return dataTransfer;
      },
    };
  }
  const apk = new File([new Uint8Array([1, 2, 3])], 'Store-Picking.APK');
  const txt = new File(['text'], 'readme.txt');
  const active = zone(true);
  assert.equal((await active.dispatch('dragover', [apk])).dropEffect, 'copy');
  await active.dispatch('drop', [txt]);
  await active.dispatch('drop', [apk, txt]);
  await active.dispatch('drop', [new File([], 'empty.apk')]);
  await active.dispatch('drop', [apk]);
  assert.deepEqual(active.delivered, [
    ['', null, 'Drop a signed .apk file.'],
    ['', null, 'Drop one APK file at a time.'],
    ['', null, 'Choose an APK under 200 MB.'],
    ['Store-Picking.APK', new Uint8Array([1, 2, 3]), null],
  ]);
  for (const [x, y] of [[11, 21], [370, 240], [729, 269]]) {
    await active.dispatch('drop', [apk], x, y);
  }
  assert.equal(active.delivered.length, 7);
  await active.dispatch('drop', [apk], 731, 21, false);
  let complete;
  await active.dispatch('drop', [{name: 'slow.apk', size: 3, arrayBuffer: () => new Promise(resolve => {complete = resolve;})}]);
  active.binding.setEnabled(false);
  active.binding.setEnabled(true);
  complete(new ArrayBuffer(3));
  await new Promise(resolve => setImmediate(resolve));
  active.binding.dispose();
  await active.dispatch('drop', [apk], 40, 50, false);
  assert.equal(active.delivered.length, 7);
  const disabled = zone(false);
  assert.equal((await disabled.dispatch('dragover', [apk])).dropEffect, 'none');
  await disabled.dispatch('drop', [apk]);
  assert.deepEqual(disabled.delivered, []);
});


test('application enrollment reads identity and updates enforce the selected app pins', {
  skip: !process.env.STORE_APK_FIXTURE,
}, async () => {
  const apk = new Uint8Array(await readFile(process.env.STORE_APK_FIXTURE));
  const enrollment = JSON.parse(await storeApkRelease.inspect(apk, 'null'));
  assert.equal(enrollment.ok, true);
  const metadata = JSON.parse(enrollment.value);
  assert.equal(metadata.application_id, 'com.alainpharmacy.mobile_order_picking');
  const expected = {application_id: metadata.application_id, signer_sha256: metadata.signer_sha256, signing_key_sha256: metadata.signing_key_sha256};
  assert.equal(JSON.parse(await storeApkRelease.inspect(apk, JSON.stringify(expected))).ok, true);
  assert.equal(JSON.parse(await storeApkRelease.inspect(apk, JSON.stringify({...expected, application_id: 'com.example.second'}))).message, 'This APK is for a different application.');
  assert.equal(JSON.parse(await storeApkRelease.inspect(apk, JSON.stringify({...expected, signer_sha256: '0'.repeat(64)}))).message, 'This APK uses a different signing certificate.');
  assert.equal(JSON.parse(await storeApkRelease.inspect(apk, JSON.stringify({...expected, signing_key_sha256: '0'.repeat(64)}))).message, 'This APK uses a different signing key.');
});

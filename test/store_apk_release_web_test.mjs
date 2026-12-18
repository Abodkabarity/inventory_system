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

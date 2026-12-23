/* Store Picking APK inspection and resumable upload for the authorized web dashboard. */
(() => {
  'use strict';
  const packageId = 'com.alainpharmacy.mobile_order_picking';
  const signer = '5b5d2a41735d4b4f8a59c704f9b2778a9ac45028d70a328a3e8c44f6e77a735d';
  const signingKey = '1d518b96623f15245bf615b0f288ce4b516b016a5122db4868b629413eb856d2';
  const megabyte = 1024 * 1024;
  const abis = ['arm64-v8a', 'armeabi-v7a', 'x86', 'x86_64'];
  const sha = async bytes => new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  const hex = bytes => Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  const decoder = new TextDecoder();
  const wideDecoder = new TextDecoder('utf-16le');
  function check(valid, message = 'Invalid or unsupported APK.') {
    if (!valid) throw new Error(message);
  }
  function reader(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
    return {
      u16: offset => view.getUint16(offset, true),
      u32: offset => view.getUint32(offset, true),
      u64: offset => Number(view.getBigUint64(offset, true)),
    };
  }
  function packed(bytes) {
    const {u32} = reader(bytes);
    let offset = 0;
    return {
      next() {
        const size = u32(offset);
        offset += 4;
        check(size <= bytes.length - offset);
        const value = bytes.subarray(offset, offset + size);
        offset += size;
        return value;
      },
      done: () => offset === bytes.length,
    };
  }
  async function verifySignature(bytes, eocd, central, expected) {
    const {u32, u64} = reader(bytes);
    check(decoder.decode(bytes.subarray(central - 16, central)) === 'APK Sig Block 42',
      'Select a signed Android APK.');
    const length = u64(central - 24);
    const block = central - length - 8;
    check(block >= 0 && length >= 24 && u64(block) === length);
    let value;
    for (let i = block + 8; i < central - 24;) {
      const size = u64(i);
      check(size >= 4 && size <= central - 24 - i - 8);
      const id = u32(i + 8);
      check(id !== 0xf05368c0 && id !== 0x1b93ad61, 'Select a standard Android release APK.');
      if (id === 0x7109871a) {
        check(!value);
        value = bytes.subarray(i + 12, i + 8 + size);
      }
      i += 8 + size;
    }
    check(value, 'APK signature is missing.');
    const scheme = packed(value);
    const signers = packed(scheme.next());
    const record = packed(signers.next());
    check(scheme.done() && signers.done());
    const signed = record.next();
    const signatures = packed(record.next());
    const keyBytes = record.next();
    const actualKey = hex(await sha(keyBytes));
    check(record.done() && (!expected || actualKey === expected.signing_key_sha256), 'This APK uses a different signing key.');
    const signature = signatures.next();
    check(signatures.done() && reader(signature).u32(0) === 0x103);
    const key = await crypto.subtle.importKey('spki', keyBytes,
      {name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256'}, false, ['verify']);
    const rawSignature = packed(signature.subarray(4));
    const signatureBytes = rawSignature.next();
    check(rawSignature.done() &&
      await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, signatureBytes, signed),
      'The APK signature did not pass verification.');
    const signedReader = packed(signed);
    const digests = packed(signedReader.next());
    const certificates = packed(signedReader.next());
    signedReader.next();
    // Build Tools 36 appends an empty v2 compatibility field.
    if (!signedReader.done()) check(signedReader.next().length === 0);
    check(signedReader.done());
    const cert = certificates.next();
    const actualSigner = hex(await sha(cert));
    check(certificates.done() && (!expected || actualSigner === expected.signer_sha256),
      'This APK uses a different signing certificate.');
    const digestRecord = digests.next();
    check(digests.done() && reader(digestRecord).u32(0) === 0x103);
    const digestReader = packed(digestRecord.subarray(4));
    const expectedDigest = digestReader.next();
    check(digestReader.done() && expectedDigest.length === 32);
    const tail = bytes.slice(eocd);
    new DataView(tail.buffer).setUint32(16, block, true);
    const sections = [bytes.subarray(0, block), bytes.subarray(central, eocd), tail];
    const chunks = sections.reduce((total, part) => total + Math.ceil(part.length / megabyte), 0);
    const all = new Uint8Array(5 + 32 * chunks);
    all[0] = 0x5a;
    new DataView(all.buffer).setUint32(1, chunks, true);
    const frame = new Uint8Array(5 + megabyte);
    frame[0] = 0xa5;
    const header = new DataView(frame.buffer);
    let offset = 5;
    for (const section of sections) {
      for (let start = 0; start < section.length; start += megabyte) {
        const part = section.subarray(start, start + megabyte);
        header.setUint32(1, part.length, true);
        frame.set(part, 5);
        all.set(await sha(frame.subarray(0, 5 + part.length)), offset);
        offset += 32;
      }
    }
    check(hex(await sha(all)) === hex(expectedDigest), 'The signed APK content has been changed.');
    return {signer_sha256: actualSigner, signing_key_sha256: actualKey};
  }
  function manifestMetadata(bytes, expected) {
    const {u16, u32} = reader(bytes);
    check(u16(0) === 3 && u32(4) === bytes.length, 'Invalid Android manifest.');
    let strings;
    const tags = {};
    for (let i = u16(2); i < bytes.length;) {
      const type = u16(i), head = u16(i + 2), size = u32(i + 4);
      check(head >= 8 && head <= size && size <= bytes.length - i, 'Invalid Android manifest.');
      if (type === 1) {
        const count = u32(i + 8), utf8 = (u32(i + 16) & 256) !== 0;
        check(count <= 80000 && head + count * 4 <= size);
        strings = Array.from({length: count}, (_, index) => {
          let pos = i + u32(i + 20) + u32(i + head + index * 4);
          if (utf8) {
            pos += (bytes[pos] & 128) ? 2 : 1;
            let length = bytes[pos++];
            if (length & 128) length = ((length & 127) << 8) | bytes[pos++];
            check(pos + length <= i + size);
            return decoder.decode(bytes.subarray(pos, pos + length));
          }
          let length = u16(pos);
          pos += 2;
          if (length & 32768) { length = ((length & 32767) << 16) | u16(pos); pos += 2; }
          check(pos + length * 2 <= i + size);
          return wideDecoder.decode(bytes.subarray(pos, pos + length * 2));
        });
      }
      if (type === 0x0102 && strings) {
        const ext = i + head;
        const name = strings[u32(ext + 4)];
        if (['manifest', 'uses-sdk', 'application'].includes(name)) {
          check(!tags[name], 'Invalid Android manifest.');
          const stride = u16(ext + 10), count = u16(ext + 12);
          const start = ext + u16(ext + 8);
          check(stride >= 20 && start + stride * count <= i + size);
          const values = new Map();
          for (let pos = start; pos < start + count * stride; pos += stride) {
            const raw = u32(pos + 8), data = u32(pos + 16), kind = bytes[pos + 15];
            values.set(strings[u32(pos + 4)], raw !== 0xffffffff ? strings[raw] :
              kind === 3 ? strings[data] : data);
          }
          tags[name] = values;
        }
      }
      i += size;
    }
    const manifest = tags.manifest, sdk = tags['uses-sdk'], app = tags.application;
    const application_id = manifest?.get('package');
    check(typeof application_id === 'string' && /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$/.test(application_id), 'Invalid application ID.');
    check(!expected || application_id === expected.application_id, 'This APK is for a different application.');
    check(app && !manifest.has('split') && !manifest.get('versionCodeMajor') &&
      ![true, 1, 0xffffffff, 'true'].includes(app.get('debuggable')), 'Use a standalone release APK.');
    const version_code = Number(manifest.get('versionCode'));
    const version_name = manifest.get('versionName');
    const min_sdk = Number(sdk?.get('minSdkVersion'));
    const max_sdk = sdk?.has('maxSdkVersion') ? Number(sdk.get('maxSdkVersion')) : null;
    check(Number.isInteger(version_code) && version_code > 0 && version_code <= 2100000000 &&
      typeof version_name === 'string' && version_name.trim().length > 0 && version_name.length <= 80 &&
      Number.isInteger(min_sdk) && min_sdk >= 24 && (max_sdk === null || Number.isInteger(max_sdk) && max_sdk >= min_sdk),
      'Invalid Android version or SDK metadata.');
    return {application_id, version_code, version_name, min_sdk, max_sdk};
  }
  async function inspect(bytes, raw) {
    const expected = raw === undefined ? {application_id: packageId, signer_sha256: signer, signing_key_sha256: signingKey} : JSON.parse(raw);
    check(bytes.length >= 22 && bytes.length <= 200 * megabyte, 'Choose an APK under 200 MB.');
    const {u16, u32} = reader(bytes);
    let eocd = bytes.length - 22;
    const lower = Math.max(0, eocd - 65535);
    while (eocd >= lower && (u32(eocd) !== 0x06054b50 || eocd + 22 + u16(eocd + 20) !== bytes.length)) eocd--;
    check(eocd >= lower && u32(eocd + 4) === 0 && u16(eocd + 8) === u16(eocd + 10));
    const central = u32(eocd + 16);
    check(central >= 32 && central + u32(eocd + 12) === eocd);
    const identity = await verifySignature(bytes, eocd, central, expected);
    let i = central;
    const entries = new Map();
    for (let row = 0; row < u16(eocd + 10); row++) {
      check(i + 46 <= eocd && u32(i) === 0x02014b50);
      const nameLength = u16(i + 28);
      const name = decoder.decode(bytes.subarray(i + 46, i + 46 + nameLength));
      check(!entries.has(name));
      entries.set(name, i);
      i += 46 + nameLength + u16(i + 30) + u16(i + 32);
    }
    check(i === eocd && entries.has('AndroidManifest.xml'));
    const entry = entries.get('AndroidManifest.xml');
    const local = u32(entry + 42);
    check(local + 30 < central && u32(local) === 0x04034b50);
    const start = local + 30 + u16(local + 26) + u16(local + 28);
    const size = u32(entry + 24), end = start + u32(entry + 20);
    const method = u16(entry + 10);
    check(end <= central && size <= megabyte && (method === 0 || method === 8));
    let manifest = bytes.subarray(start, end);
    if (method === 8) {
      const stream = new Blob([manifest]).stream().pipeThrough(new DecompressionStream('deflate-raw'));
      manifest = new Uint8Array(await new Response(stream).arrayBuffer());
    }
    check(manifest.length === size);
    const supported = abis.filter(abi => entries.has('lib/' + abi + '/libapp.so') &&
      entries.has('lib/' + abi + '/libflutter.so'));
    check(supported.length > 0 && Array.from(entries.keys()).every(name =>
      !/^lib\/[^/]+\/[^/]+\.so$/.test(name) || supported.includes(name.split('/')[1])),
      'No supported Flutter Android build was found.');
    return JSON.stringify({...manifestMetadata(manifest, expected), ...identity, apk_file_size: bytes.length,
      apk_sha256: hex(await sha(bytes)), abis: supported.sort()});
  }

  function endpoint(base) {
    const origin = new URL(base);
    check(origin.origin === base && origin.protocol === 'https:' && origin.hostname.endsWith('.supabase.co'));
    return 'https://' + origin.hostname.replace(/\.supabase\.co$/, '.storage.supabase.co') +
      '/storage/v1/upload/resumable';
  }
  async function upload(bytes, raw, report) {
    const config = JSON.parse(raw);
    const destination = endpoint(config.origin);
    const headers = {'Authorization': 'Bearer ' + config.token, apikey: config.key, 'Tus-Resumable': '1.0.0'};
    const resumeKey = 'store-picking-upload:' + config.origin + ':' + config.path;
    const options = () => ({redirect: 'error', credentials: 'omit', cache: 'no-store',
      signal: AbortSignal.timeout(90000)});
    let address = sessionStorage.getItem(resumeKey), offset = 0;
    const valid = value => {
      const url = new URL(value, destination), base = new URL(destination);
      check(url.origin === base.origin && url.pathname.startsWith(base.pathname + '/') &&
        !url.username && !url.password && !url.hash, 'Storage returned an invalid upload address.');
      return url.href;
    };
    if (address) {
      address = valid(address);
      const reply = await fetch(address, {...options(), method: 'HEAD', headers});
      if ([404, 410].includes(reply.status)) {
        sessionStorage.removeItem(resumeKey);
        address = null;
      } else {
        check(reply.ok && Number(reply.headers.get('Upload-Length')) === bytes.length,
          'Unable to resume the upload. Sign in and try again.');
        offset = Number(reply.headers.get('Upload-Offset'));
        check(Number.isSafeInteger(offset) && offset >= 0 && offset <= bytes.length);
      }
    }
    if (!address) {
      const metadata = {bucketName: 'app-updates', objectName: config.path,
        contentType: 'application/vnd.android.package-archive', cacheControl: '3600'};
      const encoded = Object.entries(metadata).map(([key, value]) => key + ' ' + btoa(value)).join(',');
      const reply = await fetch(destination, {...options(), method: 'POST', headers: {...headers,
        'Upload-Length': String(bytes.length), 'Upload-Metadata': encoded, 'x-upsert': 'false'}});
      check(reply.ok && reply.headers.get('Location'), 'Unable to start the APK upload (' + reply.status + ').');
      address = valid(reply.headers.get('Location'));
      sessionStorage.setItem(resumeKey, address);
    }
    report(offset);
    while (offset < bytes.length) {
      const next = Math.min(offset + 6 * megabyte, bytes.length);
      const reply = await fetch(address, {...options(), method: 'PATCH', headers: {...headers,
        'Content-Type': 'application/offset+octet-stream', 'Upload-Offset': String(offset)},
        body: bytes.subarray(offset, next)});
      check(reply.ok && Number(reply.headers.get('Upload-Offset')) === next,
        'Upload interrupted. Choose the same APK and retry.');
      offset = next;
      report(offset);
    }
    sessionStorage.removeItem(resumeKey);
  }
  async function verifyStored(raw, signedUrl) {
    const config = JSON.parse(raw), url = new URL(signedUrl);
    check(url.origin === config.origin && url.protocol === 'https:' && !url.username && !url.password &&
      !url.hash && url.pathname === '/storage/v1/object/sign/app-updates/' + config.path &&
      url.searchParams.has('token'), 'Invalid Storage verification address.');
    const reply = await fetch(url, {redirect: 'error', credentials: 'omit', cache: 'no-store',
      signal: AbortSignal.timeout(120000)});
    check(reply.ok, 'The uploaded APK could not be read back.');
    const data = new Uint8Array(await reply.arrayBuffer());
    check(data.length === config.size && hex(await sha(data)) === config.digest,
      'The uploaded APK does not match the verified local file.');
  }
  function bindDropZone(element, enabled, deliver) {
    const style = element.style;
    // The transparent platform view marks the full Flutter panel bounds. Native
    // drag events are delegated from the document so Flutter text/buttons remain
    // normal pointer targets, including the Browse files button.
    Object.assign(style, {
      width: '100%', height: '100%', boxSizing: 'border-box',
      pointerEvents: 'none', borderRadius: '14px', backgroundColor: 'transparent',
      transition: 'background-color 150ms, box-shadow 150ms',
    });
    element.textContent = '';
    element.setAttribute('aria-hidden', 'true');
    const target = element.ownerDocument || element;
    let available = Boolean(enabled), reading = false, disposed = false, generation = 0;
    const highlight = active => {
      style.backgroundColor = active ? 'rgba(0,159,208,.10)' : 'transparent';
      style.boxShadow = active ? 'inset 0 0 0 2px #009fd0' : 'none';
    };
    const inside = event => {
      if (disposed || element.isConnected === false) return false;
      const bounds = element.getBoundingClientRect();
      return bounds.width > 0 && bounds.height > 0 &&
        Number.isFinite(event.clientX) && Number.isFinite(event.clientY) &&
        event.clientX >= bounds.left && event.clientX < bounds.right &&
        event.clientY >= bounds.top && event.clientY < bounds.bottom;
    };
    const fileDrag = event => event.dataTransfer &&
      (Array.from(event.dataTransfer.types || []).includes('Files') ||
        (event.type === 'drop' && event.dataTransfer.files?.length));
    const over = event => {
      if (!fileDrag(event)) return;
      const hit = inside(event);
      highlight(hit && available && !reading);
      if (!hit) return;
      event.preventDefault();
      event.dataTransfer.dropEffect = available && !reading ? 'copy' : 'none';
    };
    const leave = event => { if (!inside(event)) highlight(false); };
    const drop = async event => {
      if (!fileDrag(event) || !inside(event)) return;
      event.preventDefault();
      event.stopPropagation();
      highlight(false);
      if (!available || reading) return;
      const files = event.dataTransfer.files;
      if (!files || files.length !== 1) {
        deliver('', null, 'Drop one APK file at a time.');
        return;
      }
      const file = files[0];
      if (!file.name.toLowerCase().endsWith('.apk')) {
        deliver('', null, 'Drop a signed .apk file.');
        return;
      }
      if (!file.size || file.size > 200 * megabyte) {
        deliver('', null, 'Choose an APK under 200 MB.');
        return;
      }
      reading = true;
      const ownGeneration = generation;
      let bytes, error;
      try { bytes = new Uint8Array(await file.arrayBuffer()); }
      catch (_) { error = 'Could not read the APK. Try again.'; }
      finally { reading = false; }
      if (disposed || !available || generation !== ownGeneration) return;
      if (error) deliver('', null, error);
      else deliver(file.name, bytes, null);
    };
    const reset = () => highlight(false);
    for (const [name, handler] of [['dragover', over], ['dragleave', leave],
      ['drop', drop], ['dragend', reset]]) target.addEventListener(name, handler, true);
    return {
      setEnabled(value) {
        if (available !== Boolean(value)) generation++;
        available = Boolean(value);
        if (!available) highlight(false);
      },
      dispose() {
        if (disposed) return;
        disposed = true; generation++; highlight(false);
        for (const [name, handler] of [['dragover', over], ['dragleave', leave],
          ['drop', drop], ['dragend', reset]]) target.removeEventListener(name, handler, true);
      },
    };
  }
  const safe = fn => async (...args) => {
    try { return JSON.stringify({ok: true, value: await fn(...args)}); }
    catch (error) {
      const message = error.constructor === Error ? error.message : 'Unable to verify or transfer the APK. Try again.';
      return JSON.stringify({ok: false, message});
    }
  };
  globalThis.storeApkRelease = {inspect: safe(inspect), upload: safe(upload), verifyStored: safe(verifyStored), bindDropZone};
})();

/* Local Transfer Excel destinations. No network or business-data storage. */
(() => {
  'use strict';
  const scope = globalThis;
  const supported = scope.isSecureContext === true &&
    typeof scope.showDirectoryPicker === 'function' && !!scope.indexedDB;
  let root = null, initialized = false, locked = false, nextTicket = 0;
  const tickets = new Map();
  const failure = (code, message) => Object.assign(new Error(message), { code });
  const segment = (value, fallback) => {
    let text = String(value || '').replace(/[<>:"/\\|?*\x00-\x1f]/g, '_')
      .replace(/[ .]+$/g, '').trim();
    if (!text || text === '.' || text === '..') text = fallback;
    if (/^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)/i.test(text)) text = '_' + text;
    return Array.from(text).slice(0, 150).join('');
  };
  function preference(write, value) {
    return new Promise((resolve, reject) => {
      const request = scope.indexedDB.open('store-picking-export-folders-v1', 1);
      request.onupgradeneeded = () => request.result.createObjectStore('preferences');
      request.onerror = () => reject(failure('storage', 'Could not remember the export folder. Check browser storage settings and try again.'));
      request.onblocked = () => reject(failure('storage', 'Close other old app tabs and try choosing the folder again.'));
      request.onsuccess = () => {
        const db = request.result;
        let transaction, store, operation;
        try {
          transaction = db.transaction('preferences', write ? 'readwrite' : 'readonly');
          store = transaction.objectStore('preferences');
          operation = write ? store.put(value, 'root') : store.get('root');
        } catch (_) {
          db.close(); reject(failure('storage', 'Could not remember this folder. Check browser storage settings and choose it again.')); return;
        }
        let result;
        operation.onsuccess = () => { result = operation.result; };
        transaction.oncomplete = () => { db.close(); resolve(result); };
        transaction.onabort = transaction.onerror = () => {
          db.close(); reject(failure('storage', 'Could not remember the export folder. Check browser storage settings and try again.'));
        };
      };
    });
  }
  const state = () => ({ ok: true, supported, name: root ? root.name : '' });
  async function load() {
    try { if (!initialized && supported) {
      const saved = await preference(false);
      if (saved && saved.kind === 'directory' && typeof saved.requestPermission === 'function') root = saved;
    } } finally { initialized = true; }
    return state();
  }
  function requireReady() {
    if (!supported) throw failure('unsupported', 'Folder saving needs Chrome or Edge. You can download this file normally instead.');
    if (!initialized) throw failure('loading', 'The export folder is loading. Please try again.');
    if (locked) throw failure('busy', 'Another export is in progress. Please wait.');
  }
  async function selectRoot() {
    // Called directly by a click, before any database or export awaits.
    const selected = await scope.showDirectoryPicker({ id: 'store-transfer-exports', mode: 'readwrite', startIn: 'desktop' });
    await preference(true, selected);
    root = selected; // Cancellation/storage failure preserves the old root.
  }
  async function choose() {
    requireReady(); locked = true;
    try { await selectRoot(); return state(); }
    finally { locked = false; }
  }
  async function begin(date, branch) {
    requireReady();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !String(branch).trim()) {
      throw failure('path', 'The order date or branch is unavailable. Refresh before exporting.');
    }
    locked = true;
    try {
      if (!root) await selectRoot();
      else if (await root.requestPermission({ mode: 'readwrite' }) !== 'granted') {
        throw failure('permission', 'Allow access to the export folder, or use Change export folder. No file was saved.');
      }
      const ticket = String(++nextTicket);
      tickets.set(ticket, { root, date: date.split('-').reverse().join('-'), branch: segment(branch, 'Branch') });
      return { ...state(), ticket };
    } catch (error) { locked = false; throw error; }
  }
  async function writeFile(destination, bytes, fileName) {
    const daily = await destination.root.getDirectoryHandle('Daily Orders', { create: true });
    const dated = await daily.getDirectoryHandle(destination.date, { create: true });
    const branch = await dated.getDirectoryHandle(destination.branch, { create: true });
    const base = segment(String(fileName).replace(/\.xlsx$/i, ''), 'Transfer');
    let name, handle;
    for (let version = 1; version <= 1000; version++) {
      name = `${base}${version === 1 ? '' : ` (${version})`}.xlsx`;
      try { await branch.getFileHandle(name); }
      catch (error) {
        if (error.name !== 'NotFoundError') throw error;
        handle = await branch.getFileHandle(name, { create: true });
        break;
      }
    }
    if (!handle) throw failure('write', 'Too many files have the same name. Choose another export folder.');
    let writer;
    try {
      writer = await handle.createWritable();
      await writer.write(bytes);
      await writer.close();
    } catch (error) {
      if (writer) { try { await writer.abort(); } catch (_) { /* Already closed. */ } }
      // Only remove the empty file just created by this attempt, never an old file.
      try { if ((await handle.getFile()).size === 0) await branch.removeEntry(name); } catch (_) { /* Keep evidence on cleanup failure. */ }
      throw error;
    }
    return { ok: true, path: `${destination.root.name}/Daily Orders/${destination.date}/${destination.branch}/${name}`, name };
  }
  async function save(ticket, bytes, fileName) {
    const destination = tickets.get(ticket);
    if (!destination || !locked) throw failure('session', 'The export destination changed. Please export again.');
    if (!bytes || !bytes.byteLength) throw failure('write', 'The Excel file is empty. Please export again.');
    const work = () => writeFile(destination, bytes, fileName);
    // Serialize filename checks across tabs on this origin as well as this page.
    return scope.navigator?.locks
      ? scope.navigator.locks.request('store-transfer-file-write', work)
      : work();
  }
  function end(ticket) { tickets.delete(ticket); if (!tickets.size) locked = false; return state(); }
  const safe = (action, allowCancel = false) => async (...args) => {
    try { return await action(...args); }
    catch (error) {
      if (allowCancel && error.name === 'AbortError') return { ok: false, cancelled: true };
      return { ok: false, code: error.code && typeof error.code === 'string' ? error.code : 'write',
        message: error.code && typeof error.code === 'string' ? error.message :
          'Could not access or save to this folder. Use Change export folder and try again.' };
    }
  };
  scope.pickingExportFolders = {
    supported, load: safe(load), choose: safe(choose, true), begin: safe(begin, true),
    save: safe(save), end: safe(end),
  };
})();

const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const source = fs.readFileSync('web/picking_export_folders.js', 'utf8');
const missing = () => Object.assign(new Error('missing'), { name: 'NotFoundError' });
const abort = () => Object.assign(new Error('cancelled'), { name: 'AbortError' });
class Directory {
  constructor(name) { this.name = name; this.kind = 'directory'; this.entries = new Map(); this.permission = 'granted'; this.creates = 0; }
  async requestPermission() { return this.permission; }
  async getDirectoryHandle(name, options) {
    if (!this.entries.has(name)) {
      if (!options?.create) throw missing();
      this.entries.set(name, new Directory(name)); this.creates++;
    }
    return this.entries.get(name);
  }
  async getFileHandle(name, options) {
    if (!this.entries.has(name)) {
      if (!options?.create) throw missing();
      const file = { data: new Uint8Array(), aborted: false,
        getFile: async () => ({ size: file.data.length }),
        createWritable: async () => {
          let pending;
          return {
            write: async bytes => { if (this.writeError) throw this.writeError; pending = new Uint8Array(bytes); },
            close: async () => { file.data = pending; },
            abort: async () => { file.aborted = true; },
          };
        },
      };
      this.entries.set(name, file);
    }
    return this.entries.get(name);
  }
  async removeEntry(name) { this.entries.delete(name); }
}
function browser(storage = {}, supported = true) {
  const choices = [];
  let picks = 0;
  const indexedDB = {
    open() {
      const request = {};
      queueMicrotask(() => {
        const db = { close() {}, createObjectStore() {}, transaction() {
          const tx = { objectStore: () => ({
            get() { return operation(false); }, put(value) { return operation(true, value); },
          }) };
          function operation(write, value) {
            if (storage.fail) throw new Error('DataCloneError');
            const op = {};
            queueMicrotask(() => {
              if (write) storage.value = value;
              op.result = storage.value; op.onsuccess?.(); tx.oncomplete?.();
            }); return op;
          }
          return tx;
        } };
        request.result = db; request.onsuccess?.();
      }); return request;
    },
  };
  const context = vm.createContext({ isSecureContext: true, indexedDB,
    navigator: {}, showDirectoryPicker: supported ? () => {
      picks++; const choice = choices.shift();
      return choice instanceof Error ? Promise.reject(choice) : Promise.resolve(choice);
    } : undefined,
  });
  vm.runInContext(source, context);
  return { api: context.pickingExportFolders, choices, storage, get picks() { return picks; } };
}
(async () => {
  const tests = [];
  const root = new Directory('Desktop');
  const b = browser(); await b.api.load(); b.choices.push(root);
  const first = b.api.begin('2026-12-17', 'SAMA');
  assert.equal(b.picks, 1, 'picker invoked during click, before the first await');
  let ticket = (await first).ticket;
  assert.equal(root.entries.size, 0, 'do not make empty date/branch folders on export cancellation/error');
  const bytes = new Uint8Array([80, 75, 3, 4, 20, 0]);
  let result = await b.api.save(ticket, bytes, 'SAMA Medicine 17-12-2026.xlsx');
  assert.equal(result.path, 'Desktop/Daily Orders/17-12-2026/SAMA/SAMA Medicine 17-12-2026.xlsx');
  await b.api.end(ticket);
  const dated = root.entries.get('Daily Orders').entries.get('17-12-2026');
  const sama = dated.entries.get('SAMA');
  assert.deepEqual(sama.entries.values().next().value.data, bytes);
  tests.push('first-click picker, exact bytes, folder tree');
  ticket = (await b.api.begin('2026-12-17', 'SAMA')).ticket;
  result = await b.api.save(ticket, bytes, 'SAMA Medicine 17-12-2026.xlsx');
  assert.ok(result.path.endsWith('SAMA Medicine 17-12-2026 (2).xlsx'));
  await b.api.end(ticket);
  assert.equal(root.creates, 1); assert.equal(dated.creates, 1);
  assert.equal(sama.entries.size, 2); assert.equal(b.picks, 1);
  tests.push('same date/branch reused; repeat never overwrites');
  ticket = (await b.api.begin('2026-12-17', 'FOAH')).ticket;
  await b.api.save(ticket, bytes, 'FOAH General 17-12-2026.xlsx'); await b.api.end(ticket);
  assert.equal(dated.entries.size, 2);
  ticket = (await b.api.begin('2026-12-18', 'SAMA')).ticket;
  await b.api.save(ticket, bytes, 'SAMA General 18-12-2026.xlsx'); await b.api.end(ticket);
  assert.equal(root.entries.get('Daily Orders').entries.size, 2);
  tests.push('other branch and next order date have separate folders');
  const reopened = browser(b.storage); const loaded = await reopened.api.load();
  assert.equal(loaded.name, 'Desktop');
  ticket = (await reopened.api.begin('2026-12-17', 'SAMA')).ticket;
  assert.equal(reopened.picks, 0); await reopened.api.end(ticket);
  tests.push('saved handle restored without a picker');
  reopened.choices.push(abort()); assert.equal((await reopened.api.choose()).cancelled, true);
  assert.equal((await reopened.api.load()).name, 'Desktop');
  const alternate = new Directory('Work'); reopened.choices.push(alternate);
  assert.equal((await reopened.api.choose()).name, 'Work');
  assert.equal(reopened.storage.value, alternate);
  tests.push('Change folder persists; cancel preserves old folder');
  alternate.permission = 'denied';
  assert.equal((await reopened.api.begin('2026-12-17', 'SAMA')).code, 'permission');
  alternate.permission = 'granted';
  ticket = (await reopened.api.begin('2026-12-17', 'SAMA')).ticket;
  assert.equal((await reopened.api.begin('2026-12-17', 'FOAH')).code, 'busy');
  assert.equal((await reopened.api.choose()).code, 'busy'); await reopened.api.end(ticket);
  tests.push('denied access and concurrent exports release no file');
  reopened.storage.fail = true; reopened.choices.push(new Directory('Unsaved'));
  assert.equal((await reopened.api.choose()).code, 'storage');
  reopened.storage.fail = false; assert.equal((await reopened.api.load()).name, 'Work');
  tests.push('synchronous storage/clone failure cannot replace remembered path');
  ticket = (await b.api.begin('2026-12-17', 'SAMA')).ticket;
  sama.writeError = abort();
  result = await b.api.save(ticket, bytes, 'SAMA Medicine 17-12-2026.xlsx');
  assert.equal(result.ok, false); assert.notEqual(result.cancelled, true);
  assert.equal(sama.entries.size, 2); // New empty attempt removed, old files intact.
  sama.writeError = null; await b.api.end(ticket);
  tests.push('write failure is explicit; aborted empty file removed; existing files intact');
  ticket = (await b.api.begin('2026-12-17', '../CON:* /..')).ticket;
  result = await b.api.save(ticket, bytes, '../bad:name.xlsx'); await b.api.end(ticket);
  assert.ok(!result.path.includes('../')); assert.ok(!result.path.includes(':'));
  assert.equal((await b.api.begin('../escape', 'SAMA')).code, 'path');
  tests.push('untrusted path characters cannot escape chosen root');
  const unsupported = browser({}, false);
  assert.equal((await unsupported.api.load()).supported, false);
  assert.equal((await unsupported.api.begin('2026-12-17', 'SAMA')).code, 'unsupported');
  const cancelled = browser(); await cancelled.api.load(); cancelled.choices.push(abort());
  assert.equal((await cancelled.api.begin('2026-12-17', 'SAMA')).cancelled, true);
  cancelled.choices.push(root); ticket = (await cancelled.api.begin('2026-12-17', 'SAMA')).ticket;
  await cancelled.api.end(ticket);
  tests.push('unsupported browser and first-picker cancellation recover safely');
  console.log(JSON.stringify({ passed: true, checks: tests.length, tests }, null, 2));
})().catch(error => { console.error(error); process.exitCode = 1; });

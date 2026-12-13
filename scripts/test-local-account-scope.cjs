// Run the production data accessors against synthetic account and storage adapters.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');
const a = 'a'.repeat(64), b = 'b'.repeat(64);
const view = owner => ({ state: owner ? 'signed_in' : 'signed_out', loggedIn: !!owner, wallpaperAccountKey: owner });

function load(restored = a) {
  const storage = new Map();
  const store = {
    getSync: (key, fallback) => storage.has(key) ? storage.get(key) : fallback,
    putSync: (key, value) => storage.set(key, value),
    flush: async () => {}
  };
  const records = ['legacy', 'first', 'second'].map((id, i) => ({
    id, owner: [undefined, a, b][i], root: '', fingerprint: '', branch: [], direction: 'send',
    name: id, state: 'complete', size: 40, time: i
  }));
  const monitors = [];
  const client = { view: view(restored), monitor(fn) { monitors.push(fn); fn(this.view); } };
  const change = owner => { client.view = view(owner); monitors.forEach(fn => fn(client.view)); };
  const source = ['pages/AccountDataScope', 'pages/AppCatalog', 'pages/RemoteThumbnail', 'pc/PcTransferHistory']
    .map(name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', name + '.ets'), 'utf8')
      .replace(/^import .*$/gm, '').replace(/^export /gm, '')).join('\n');
  const code = stripTypeScriptTypes(source +
    '\ninitializeDataOwner({},client.view); ({readPinnedApps,saveApps,readTransferHistory,removeTransferRecord,remoteThumbnails})');
  const api = vm.runInNewContext(code, {
    client, preferences: { getPreferencesSync: () => store },
    fileIo: {
      access: async () => true, listFile: async () => records.map(r => r.id + '.json'),
      readText: async file => JSON.stringify(records.find(r => file.endsWith('/' + r.id + '.json'))),
      unlink: async () => { throw new Error('unexpected unlink'); }
    }
  });
  return { ...api, change, store };
}

test('same device key under two accounts has distinct pinned apps and thumbnails', async () => {
  const { change, store, readPinnedApps, saveApps, remoteThumbnails: cache } = load();
  const device = 'd'.repeat(64);
  const pixels = { release: async () => {} };
  store.putSync(device, JSON.stringify([{ id: a, name: 'legacy' }]));
  assert.equal(readPinnedApps(store, device)[0].name, 'legacy');
  const generation = cache.generation;
  assert.equal(cache.save(device, pixels, generation), true);
  change(b);
  assert.equal(readPinnedApps(store, device).length, 0);
  assert.equal(cache.get(device), undefined);
  assert.equal(cache.save(device, pixels, generation), false);
  await saveApps(store, device, [{ id: b, name: 'other' }]);
  change(a);
  assert.equal(readPinnedApps(store, device)[0].name, 'legacy');
  change(b);
  assert.equal(readPinnedApps(store, device)[0].name, 'other');
});

test('history is scoped even across an in-flight read or stale removal', async () => {
  const { change, readTransferHistory, removeTransferRecord } = load();
  const first = await readTransferHistory({});
  assert.deepEqual(Array.from(first, r => r.name), ['first', 'legacy']);
  const reading = readTransferHistory({});
  change(b);
  assert.equal((await reading).length, 0);
  assert.deepEqual(Array.from(await readTransferHistory({}), r => r.name), ['second']);
  assert.equal(await removeTransferRecord({}, first[0], false), false);
  change('');
  assert.equal((await readTransferHistory({})).length, 0);
});

test('fresh sign-in cannot inherit unlabelled history', async () => {
  const { change, readTransferHistory } = load('');
  change(a);
  assert.deepEqual(Array.from(await readTransferHistory({}), r => r.name), ['first']);
});

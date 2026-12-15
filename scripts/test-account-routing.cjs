// Simulate identical native request IDs and device labels in two login slots.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');
const source = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', file), 'utf8')
  .replace(/^import .*$/gm, '').replace(/^export /gm, '');
const tick = () => new Promise(resolve => setImmediate(resolve));

function harness() {
  const pending = new Map();
  const ops = [[], []];
  const views = [0, 1].map(slot => ({
    state: 'signed_in', loggedIn: true, devices: [], refreshes: 0, accountLabel: 'same',
    wallpaperAccountKey: String(slot).repeat(64), devicesUpdatedAtMs: 0, pending: false
  }));
  const invoke = async (json, expected, slot) => {
    const command = JSON.parse(json);
    ops[slot].push(command.op);
    const view = views[slot];
    let request = null;
    if (command.op === 'refresh') {
      view.pending = true;
      request = { id: 1, kind: 'devices', url: String(slot), method: 'GET', headers: {}, body: '', timeoutMs: 1000 };
    } else if (command.op === 'logout' || command.httpStatus === 401) {
      Object.assign(view, { loggedIn: false, pending: false, devices: [], wallpaperAccountKey: '' });
    } else if (command.op === 'response') {
      view.pending = false;
      view.refreshes++;
      view.devicesUpdatedAtMs = Date.now();
      view.devices = [{ name: 'same', key: command.body }];
    }
    return JSON.stringify({ view, request });
  };
  const http = {
    RequestMethod: { GET: 1 }, HttpDataType: { STRING: 0 },
    createHttp: () => ({
      request: slot => new Promise(resolve => pending.set(Number(slot), resolve)), destroy() {}
    })
  };
  const code = ['AuthClient.ets', 'MultiAccountModel.ts', 'AccountRegistry.ets'].map(source).join('\n');
  const api = vm.runInNewContext(stripTypeScriptTypes(code + '\n({client,accounts,toggleFold,isFolded})'), {
    invoke, http, setTimeout, clearTimeout, hilog: { info() {}, warn() {} },
    emptyClientVersionOverride: () => ({ version: '', build: '' }), accountMeta: { clear() {}, defaultSlot: () => 0, setDefaultSlot() {}, selectedSlot: () => 0, rememberSelection() {}, normalizeSelection() {} }
  });
  return { ...api, ops, views, reply(slot, responseCode = 200) {
    pending.get(slot)({ responseCode, result: 'device-' + slot });
  } };
}

test('reverse refresh completion cannot swap accounts or their device rows', async () => {
  const { client, accounts, reply } = harness();
  await accounts.bootAll();
  const a = accounts.refresh(0, true), b = accounts.refresh(1, true);
  await tick();
  reply(1);
  await b;
  client.activate(1);
  reply(0);
  await a;
  assert.equal(client.view.devices[0].key, 'device-1');
  assert.equal(client.viewSlot(0).devices[0].key, 'device-0');
  const expired = accounts.refresh(0, true);
  await tick();
  reply(0, 401);
  await expired;
  assert.equal(client.viewSlot(0).loggedIn, false);
  assert.equal(client.view.loggedIn, true);
  assert.equal(client.view.devices[0].key, 'device-1');
});

test('logout discards an outstanding response and preserves the other login', async () => {
  const { client, accounts, ops, reply } = harness();
  await accounts.bootAll();
  const work = accounts.refresh(0, true);
  await tick();
  await accounts.logout(0);
  reply(0);
  await work;
  assert.equal(client.activeSlot(), 1);
  assert.equal(client.view.loggedIn, true);
  assert.equal(client.viewSlot(0).devices.length, 0);
  assert.ok(!ops[0].includes('response'));
  assert.ok(!ops[1].includes('logout'));
});

test('a duplicate added login never removes the original', async () => {
  const { client, accounts, views, ops } = harness();
  views[1].wallpaperAccountKey = views[0].wallpaperAccountKey;
  await accounts.bootAll();
  assert.equal(await accounts.completeLogin(1), 'duplicate');
  assert.equal(client.viewSlot(0).loggedIn, true);
  assert.equal(client.viewSlot(1).loggedIn, true, 'completeLogin no longer logs the slot out itself');
  assert.ok(!ops[1].includes('logout'));
  await accounts.logout(1);
  assert.equal(client.viewSlot(1).loggedIn, false);
  assert.equal(client.viewSlot(0).loggedIn, true);
});

test('offline disclosure state is independent of the other group and online cards', () => {
  const { isFolded, toggleFold } = harness();
  assert.equal(isFolded([], 0, 'offline', true), true);
  const folded = toggleFold([], 0, 'offline', true);
  assert.equal(isFolded(folded, 0, 'offline', true), false);
  assert.equal(isFolded(folded, 1, 'offline', true), true);
  assert.equal(isFolded(folded, 1, 'online', true), false);
  assert.equal(isFolded(folded, 1, 'offline', false), false);
});

test('notes and offline defaults follow the owner after a restart or slot reuse', () => {
  const values = new Map();
  const preferences = { getPreferencesSync: () => ({
    getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
    putSync: (key, value) => values.set(key, value), flush: async () => {}
  }) };
  const load = () => vm.runInNewContext(stripTypeScriptTypes(
    source('AccountMeta.ets') + '\naccountMeta.attach({}); accountMeta;'
  ), { preferences });
  const old = load();
  old.bind(1, 'a'.repeat(64));
  old.setNote(1, 'work');
  old.setOfflineCollapsed(1, true);
  old.setDefaultSlot(1);
  const restored = load();
  assert.equal(restored.defaultSlot(), 1);
  restored.bind(1, 'a'.repeat(64));
  assert.equal(restored.note(1), 'work');
  assert.equal(restored.offlineCollapsed(1), true);
  restored.bind(1, 'b'.repeat(64));
  assert.equal(restored.note(1), '');
  assert.equal(restored.offlineCollapsed(1), false);
});
test('logout cleanup keeps the persistent note and normalizes stale selections', () => {
  const values = new Map();
  const preferences = { getPreferencesSync: () => ({
    getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
    putSync: (key, value) => values.set(key, value), flush: async () => {}
  }) };
  const load = () => vm.runInNewContext(stripTypeScriptTypes(
    source('AccountMeta.ets') + '\naccountMeta.attach({}); accountMeta;'
  ), { preferences });
  const meta = load();
  meta.bind(1, 'i'.repeat(64));
  meta.setNote(1, 'work');
  meta.setDefaultSlot(1);
  meta.rememberSelection(1);
  meta.clear(1);
  meta.normalizeSelection([]);
  assert.equal(meta.defaultSlot(), 0);
  assert.equal(meta.selectedSlot(), 0);
  meta.bind(1, 'i'.repeat(64));
  assert.equal(meta.note(1), 'work', 'signing out does not erase the note stored for that account');
});
test('notes stored under the legacy wallpaper key migrate once to account identity', () => {
  const values = new Map();
  const preferences = { getPreferencesSync: () => ({
    getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
    putSync: (key, value) => values.set(key, value), flush: async () => {}
  }) };
  const load = () => vm.runInNewContext(stripTypeScriptTypes(
    source('AccountMeta.ets') + '\naccountMeta.attach({}); accountMeta;'
  ), { preferences });
  values.set('note.' + 'a'.repeat(64), '旧备注');
  const meta = load();
  meta.bind(0, 'i'.repeat(64), 'a'.repeat(64));
  assert.equal(meta.note(0), '旧备注');
  assert.equal(values.get('note.' + 'i'.repeat(64)), '旧备注');
  meta.setNote(0, '');
  meta.clear(0);
  meta.bind(0, 'i'.repeat(64), 'a'.repeat(64));
  assert.equal(meta.note(0), '', 'a deliberately cleared new note is not resurrected from legacy data');
});
test('account list filter defaults to all and persists across restarts', () => {
  const values = new Map();
  const preferences = { getPreferencesSync: () => ({
    getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
    putSync: (key, value) => values.set(key, value), flush: async () => {}
  }) };
  const load = () => vm.runInNewContext(stripTypeScriptTypes(
    source('AccountMeta.ets') + '\naccountMeta.attach({}); accountMeta;'
  ), { preferences });
  const first = load();
  assert.equal(first.filterAllAccounts(), true, 'the list shows every account by default');
  first.setFilterAllAccounts(false);
  const restored = load();
  assert.equal(restored.filterAllAccounts(), false, 'the display-only filter survives a restart');
  assert.equal(restored.defaultSlot(), 0, 'the filter never changes the controlled account');
});
test('foreground resumes the directed login while sharing stays on the active slot', async () => {
  const {client,accounts,ops,views}=harness();
  views[0].devicesUpdatedAtMs=Date.now();
  Object.assign(views[1],{loggedIn:false,state:"signed_out"});
  await accounts.bootAll();
  const off=client.observeLogin(client.slotClient(1),()=>{});
  client.suspend();
  await tick();
  await client.resume();
  assert.equal(client.activeSlot(),0);
  assert.equal(ops[1].at(-1),'resume');
  assert.ok(!ops[0].includes('resume'));
  off();
  await client.resume();
  assert.equal(ops[0].at(-1),'resume');
});

test('clearing a slot drops its in-memory note cache before rebinding', () => {
  const values = new Map();
  const preferences = { getPreferencesSync: () => ({
    getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
    putSync: (key, value) => values.set(key, value), flush: async () => {}
  }) };
  const load = () => vm.runInNewContext(stripTypeScriptTypes(
    source('AccountMeta.ets') + '\naccountMeta.attach({}); accountMeta;'
  ), { preferences });
  const meta = load();
  meta.bind(1, 'i'.repeat(64));
  meta.setNote(1, 'work');
  meta.clear(1);
  assert.equal(meta.note(1), '', 'a cleared slot must not keep showing the old note from memory');
  meta.bind(1, 'i'.repeat(64));
  assert.equal(meta.note(1), 'work', 'the persisted note returns once the same account binds again');
});

test('cold start restores persisted slots before activating the default account', () => {
  const index = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/Index.ets'), 'utf8');
  const start = index.indexOf('aboutToAppear():void {');
  const end = index.indexOf('private handleView');
  assert.ok(start >= 0 && end > start, 'aboutToAppear must exist');
  const body = index.slice(start, end);
  assert.ok(!body.includes('accounts.activateDefault()'), 'aboutToAppear must not activate before bootAll() restores the slots');
  const bootAt = index.indexOf('await accounts.bootAll();');
  assert.ok(bootAt >= 0 && index.slice(bootAt).includes('accounts.activateDefault()'), 'boot() still activates the default account after bootAll()');
});

test('loginChecking covers the duplicate logout before releasing the lock', () => {
  const index = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/Index.ets'), 'utf8');

  const start = index.indexOf('private async finishLogin(');
  const end = index.indexOf('onPageHide():void', start);
  assert.ok(start >= 0 && end > start, 'finishLogin must exist');
  const body = index.slice(start, end);
  assert.ok(body.includes('this.loginChecking=true;'), 'finishLogin still takes the lock');
  const finallyAt = body.indexOf('} finally {');
  assert.ok(finallyAt > 0, 'finishLogin releases the lock in a finally block');
  assert.ok(finallyAt > body.indexOf('await accounts.logout(slot)'), 'the lock stays held through the duplicate logout');
  assert.ok(body.slice(finallyAt).includes('this.loginChecking=false;'), 'the finally block clears loginChecking');
});

function metaHarness() {
  const values = new Map();
  const preferences = { getPreferencesSync: () => ({
    getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
    putSync: (key, value) => values.set(key, value), flush: async () => {}
  }) };
  const pending = new Map();
  const views = [0, 1].map(slot => ({
    state: 'signed_in', loggedIn: true, devices: [], refreshes: 0, accountLabel: 'same',
    wallpaperAccountKey: String(slot).repeat(64), accountIdentity: 'identity-' + slot,
    devicesUpdatedAtMs: 0, pending: false
  }));
  const invoke = async (json, expected, slot) => {
    const command = JSON.parse(json);
    const view = views[slot];
    let request = null;
    if (command.op === 'refresh') {
      view.pending = true;
      request = { id: 1, kind: 'devices', url: String(slot), method: 'GET', headers: {}, body: '', timeoutMs: 1000 };
    } else if (command.op === 'logout' || command.httpStatus === 401) {
      Object.assign(view, { loggedIn: false, pending: false, devices: [], wallpaperAccountKey: '' });
    }
    return JSON.stringify({ view, request });
  };
  const http = {
    RequestMethod: { GET: 1 }, HttpDataType: { STRING: 0 },
    createHttp: () => ({
      request: slot => new Promise(resolve => pending.set(Number(slot), resolve)), destroy() {}
    })
  };
  const code = ['AuthClient.ets', 'MultiAccountModel.ts', 'AccountMeta.ets', 'AccountRegistry.ets'].map(source).join('\n');
  const api = vm.runInNewContext(stripTypeScriptTypes(code + '\naccountMeta.attach({}); ({client,accounts,accountMeta})'), {
    invoke, http, setTimeout, clearTimeout, hilog: { info() {}, warn() {} },
    emptyClientVersionOverride: () => ({ version: '', build: '' }), preferences
  });
  return { ...api, views };
}

test('a fresh login repairs a default slot pointing at a signed-out account', async () => {
  const { client, accounts, accountMeta } = metaHarness();
  await accounts.bootAll();
  await client.slotClient(1).logout();
  accountMeta.setDefaultSlot(1);
  accountMeta.rememberSelection(1);
  assert.equal(accounts.loggedSlots().join(','), '0');
  assert.equal(accountMeta.defaultSlot(), 1, 'the stale default slot still points at the signed-out account');
  assert.equal(await accounts.completeLogin(0), 'ok');
  assert.equal(accountMeta.defaultSlot(), 0);
  assert.equal(accountMeta.selectedSlot(), 0);
});


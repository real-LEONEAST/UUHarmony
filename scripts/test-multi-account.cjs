// Offline checks for the multi-account login, device grouping and SMS layout.
// Run: node --test scripts/test-multi-account.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');

const root = path.join(__dirname, '..');
const read = relative => fs.readFileSync(path.join(root, relative), 'utf8');
const pages = path.join(root, 'entry/src/main/ets/pages');
const page = name => read('entry/src/main/ets/pages/' + name);

function loadModel() {
  const source = stripTypeScriptTypes(read('entry/src/main/ets/pages/MultiAccountModel.ts').replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')) +
    '\n({accountDisplayLabel,myAccountDisplayLabel,duplicateAccountSlot,groupCards,accountCardCount,foldKey,isFolded,toggleFold})';
  return vm.runInNewContext(source, {});
}
function loadAliases() {
  return vm.runInNewContext(stripTypeScriptTypes(read('entry/src/main/ets/pages/AccountAssets.ts').replace(/^export /gm, '')) +
    '\n({identityAlias,accountAlias,pendingQrAlias,isLegacyAlias})', {});
}
function baseView(overrides) {
  return Object.assign({
    state: 'signed_in', message: '', loggedIn: true, accountLabel: '', qr: '', devices: [],
    devicesUpdatedAtMs: 1, devicesRefreshFailed: false, devicesIncomplete: 0, refreshes: 1,
    httpStatus: 200, apiCode: 0, pending: false, suspended: false, canResume: false,
    qrExpiresAtMs: 0, qrPersistence: 'none', qrExportAllowed: false, smsSupported: true,
    authMode: 'qr', smsState: 'off', smsMessage: '', smsRetryAfterSec: 0,
    smsCodeExpiresInSec: 0, smsMaskedPhone: '', sameDeviceDeepLinkSupported: false,
  }, overrides || {});
}
function loadAuth() {
  const views = [baseView({accountLabel: 'account-a', wallpaperAccountKey: 'a'.repeat(64)}), baseView({accountLabel: 'account-b', wallpaperAccountKey: 'b'.repeat(64)})];
  const calls = [];
  const invoke = async (raw, expected, slot) => {
    const command = JSON.parse(raw);
    calls.push({slot, op: command.op, expected});
    if (command.op === 'logout') { views[slot] = baseView({loggedIn: false, state: 'signed_out', accountLabel: '', wallpaperAccountKey: '', devices: []}); }
    return JSON.stringify({ view: views[slot], request: null });
  };
  const code = stripTypeScriptTypes(page('AuthClient.ets').replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')) +
    '\n({client,AuthClient,emptyView})';
  const api = vm.runInNewContext(code, {
    invoke,
    http: { createHttp: () => { throw new Error('network_not_expected'); } },
    hilog: { info() {}, warn() {}, error() {} },
    preferences: { getPreferencesSync: () => { throw new Error('unused'); } },
    emptyClientVersionOverride: () => ({ version: '', build: '' }),
    loadClientVersionOverride: () => ({ version: '', build: '' }),
    diag: { addVersionOverride() {} },
  });
  return {router: api.client, calls, views};
}

test('legacy slot keeps the original aliases and the second slot uses its own assets', () => {
  const a = loadAliases();
  assert.equal(a.identityAlias(0), 'uus3c.identity.v1');
  assert.equal(a.accountAlias(0), 'uus3c.account.v1');
  assert.equal(a.pendingQrAlias(0), 'uus5.pending_qr.v1');
  assert.equal(a.isLegacyAlias(0), true);
  assert.equal(a.identityAlias(1), 'uus3c.identity.v1.a1');
  assert.equal(a.accountAlias(1), 'uus3c.account.v1.a1');
  assert.equal(a.accountAlias(11), 'uus3c.account.v1.a11');
  assert.equal(a.pendingQrAlias(1), 'uus5.pending_qr.v1.a1');
  assert.notEqual(a.accountAlias(0), a.accountAlias(1));
  assert.equal(a.isLegacyAlias(1), false);
});

test('two AuthClients route every command to their own native account slot', async () => {
  const { router, calls } = loadAuth();
  await router.bootSlot(0);
  await router.bootSlot(1);
  assert.deepEqual(calls.map(call => call.slot), [0, 1]);
  assert.equal(router.viewSlot(0).accountLabel, 'account-a');
  assert.equal(router.viewSlot(1).accountLabel, 'account-b');
  router.activate(1);
  assert.equal(router.view.accountLabel, 'account-b');
  await router.slotClient(0).logout();
  assert.equal(router.viewSlot(0).loggedIn, false);
  assert.equal(router.viewSlot(1).loggedIn, true, 'logout affects only its own account');
  assert.ok(calls.some(call => call.slot === 0 && call.op === 'logout'));
});

test('duplicate account keys are detected without touching the existing account', () => {
  const m = loadModel();
  const views = [
    {loggedIn: true, accountLabel: 'A', wallpaperAccountKey: 'a'.repeat(64), devices: []},
    {loggedIn: true, accountLabel: 'B', wallpaperAccountKey: 'a'.repeat(64), devices: []},
  ];
  assert.equal(m.duplicateAccountSlot(1, views), 0);
  views[1].wallpaperAccountKey = 'b'.repeat(64);
  assert.equal(m.duplicateAccountSlot(1, views), -1);
  assert.equal(m.accountDisplayLabel({loggedIn: true, accountLabel: '  ', wallpaperAccountKey: '', devices: []}, 1), '账号2');
  assert.equal(m.accountDisplayLabel({loggedIn: true, accountLabel: '138****1234', wallpaperAccountKey: '', devices: []}, 1), '138****1234');
  assert.equal(m.accountDisplayLabel({loggedIn: true, accountLabel: '138****1234', wallpaperAccountKey: '', devices: []}, 1, '  工作号  '), '工作号', 'the note replaces the account title');
  assert.equal(m.accountDisplayLabel({loggedIn: true, accountLabel: '', wallpaperAccountKey: '', devices: []}, 1, '家庭'), '家庭');
  const account = {loggedIn: true, accountLabel: '138****1234', devices: []};
  assert.equal(m.myAccountDisplayLabel(account, 2, ' 工作号 '), '138****1234（工作号）');
  assert.equal(m.myAccountDisplayLabel({...account,accountLabel:'13800001234'}, 2, '家庭'), '家庭');
  assert.equal(m.myAccountDisplayLabel({...account,accountLabel:''}, 2), '账号3');
});

test('duplicate detection follows stable account identity, not the install-bound wallpaper key', () => {
  const m = loadModel();
  const identity = 'i'.repeat(64);
  const views = [
    {loggedIn: true, accountLabel: 'A', accountIdentity: identity, wallpaperAccountKey: 'a'.repeat(64), devices: []},
    {loggedIn: true, accountLabel: 'B', accountIdentity: identity, wallpaperAccountKey: 'b'.repeat(64), devices: []},
  ];
  assert.equal(m.duplicateAccountSlot(1, views), 0, 'same account on another install is still a duplicate');
  views[1].accountIdentity = 'j'.repeat(64);
  assert.equal(m.duplicateAccountSlot(1, views), -1, 'different accounts stay distinct even with a legacy fallback');
});

test('offline groups respect the configured default, toggle per account, and online stays visible', () => {
  const m = loadModel();
  assert.equal(m.isFolded([], 0, 'offline', true), true);
  assert.equal(m.isFolded([], 1, 'offline', false), false);
  assert.equal(m.isFolded([], 0, 'online', true), false, 'online devices are always displayed');
  const expanded = m.toggleFold([], 0, 'offline', true);
  assert.equal(m.isFolded(expanded, 0, 'offline', true), false);
  const collapsed = m.toggleFold(expanded, 0, 'offline', true);
  assert.equal(m.isFolded(collapsed, 0, 'offline', true), true);
  assert.equal(m.foldKey(1, 'offline'), '1:offline');
  const groups = [{slot: 0, accountKey: 'a', accountLabel: 'A', note: '', isDefault: true, stale: false, updatedLabel: '', cards: [
    {key: 'k', name: 'PC', recordLabel: '', wallpaperRevision: '', wallpaperState: '', presence: 'online', statusLabel: '', controlState: 'idle', controlLabel: '', participantToken: '', platformLabel: 'Windows', category: 'computer', current: false, connectable: true, actionLabel: '', rank: 0},
  ]}];
  assert.equal(m.groupCards(groups, 0, 'online').length, 1);
  assert.equal(m.groupCards(groups, 0, 'offline').length, 0);
  assert.equal(m.accountCardCount(groups, 0), 1);
});

test('SMS page puts the full phone row first and the code box with the send button second', () => {
  const index = page('Index.ets');
  const phone = index.indexOf("id('smsPhone')");
  const code = index.indexOf("id('smsCode')");
  const send = index.indexOf("id('smsSendCode')");
  assert.ok(phone > 0 && code > phone && send > code, 'phone, then code, then send');
  const phoneRow = index.slice(index.lastIndexOf('Row({space:8})', phone), code);
  const codeRow = index.slice(index.lastIndexOf('Row({space:8})', code), send + 40);
  assert.ok(phoneRow.includes("Text('+86')") && phoneRow.includes("id('smsPhone')"));
  assert.ok(!phoneRow.includes("id('smsSendCode')"), 'send button leaves the phone row');
  assert.ok(codeRow.includes("id('smsCode')") && codeRow.includes("id('smsSendCode')"));
  assert.ok(index.includes('smsCodeDigits') && index.includes('smsSendEnabled') && index.includes('smsCooldownSec'));
});

test('account UI and native stores keep every slot separate', () => {
  const auth = page('AuthClient.ets');
  const devices = page('Devices.ets');
  const rust = read('rust/src/lib.rs');
  const native = read('entry/src/main/cpp/napi_init.cpp');
  assert.match(auth, /invoke\(JSON\.stringify\(c\),this\.expectRegisteredIdentity,this\.slot\)/);
  assert.match(auth, /slotClient\(slot:number\):AuthClient/);
  assert.match(devices, /ForEach\(this\.visibleGroups\(\)/);
  assert.match(devices, /accountMeta\.offlineCollapsed\(group\.slot\)/);
  assert.match(devices, /switchAccount\(slot:number\)/);
  assert.ok(!/Button\('切换'\)/.test(devices), 'the old switch button is removed');
  assert.ok(!/主账号|第二账号/.test(devices), 'slot ordinal labels are removed');
  assert.ok(!/accountMeta\.note\(slot\)\.length>0&&this\.noteSlot!==slot/.test(devices), 'notes are only used as the title, not repeated');
  assert.match(devices, /accountDisplayLabel\(view,slot,accountMeta\.note\(slot\)\)/);
  assert.match(devices, /myAccountDisplayLabel\(this\.slotViews\[slot\],slot,accountMeta\.note\(slot\)\)/);
  assert.match(devices, /默认被控/);
  assert.match(devices, /设为默认/);
  assert.match(devices, /accountFilterAll/);
  assert.match(devices, /accountFilterCurrent/);
  const filterCall = 'this.accountFilterBar()';
  assert.equal(devices.split(filterCall).length - 1, 1);
  const accountBody = devices.slice(devices.indexOf('  account(){'));
  assert.ok(accountBody.indexOf(filterCall) < accountBody.indexOf('ForEach(this.accountSlots('));
  assert.ok(devices.includes('deviceWallpapers.syncAccount(slot,'));
  assert.ok(devices.includes('Image(this.artwork(card,slot))'));
  assert.match(devices, /setFilterAllAccounts|filterAllAccounts\(\)/);
  assert.match(rust, /BTreeMap<u32,Core>/);
  assert.match(native, /std::map<unsigned, AccountCache>/);
  assert.match(rust, /if self\.secondary\{return self\.reply\(None\);\}/);
  assert.match(native, /alias \+= "\.a" \+ std::to_string\(account\)/);
  assert.match(native, /s3a_call\(account, w->input\.c_str\(\)\)/);
  assert.ok(!/uus3c\.account\.v1[^"]*0{32}/.test(auth), 'no hard-coded credential');
});

test('setting the controlled account changes only the local default slot', () => {
  const devices = page('Devices.ets');
  const setter = devices.slice(devices.indexOf('private setDefaultAccount'), devices.indexOf('@Builder', devices.indexOf('private setDefaultAccount')));
  assert.match(setter, /accountMeta\.setDefaultSlot\(slot\)/);
  assert.ok(!setter.includes('client.activate'), 'changing the controlled account never switches the active account');
  assert.match(setter, /需先停止共享/, 'share waiting/busy refuses the change with a stop-sharing prompt');
});

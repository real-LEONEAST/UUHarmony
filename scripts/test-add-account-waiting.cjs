// Regression: while the PC only waits for a viewer, a second account may be
// added/re-logged through its own AuthClient, but the active share owner must
// never be switched, re-logged, logged out or taken over.
// Run: node --test scripts/test-add-account-waiting.cjs
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');

const root = path.join(__dirname, '..');
const read = relative => fs.readFileSync(path.join(root, relative), 'utf8');
const page = name => read('entry/src/main/ets/pages/' + name);

function loadIntent() {
  const source = stripTypeScriptTypes(read('entry/src/main/ets/pages/AccountIntent.ts').replace(/^export /gm, '')) +
    '\n({accountLoginBlocked,reloginActiveBlocked,setLoginSlot,takeLoginSlot})';
  return vm.runInNewContext(source, {});
}

const idleGate = () => ({
  navigating: false, confirming: false, controlDisconnecting: false, removingDevice: false,
  fileRoute: false, shareBlocks: false, sessionBusy: false, sessionClosing: false,
  detailOpen: false, detailActive: false,
});

test('waiting-only host state allows adding a non-active account', () => {
  const intent = loadIntent();
  assert.equal(intent.accountLoginBlocked(idleGate()), false);
  intent.setLoginSlot(11);
  assert.equal(intent.takeLoginSlot(),11);
});

test('real share, preparing, cleanup, session and transfer still block adding', () => {
  const intent = loadIntent();
  for (const key of ['shareBlocks', 'sessionBusy', 'sessionClosing', 'fileRoute',
    'navigating', 'confirming', 'controlDisconnecting', 'removingDevice', 'detailOpen', 'detailActive']) {
    const gate = idleGate();
    gate[key] = true;
    assert.equal(intent.accountLoginBlocked(gate), true, key + ' must block account login');
  }
});

test('re-login of the active account is refused only while waiting for a viewer', () => {
  const intent = loadIntent();
  assert.equal(intent.reloginActiveBlocked(true, 0, 0), true);
  assert.equal(intent.reloginActiveBlocked(true, 1, 0), false);
  assert.equal(intent.reloginActiveBlocked(false, 0, 0), false);
});

test('Devices unlocks add/re-login while waiting but keeps logout guarded', () => {
  const devices = page('Devices.ets');
  assert.match(devices, /accountLoginBlocked\(\{/);
  assert.match(devices, /reloginActiveBlocked\(pcHost\.waitingForConnection,slot,client\.activeSlot\(\)\)/);
  assert.match(devices, /await accounts\.allocateLoginSlot\(\)/);
  const accountBusy = devices.slice(devices.indexOf('private accountBusy'), devices.indexOf('private accountLoginBusy'));
  assert.match(accountBusy, /pcHost\.accountTransitionBusy/, 'logout stays protected while waiting');
  assert.match(accountBusy, /pcHost\.busy/, 'logout stays protected while sharing');
});

test('waiting or sharing allows switching the operated account while transitions and sessions block it', () => {
  const devices = page('Devices.ets');
  const gate = devices.slice(devices.indexOf('private switchBlocked'), devices.indexOf('private switchAccount'));
  assert.match(gate, /!pcHost\.waitingForConnection/, 'only the waiting phase is exempt from transition lock');
  assert.match(gate, /pcHost\.accountTransitionBusy/, 'account transitions still block');
  assert.ok(!gate.includes('pcHost.busy'), 'active sharing does not block switching the operated account');
  assert.match(gate, /session\.busy/);
  assert.match(gate, /session\.detailSessionActive/);
  assert.match(gate, /detailSessionKey/);
  const sw = devices.slice(devices.indexOf('private switchAccount'), devices.indexOf('private chooseAccountDevice'));
  assert.match(sw, /this\.switchBlocked\(\)/, 'switching uses the waiting-aware gate');
  assert.ok(!sw.includes('accountBusy()'), 'logout-only protection is not reused for switching');
});

test('PC host separates waiting-for-viewer from real share activity', () => {
  const host = read('entry/src/main/ets/pc/PcHostService.ets');
  const getters = host.slice(host.indexOf('get waitingForConnection'), host.indexOf('get blocksOutgoing'));
  const model = read('entry/src/main/ets/pc/PcHostModel.ets').replace(/^import .*$/gm, '').replace(/^export /gm, '')
    // strip-only TypeScript cannot erase enums; the members are plain numbers.
    .replace(/enum ShareQuality \{[\s\S]*?\}/, 'const ShareQuality={Original:0,Smooth:1,Balanced:2,High:3};');
  const Host = vm.runInNewContext(stripTypeScriptTypes(model + '\n(class Host { '+getters+' })'), {});
  const state = new Host();
  state.view = {phase:'waiting',keepPrimary:true};
  state.captureRequested=true;
  assert.equal(state.blocksAccountLogin,false);
  for(const phase of ['preparing','sharing']) {
    state.view.phase=phase;
    assert.equal(state.blocksAccountLogin,true);
  }
  state.view.phase='waiting';
  for(const key of ['starting','cleanupPending','captureStopWork']){
    state[key]=true;
    assert.equal(state.blocksAccountLogin,true);
    state[key]=false;
  }
});
// Exercise the actual page controller against a router that rejects all writes
// to the original account, including accidental QR/SMS fallback.
test('directed QR, SMS, cancellation and return stay on the requested slot', async () => {
  const pageCode = page('Index.ets').split('  build(){')[0]
    .replace(/^import .*$/gm,'').replace(/@Entry|@Component|@State|@StorageLink\([^)]+\)/g, '')
    .replace('struct Index', 'class Index') + '\n}\nIndex';
  for (const slot of [0,1]) {
    const calls = [];
    const view = {loggedIn:false, smsMaskedPhone:'', state:'signed_out'};
    const target = {
      view, observe(fn){ fn(view); return () => {}; }, smsLoginNeedsDevices(){return false;},
      async boot(){}, async resume(){calls.push('resume');}, async cancel(){calls.push('cancel');},
      async start(op){calls.push(op);}, async smsSend(){calls.push('send');},
      async smsSubmit(){calls.push('submit'); return false;},
    };
    const client = { observeLogin(t,fn){assert.equal(t,target);return t.observe(fn);}, activeSlot:()=>1-slot, slotClient(id){assert.equal(id,slot);return target;} };
    const accounts = { async completeLogin(id){assert.equal(id,slot);calls.push('complete');return 'ok';} };
    const Index = vm.runInNewContext(stripTypeScriptTypes(pageCode), {
      deviceInfo:{deviceType:'2in1'}, Scroller:class {}, windowPolicy:{applyRemote(){}},
      emptyView:()=>view, smsDeadline:()=>0, takeLoginSlot:()=>slot, client, accounts,
      setInterval:()=>1, clearInterval(){},
    });
    const index = new Index();
    index.getUIContext=()=>({getRouter:()=>({back:()=>calls.push('back')})});
    index.aboutToAppear();
    await new Promise(resolve=>setImmediate(resolve));
    await index.newQr();
    await index.sendSmsCode();
    await index.submitSmsCode();
    assert.deepEqual(calls,['resume','cancel','begin','send','submit']);
    if (slot === 1) {
      view.loggedIn=true;
      await index.finishLogin();
      assert.deepEqual(calls.slice(-2),['complete','back']);
    } else {
      await index.cancelAddition();
      assert.deepEqual(calls.slice(-2),['cancel','back']);
    }
    index.aboutToDisappear();
  }
});

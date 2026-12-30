'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { stripTypeScriptTypes } = require('node:module');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.join(__dirname, '..');
const read = relative => fs.readFileSync(path.join(root, relative), 'utf8');
const stripModule = file => read(path.join('entry/src/main/ets', file))
  .replace(/^import .*$/gm, '')
  .replace(/^export /gm, '')
  .replace(/enum ShareQuality \{[\s\S]*?\}/, 'const ShareQuality={Original:0,Smooth:1,Balanced:2,High:3};');

function loadHostEnv(sessionState = { busy: false, isClosing: false, cancelled: [] }) {
  const store = new Map();
  const prefs = { getSync: (k, f) => store.has(k) ? store.get(k) : f, putSync: (k, v) => store.set(k, v), flush: async () => {} };
  const privacyCalls = [];
  const code = ['pages/AccountMeta.ets', 'pages/AuthClient.ets', 'pc/PcHostModel.ets', 'pc/PcHostService.ets']
    .map(stripModule).join('\n') +
    '\naccountMeta.attach({}); client.restoreSlots(accountMeta.slotCount()); ({client,accountMeta,pcHost,emptyView,canShare,sameAssistDeviceId})';
  const session = {
    get busy() { return sessionState.busy; },
    get isClosing() { return sessionState.isClosing; },
    async cancel(reason) { sessionState.cancelled.push(reason); },
  };
  const pcPrivacy = {
    sync(owner, displayId) { privacyCalls.push(['sync', owner, displayId]); },
    stop() { privacyCalls.push(['stop']); },
  };
  const api = vm.runInNewContext(stripTypeScriptTypes(code), {
    KeyCode: {}, deviceInfo: { deviceType: '2in1' }, display: { getDefaultDisplaySync: () => ({ id: 1 }) },
    preferences: { getPreferencesSync: () => prefs },
    ownsLegacyData: () => false, hilog: { info() {}, warn() {} }, session, pcPrivacy,
    setTimeout, clearTimeout, setInterval: () => 1, clearInterval() {},
  });
  const slot0 = api.client.slotClient(0);
  slot0.view = { ...api.emptyView(), state: 'signed_in', loggedIn: true, wallpaperAccountKey: 'a'.repeat(64) };
  api.pcHost.store = prefs;
  api.pcHost.view.selectedDisplay = 1;
  api.pcHost.view.displays = [{ id: 1, name: 'Primary', width: 1920, height: 1080 }];
  api.pcHost.refreshDisplays = async () => {};
  return { ...api, sessionState, privacyCalls };
}

test('canShare allows starting host while viewer session is busy and sameAssistDeviceId ignores whitespace', () => {
  const { canShare, sameAssistDeviceId } = loadHostEnv();
  assert.equal(canShare(true, true, 'idle', true), true);
  assert.equal(canShare(true, true, 'waiting', true), true);
  assert.equal(canShare(true, true, 'sharing', true), false);
  assert.equal(canShare(false, true, 'idle', false), false);
  assert.equal(sameAssistDeviceId('243 829 726', '243829726'), true);
  assert.equal(sameAssistDeviceId(' 123 456 ', '123456'), true);
  assert.equal(sameAssistDeviceId('', ''), false);
  assert.equal(sameAssistDeviceId('243 829 726', '243 829 727'), false);
});

test('PcHostService keeps outgoing session alive in keepPrimary and accepts incoming capture while controlling', async () => {
  const sessionState = { busy: true, isClosing: false, cancelled: [] };
  const { pcHost } = loadHostEnv(sessionState);
  let state = {
    serverRunning: true, online: true, captureRequests: 1, captureState: 0, activePeers: 1,
    encoderAvailable: true, inputState: 2, frames: 30, audioFrames: 0,
    streamWidth: 1920, streamHeight: 1080, encodedWidth: 1920, encodedHeight: 1080,
    assistanceDeviceId: '243829726', assistanceCode: 'ABCDEF', assistanceEnabled: true,
  };
  let startCaptureCalls = 0;
  pcHost.native = {
    bindSharedAccount: () => 0, configureDisplay: () => 0, startHost: () => 0,
    startCapture: () => { startCaptureCalls++; return 0; },
    stopAsync: async () => 0, stopCaptureAsync: async () => 0, clearSharedAccount: () => 0,
    getState: () => state,
  };
  assert.equal(pcHost.blocksOutgoing, false);
  assert.equal(pcHost.canStart, true);

  // keepPrimary mode with an active outgoing viewer session
  pcHost.setKeepPrimary(true);
  await pcHost.start();
  pcHost.update();
  assert.equal(pcHost.view.phase, 'sharing');
  assert.deepEqual(sessionState.cancelled, []);
  assert.equal(pcHost.hasActiveController, true);

  // normal mode accepts incoming capture even while session.busy is true
  pcHost.view.keepPrimary = false;
  pcHost.captureRequested = false;
  pcHost.view.phase = 'waiting';
  state = { ...state, captureState: 1 };
  startCaptureCalls = 0;
  pcHost.update();
  assert.equal(startCaptureCalls, 1);
  assert.equal(pcHost.view.phase, 'preparing');
  assert.deepEqual(sessionState.cancelled, []);
});

test('disconnectRemote stops privacy, calls disconnectControllers, preserves keepPrimary capture, releases normal capture', async () => {
  const { pcHost, privacyCalls } = loadHostEnv();
  let disconnectCalls = 0;
  let stopCaptureCalls = 0;
  let state = {
    serverRunning: true, online: true, captureRequests: 1, captureState: 0, activePeers: 1,
    encoderAvailable: true, inputState: 2, frames: 10, audioFrames: 0,
    streamWidth: 1920, streamHeight: 1080, encodedWidth: 1920, encodedHeight: 1080,
    assistanceDeviceId: '243829726', assistanceCode: 'ABCDEF', assistanceEnabled: true,
  };
  pcHost.native = {
    bindSharedAccount: () => 0, configureDisplay: () => 0, startHost: () => 0,
    startCapture: () => 0, stopAsync: async () => 0, clearSharedAccount: () => 0,
    stopCaptureAsync: async () => { stopCaptureCalls++; return 0; },
    disconnectControllers: async () => {
      disconnectCalls++;
      state = { ...state, captureRequests: 0, activePeers: 0 };
      return 0;
    },
    getState: () => state,
  };
  pcHost.configuredDisplay = { id: 1, name: 'Primary', width: 1920, height: 1080 };
  pcHost.view.phase = 'sharing';
  pcHost.view.online = true;
  pcHost.view.keepPrimary = true;
  pcHost.captureRequested = true;

  const okKeep = await pcHost.disconnectRemote();
  assert.equal(okKeep, true);
  assert.equal(disconnectCalls, 1);
  assert.equal(stopCaptureCalls, 0);
  assert.equal(pcHost.captureRequested, true);
  assert.equal(pcHost.view.phase, 'waiting');
  assert.ok(privacyCalls.some(c => c[0] === 'stop'));

  // Normal mode releases capture when disconnecting remote controllers
  state = { ...state, captureRequests: 1, activePeers: 1 };
  pcHost.view.keepPrimary = false;
  pcHost.view.phase = 'sharing';
  pcHost.captureRequested = true;
  const okNormal = await pcHost.disconnectRemote();
  assert.equal(okNormal, true);
  assert.equal(disconnectCalls, 2);
  assert.equal(stopCaptureCalls, 1);
  assert.equal(pcHost.captureRequested, false);
  assert.equal(pcHost.view.phase, 'waiting');
});

test('AdvancedClient normalizes CRLF to avoid clipboard ping-pong echo', async () => {
  const sent = [];
  let clip = { text: 'line1\r\nline2', version: 1 };
  const pasteboard = {
    MIMETYPE_TEXT_PLAIN: 'text/plain',
    ShareOption: {LOCALDEVICE:1},
    createData: (_type, text) => ({ text, getProperty:()=>({}),setProperty(){} }),
    getSystemPasteboard: () => ({
      setData: async data => { clip = { ...clip, text: data.text.replace(/\r\n/g, '\n') }; },
      getChangeCount:()=>1,getMimeTypes:async()=>['text/plain'],
      getData: async () => ({ getTag:()=>'',getRecordCount:()=>1,getMimeTypes:()=>['text/plain'],
        hasType: () => true, getPrimaryText: () => clip.text }),
    }),
  };
  const code = stripModule('pages/AdvancedClient.ets') + '\n({AdvancedClient, normalizeClipboardText})';
  const { AdvancedClient, normalizeClipboardText } = vm.runInNewContext(stripTypeScriptTypes(code), {
    pasteboard, util: { TextEncoder: class { encodeInto(s) { return Buffer.from(s, 'utf8'); } } },
    hilog: { warn() {} }, audioConfigure: () => '{}', audioStatus: () => '{}', audioStop() {},
    RemoteFiles: class { setForeground() {} disconnect() {} dispose() {} },
    displayStatus: () => '', displayErrorText: s => s,
    setInterval: () => 1, clearInterval() {},
  });
  assert.equal(normalizeClipboardText('a\r\nb\rc\nd'), 'a\nb\rc\nd');
  const client = new AdvancedClient(async cmd => {
    if (cmd.event?.action === 'peek') { return JSON.stringify({ text: 'line1\r\nline2', version: 1 }); }
    if (cmd.event?.action === 'applied') { return JSON.stringify({ ok: true }); }
    if (cmd.event?.action === 'send') { sent.push(cmd.event.text); return JSON.stringify({ sent: true }); }
    return JSON.stringify({});
  });
  client.setAutoClipboard(true);
  await client.autoApplyRemote();
  // Local system pasteboard normalized CRLF -> LF; autoPushLocal must not echo it back.
  await client.autoPushLocal();
  assert.deepEqual(sent, []);
});

test('UI and session wiring enforce explicit desktop takeover and remove outgoing pcHost blocking', () => {
  const devices = read('entry/src/main/ets/pages/Devices.ets');
  const assistance = read('entry/src/main/ets/pages/Assistance.ets');
  const portMapping = read('entry/src/main/ets/pages/PortMapping.ets');
  const pcShare = read('entry/src/main/ets/pages/PcShare.ets');
  const sessionClient = read('entry/src/main/ets/pages/SessionClient.ets');
  const remoteDesktop = read('entry/src/main/ets/pages/RemoteDesktop.ets');
  const tray = read('entry/src/main/ets/pc/PcTray.ets');

  assert.ok(!devices.includes('if(this.sharing){this.message='), 'Devices connect must not block on sharing');
  assert.ok(!devices.includes('!this.sharing&&!this.navigating'), 'Devices ready must not block on sharing');
  assert.ok(devices.includes("id('takeoverDeviceControl')"));
  assert.ok(devices.includes("id('disconnectDeviceControl')"));
  // Mac exposes only confirmed takeover (no whole-device disconnect-all), and revalidates active state.
  assert.ok(devices.includes('private takeoverTarget(key:string):DeviceCard|undefined'));
  assert.ok(devices.includes("card.controlState==='active'"));
  assert.ok(devices.includes('this.requestTakeover(card)'));
  assert.ok(devices.includes("title:'接管此设备？'"));
  assert.ok(devices.includes("this.enter(card.key,card.name,'',true)"));
  assert.ok(devices.includes('private pendingTakeover:TakeoverBinding|undefined'));
  assert.ok(devices.includes('createTakeoverBinding(this.accountKey(client.activeSlot()),card)'));
  assert.ok(devices.includes('takeoverBindingMatches(expectedTakeover,expectedAccount,target)'));
  assert.ok(devices.includes('设备平台、账号或控制参与者已变化，请重新确认接管。'));
  assert.ok(!devices.includes('if(card?.macProtocol){return undefined;}\n    return card.key===key&&!card.current&&!this.stale&&card.controlState'));
  assert.ok(sessionClient.includes('if(this.macTarget){') && sessionClient.includes('// 2002 绝不自动 force_join'));
  assert.ok(sessionClient.includes('Mac 接管未完成（2002）'));
  assert.ok(sessionClient.includes('await this.joinConfirmed(deviceKey,true,false)'), 'H.264 retry never escalates 2002 to forceJoin');

  assert.ok(!assistance.includes('pcHost.blocksOutgoing'));
  assert.ok(assistance.includes('sameAssistDeviceId(this.partnerId,pcHost.view.deviceId)'));

  assert.ok(!portMapping.includes('pcHost.blocksOutgoing'));

  assert.ok(pcShare.includes("id('pcDisconnectRemote')"));
  assert.ok(pcShare.includes('this.share.hasActiveController'));
  assert.ok(!pcShare.includes("if(this.share.viewerBusy&&this.share.phase!=='waiting')"));

  assert.ok(tray.includes("const MENU_DISCONNECT = 'disconnect'"));
  assert.ok(tray.includes('断开当前远程'));

  assert.ok(sessionClient.includes('const allowForce=forceJoin===true&&!retryH264&&!assist&&!this.dataOnly&&!this.detailOwner'));
  assert.ok(sessionClient.includes('await this.joinConfirmed(deviceKey,true,false)'));
  assert.ok(remoteDesktop.includes("id('takeoverConnection')"));
  assert.ok(remoteDesktop.includes('const allowForce=forceJoin===true&&!forceH264&&!recovery&&this.ownedDesktop'));
});

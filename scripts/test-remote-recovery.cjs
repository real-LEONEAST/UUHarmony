const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const source = name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', name), 'utf8');
const arkCode = name => source(name).replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '');
const desktop = source('RemoteDesktop.ets');
const retryMethods = desktop.slice(desktop.indexOf('  private maybeResumeMobileDesktop()'),
  desktop.indexOf('  private retrySingleWindow()'));
const code = stripTypeScriptTypes(arkCode('RemoteConnectionModel.ets') + arkCode('SessionClient.ets') + `
  class DesktopPage {
    ${retryMethods}
  }
  ({ session, DesktopPage, offerAvcRetry });
`);

const key = 'a'.repeat(64);
const otherKey = 'b'.repeat(64);
const mouse = [{ action: 'mouse_press', button: 1 }];

function setup(bridgeReply = () => undefined, overrides = {}) {
  let now = 10000;
  const calls = [];
  const view = { loggedIn: true, wallpaperAccountKey: 'account', devices: [] };
  const { session, DesktopPage, offerAvcRetry } = vm.runInNewContext(code, {
    Date: { now: () => now },
    setTimeout: (callback, delay) => setTimeout(callback, delay).unref(), clearTimeout,
    deviceLockRequest: { cancel() {} },
    micNative: { stop() {} },
    audioStop() {},
    videoStatus: () => '{"reusable":true}',
    hilog: { info() {}, warn() {}, error() {} },
    center: { updateConnection() {}, reset() {} },
    client: { view, refreshDevices: async () => false },
    detached: { hasPane: () => false },
    pcHost: { supported: false },
    async invoke(raw) {
      const command = JSON.parse(raw);
      calls.push(command);
      const reply = bridgeReply(command);
      if (reply) return JSON.stringify(reply);
      return command.op === 'select_device' ? '{"selectionValid":true,"harmonyHost":true}' : '{}';
    },
    ...overrides,
  });
  session.setMobileDesktopRoute(key);
  Object.assign(session, { busy: true, selected: key, controlOpen: true, firstFrame: true });
  const page = new DesktopPage();
  const route = { confirmed: true, deviceKey: key };
  Object.assign(page, { getUIContext: () => ({ getRouter: () => ({ getParams: () => route }) }),
    safeReset() {}, retryRevision: 0, visible: true, surfaceId: 'surface', codecPreference: 0,
    desktopName: 'Test desktop', failureText: '' });
  return { session, page, route, view, calls, offerAvcRetry, advanceTime: ms => { now += ms; } };
}

test('a working room survives foreground changes and background input is blocked', async () => {
  const { session, page, calls } = setup();
  session.suspendMobileDesktop();
  assert.equal(session.busy, true);
  assert.equal(session.sendInput(mouse), false);
  session.resumeMobileDesktop(Promise.resolve());
  assert.equal(page.maybeResumeMobileDesktop(), false);
  assert.equal(session.busy, true);
  assert.equal(session.sendInput(mouse), true);
  await session.chain;
  assert.equal(calls.some(call => call.op === 'session_cancel'), false);
});

test('a dropped room waits for auth and reconnects once to the same device in watch mode', async () => {
  const { session, page, calls } = setup();
  session.watch = true;
  session.suspendMobileDesktop();
  await session.cancel('peer_failed');
  assert.equal(page.maybeResumeMobileDesktop(), false);
  let authReady;
  session.resumeMobileDesktop(new Promise(resolve => { authReady = resolve; }));
  let joined;
  const joining = new Promise(resolve => { joined = resolve; });
  session.joinConfirmed = async deviceKey => {
    assert.equal(deviceKey, key);
    assert.equal(session.selected, key);
    assert.equal(session.watch, true);
    assert.equal(session.decoderPreference(), 1);
    assert.equal(session.videoCodecPreference, 0);
    assert.equal(session.firstFrame, false);
    assert.equal(session.sendInput(mouse), false);
    joined();
  };
  assert.equal(page.maybeResumeMobileDesktop(), true);
  assert.equal(page.maybeResumeMobileDesktop(), false);
  await Promise.resolve();
  assert.equal(calls.some(call => call.op === 'select_device'), false);
  authReady();
  await joining;
  assert.equal(page.maybeResumeMobileDesktop(), false);
  assert.equal(calls.filter(call => call.op === 'select_device').length, 1);
});

test('loss detected after return can recover within the foreground window', async () => {
  const { session, advanceTime } = setup();
  session.suspendMobileDesktop();
  session.resumeMobileDesktop(Promise.resolve());
  advanceTime(5000);
  await session.cancel('signal_timeout');
  assert.equal(session.takeMobileDesktopReturn(otherKey), undefined);
  assert.ok(session.takeMobileDesktopReturn(key));
  assert.equal(session.takeMobileDesktopReturn(key), undefined);
});

test('starting no desktop session in the background keeps the data-only cancellation behavior', async () => {
  const { session } = setup();
  session.filesOnly = true;
  session.suspendMobileDesktop();
  await session.cleanupTask;
  assert.equal(session.busy, false);
  assert.equal(session.lastFailure, 'application_background');
  session.resumeMobileDesktop(Promise.resolve());
  assert.equal(session.takeMobileDesktopReturn(key), undefined);
});

test('an expired return or a deliberate room exit cannot reconnect', async () => {
  for (const reason of ['user_disconnect', 'signal_closed', 'remote_socket_closed', 'peer_failed']) {
    const { session, page, advanceTime } = setup();
    session.suspendMobileDesktop();
    session.resumeMobileDesktop(Promise.resolve());
    if (reason === 'peer_failed') advanceTime(31000);
    await session.cancel(reason);
    assert.equal(page.maybeResumeMobileDesktop(), false, reason);
  }
});

test('an account or page change discards an in-flight reconnect', async () => {
  for (const change of [
    ctx => { ctx.view.wallpaperAccountKey = 'other-account'; },
    ctx => { ctx.route.deviceKey = otherKey; },
    ctx => { ctx.session.setMobileDesktopRoute(''); },
  ]) {
    const ctx = setup();
    ctx.session.suspendMobileDesktop();
    await ctx.session.cancel('surface_destroyed');
    let authReady;
    ctx.session.resumeMobileDesktop(new Promise(resolve => { authReady = resolve; }));
    const intent = ctx.session.takeMobileDesktopReturn(key);
    assert.ok(intent);
    const reconnect = ctx.page.retryDesktop(false, false, false, intent);
    change(ctx);
    authReady();
    await reconnect;
    assert.equal(ctx.calls.some(call => call.op === 'select_device'), false);
    assert.equal(ctx.page.retrying, false);
  }
});

test('a second background event supersedes an outstanding reconnect', async () => {
  const { session } = setup();
  session.suspendMobileDesktop();
  await session.cancel('control_channel_closed');
  session.resumeMobileDesktop(Promise.resolve());
  const first = session.takeMobileDesktopReturn(key);
  session.suspendMobileDesktop();
  assert.equal(session.mobileDesktopReturnCurrent(first), false);
  session.resumeMobileDesktop(Promise.resolve());
  session.finishMobileDesktopReturn(first);
  const second = session.takeMobileDesktopReturn(key);
  assert.ok(second);
  assert.notEqual(first, second);
});

test('first-frame timeout starts at CONTROL open and failed transports do not offer AVC fallback', () => {
  const { session, offerAvcRetry, advanceTime } = setup();
  Object.assign(session, { firstFrame: false, controlOpen: false, answered: true, answerAt: 10000 });
  advanceTime(21000);
  assert.equal(session.initialFrameTimedOut(), false);
  Object.assign(session, { controlOpen: true, controlOpenedAt: 31000 });
  assert.equal(session.sendInput(mouse), false);
  advanceTime(19000);
  assert.equal(session.initialFrameTimedOut(), false);
  advanceTime(1001);
  assert.equal(session.initialFrameTimedOut(), true);
  session.legacyEverFrame = true;
  assert.equal(session.initialFrameTimedOut(), false);
  assert.equal(offerAvcRetry(2, 'peer_failed'), false);
  assert.equal(offerAvcRetry(1, 'media/unsupported_codec'), false);
  assert.equal(offerAvcRetry(2, 'media/unsupported_codec'), true);
});

test('stopping a borrowed port mapping leaves the active desktop connected', async () => {
  const options = { ruleId: 1, localPort: 16768, remoteHost: '127.0.0.1', remotePort: 6768 };
  const status = { ruleId: 1, state: 'listening', activeConnections: 0, lastError: '', bytesSent: 5, bytesReceived: 1024 };
  const { session, calls } = setup(command => {
    if (command.op === 'port_mapping_start') return { portMapping: status };
    if (command.op === 'port_mapping_stop') return { stopped: true, portMapping: { ...status, state: 'idle' } };
  });
  Object.assign(session, { peer: true, controlEcho: true, answered: true, fileChannelOpen: true });
  const updates = [];
  session.observePortMapping(value => updates.push(value));
  assert.equal(await session.joinPortMappingConfirmed(otherKey, options), false);
  assert.equal(await session.joinPortMappingConfirmed(key, options), true);
  assert.equal(await session.joinPortMappingConfirmed(key, options), false);
  const generation = session.generation;
  await session.stopPortMapping();
  assert.deepEqual(calls.map(call => call.op), ['port_mapping_start', 'port_mapping_stop']);
  assert.equal(session.busy, true);
  assert.equal(session.firstFrame, true);
  assert.equal(session.selected, key);
  assert.equal(session.generation, generation);
  assert.equal(updates.at(-1).state, 'idle');
  assert.equal(updates.at(-1).bytesReceived, 1024);
});

for (const standalone of [false, true]) {
  test(`rules share one ${standalone ? 'mapping' : 'desktop'} room; a conflict or stop is isolated`, async () => {
    const a={ruleId:1,localPort:16001,remoteHost:'127.0.0.1',remotePort:6001};
    const b={...a,ruleId:2,localPort:16002,remotePort:6002};
    const running=new Map();
    const {session,calls}=setup(cmd=>{
      if(cmd.op==='port_mapping_start'){
        if([...running.values()].some(rule=>rule.localPort===cmd.portMapping.localPort))return {error:'bind conflict'};
        running.set(cmd.portMapping.ruleId,cmd.portMapping);
        return {portMapping:{ruleId:cmd.portMapping.ruleId,state:'listening',activeConnections:0,lastError:''}};
      }
      if(cmd.op==='port_mapping_stop'){running.delete(cmd.ruleId);return {stopped:true,remaining:running.size};}
    });
    Object.assign(session,{peer:true,controlEcho:true,answered:true,fileChannelOpen:true});
    if(standalone){
      session.busy=false;
      session.joinConfirmed=async()=>{session.busy=true;running.set(a.ruleId,a);await session.pollMappings([{ruleId:1,state:'listening',activeConnections:0,lastError:''}],session.generation);};
    }
    assert.equal(await session.joinPortMappingConfirmed(key,a),true);
    assert.equal(await session.joinPortMappingConfirmed(key,b),true);
    assert.equal(await session.joinPortMappingConfirmed(key,{...a,ruleId:3}),false);
    assert.deepEqual([...running.keys()],[1,2]);
    await session.stopPortMapping(1);
    assert.deepEqual([...running.keys()],[2]);
    assert.equal(session.busy,true);
    assert.equal(await session.joinPortMappingConfirmed(key,a),true);
    await session.stopPortMapping(2);
    assert.deepEqual([...running.keys()],[1]);
    assert.ok(calls.every(cmd=>cmd.op==='port_mapping_start'||cmd.op==='port_mapping_stop'));
  });
}

for (const [httpStatus, apiCode, sendFallback] of [[200, 0, false], [200, 1, true], [503, 0, true]]) {
  test(`a standalone mapping waits for room clear HTTP ${httpStatus} API ${apiCode} before closing`, async () => {
    const transport = [];
    const url = 'https://synthetic.invalid/api/v1/room/clear/device/client';
    let requestStarted;
    const requested = new Promise(resolve => { requestStarted = resolve; });
    let respond;
    const response = new Promise(resolve => { respond = resolve; });
    const { session, calls } = setup(command => {
      if (command.op === 'session_cancel') {
        return { leaveRequest: { url, body: '', headers: {} }, actions: [{ kind: 'text', text: '41' }] };
      }
      if (command.op === 'peer_close') transport.push('peer_close');
    }, {
      setTimeout,
      http: {
        RequestMethod: { POST: 'POST' },
        HttpDataType: { STRING: 'string' },
        createHttp: () => ({
          request(requestUrl, options) { requestStarted({ requestUrl, method: options.method }); return response; },
          destroy() {},
        }),
      },
    });
    Object.assign(session, {
      peer: true,
      portMappingOptions: { localPort: 16768 },
      ws: { async send(text) { transport.push(text); } },
      closeSocket: async () => { transport.push('ws_close'); },
    });
    const stopped = session.stopPortMapping();
    assert.deepEqual(await requested, { requestUrl: url, method: 'POST' });
    assert.deepEqual(transport, []);
    respond({ responseCode: httpStatus, result: JSON.stringify({ code: apiCode }) });
    await stopped;
    assert.deepEqual(transport, sendFallback ? ['41', 'ws_close', 'peer_close'] : ['ws_close', 'peer_close']);
    assert.deepEqual(calls.map(call => call.op), ['session_cancel', 'peer_close']);
    assert.equal(session.busy, false);
  });
}

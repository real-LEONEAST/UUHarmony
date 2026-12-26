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
const code = stripTypeScriptTypes(arkCode('ConnectionDiagnostics.ets') + arkCode('RemoteConnectionModel.ets') +
  arkCode('DisplayModel.ts') + arkCode('FrameRate.ts') + arkCode('RemotePreferences.ets') +
  arkCode('SessionClient.ets') + `
  class DesktopPage {
    ${retryMethods}
    ${desktop.slice(desktop.indexOf('  private leave():void'), desktop.indexOf('  private restoreViewModes():void'))}
    ${desktop.slice(desktop.indexOf('  aboutToDisappear():void'), desktop.indexOf('  onPageShow():void'))}
  }
  ({ session, DesktopPage, offerAvcRetry, RemotePreferences, diag, joinRequestProfile });
`);

const key = 'a'.repeat(64);
const otherKey = 'b'.repeat(64);
const mouse = [{ action: 'mouse_press', button: 1 }];

function setup(bridgeReply = () => undefined, overrides = {}) {
  let now = 10000;
  const calls = []; const dispatch = async (raw) => { const command = JSON.parse(raw); calls.push(command); const reply = bridgeReply(command); if (reply) return JSON.stringify(reply); return command.op === 'select_device' ? '{"selectionValid":true,"harmonyHost":true}' : '{}'; };
  const view = { loggedIn: true, wallpaperAccountKey: 'account', devices: [] };
  const client = overrides.client
    ? { activeSlot: () => 0, ...overrides.client }
    : { activeSlot: () => 0, view, refreshDevices: async () => true };
  const center = { view: {}, updateConnection() {}, reset() {}, ...(overrides.center || {}) };
  const { session, DesktopPage, offerAvcRetry, RemotePreferences, diag } = vm.runInNewContext(code, {
    Date: class extends Date { static now() { return now; } },
    setTimeout: (callback, delay) => setTimeout(callback, delay).unref(), clearTimeout,
    setInterval: (callback, delay) => setInterval(callback, delay).unref(), clearInterval,
    deviceLockRequest: { cancel() {} },
    micNative: { stop() {} },
    audioStop() {},
    stopVideo() {},
    hardStopVideo() {},
    videoStatus: () => '{"reusable":true}',
    hilog: { info() {}, warn() {}, error() {} },
    detached: { hasPane: () => false },
    pcHost: { supported: false },
    util: {
      Base64Helper: class {
        encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
        decodeSync(text) { return new Uint8Array(Buffer.from(text, 'base64')); }
      },
    },
    webSocket: overrides.webSocket,
    async invokeNative(raw) { return await (overrides.invoke || dispatch)(raw); },
    async wsCall(raw) { return await (overrides.wsCall || overrides.invoke || dispatch)(raw); },
    async invoke(raw) {
      const command = JSON.parse(raw);
      calls.push(command);
      const reply = bridgeReply(command);
      if (reply) return JSON.stringify(reply);
      return command.op === 'select_device' ? '{"selectionValid":true,"harmonyHost":true}' : '{}';
    },
    ...overrides,
    center,
    client,
  });
  session.setMobileDesktopRoute(key);
  Object.assign(session, { busy: true, selected: key, controlOpen: true, firstFrame: true });
  const page = new DesktopPage();
  const route = { confirmed: true, deviceKey: key };
  Object.assign(page, { getUIContext: () => ({ getRouter: () => ({ getParams: () => route }) }),
    safeReset() {}, retryRevision: 0, visible: true, surfaceId: 'surface', codecPreference: 0,
    desktopName: 'Test desktop', failureText: '' });
  return { session, page, route, view, calls, offerAvcRetry, RemotePreferences, diag, advanceTime: ms => { now += ms; } };
}

test('saved single-window FPS reaches the join and is restored after a lower setting report', async () => {
  const values = new Map();
  const { session, calls, RemotePreferences } = setup(command => {
    if (command.op === 'peer_setting') return { sent: true };
  }, { preferences: { getPreferencesSync: () => ({
    getSync: (key, fallback) => values.get(key) ?? fallback,
    putSync: (key, value) => values.set(key, value),
    async flush() {},
  }) } });
  session.setVideoPreferences(new RemotePreferences({}));
  await session.setting({ kind: 'fps', value: 144, localFpsLimit: 144 });
  assert.equal(values.get(`fps_${key}`), 144);
  session.setVideoPreferences(new RemotePreferences({}));
  Object.assign(session, { busy: false, prepareVideo: async () => true, cancel: async () => {} });
  await session.joinConfirmed(key);
  assert.equal(calls.find(command => command.op === 'join').preferredFps, 144);

  const sample = { settingsChannelOpen: false, center: { initialFps: 90,
    localSessionFpsLimit: 120, remoteMaxFps: 90, reported: { fps: 30 } } };
  const frame = { running: true, rendered: 1, renderedEpoch: 0, videoEpoch: 0, width: 1920, height: 1080 };
  const sent = () => calls.filter(command => command.op === 'peer_setting');
  session.restoreViewerFps(sample, frame);
  sample.settingsChannelOpen = true;
  session.restoreViewerFps(sample, { ...frame, renderedEpoch: 1 });
  session.restoreViewerFps({ ...sample, center: { ...sample.center, reported: {} } }, frame);
  await session.chain;
  assert.equal(sent().length, 1);

  session.restoreViewerFps(sample, frame);
  session.restoreViewerFps(sample, frame);
  await session.chain;
  assert.deepEqual(sent().map(command => command.event.value), [144, 90]);
  assert.equal(values.get(`fps_${key}`), 144);
});

test('single-window FPS backfill uses the first rendered size and does not resend a matching report', async () => {
  const frame = { running: true, rendered: 1, renderedEpoch: 0, videoEpoch: 0, width: 1920, height: 1080 };
  for (const [preferred, remote, reported, expected] of [[144, null, undefined, [60]], [144, 45, 30, []], [0, 90, 30, []]]) {
    const { session, calls } = setup();
    session.pendingViewerFps = preferred;
    session.restoreViewerFps({ settingsChannelOpen: true, center: { initialFps: 30,
      localSessionFpsLimit: 60, remoteMaxFps: remote, reported: { fps: reported } } }, frame);
    await session.chain;
    assert.deepEqual(calls.filter(command => command.op === 'peer_setting').map(command => command.event.value), expected);
  }
});

test('a remembered H.264 fallback is applied per device on the next join', async () => {
  const values = new Map();
  const { session, RemotePreferences } = setup(() => undefined, { preferences: { getPreferencesSync: () => ({
    getSync: (name, fallback) => values.get(name) ?? fallback,
    putSync: (name, value) => values.set(name, value),
    async flush() {},
  }) } });
  session.setVideoPreferences(new RemotePreferences({}));
  await session.videoPreferences.saveDeviceCodec(key, 1);
  assert.equal(session.videoPreferences.loadDeviceCodec(key), 1);
  assert.equal(session.videoPreferences.loadDeviceCodec(otherKey), 0);
  Object.assign(session, { busy: false, selected: key, closing: false, prepareVideo: async () => true, cancel: async () => {} });
  await session.joinConfirmed(key);
  assert.equal(session.decoderPreference(), 1);
});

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

test('switching to detached windows waits for device refresh before selecting and joining', async () => {
  let startRefresh;
  let finishRefresh;
  const refreshing = new Promise(resolve => { startRefresh = resolve; });
  const refreshDone = new Promise(resolve => { finishRefresh = resolve; });
  let ready = false;
  const ctx = setup(command => {
    if (command.op === 'select_device') {
      return ready ? { selectionValid: true } : { error: 'auth_busy' };
    }
  }, {
    client: {
      view: { loggedIn: true, wallpaperAccountKey: 'account', devices: [] },
      async refreshDevices(force = false) {
        startRefresh(force);
        await refreshDone;
        return ready;
      },
    },
    pcHost: { supported: true },
  });
  let joined;
  ctx.session.joinConfirmed = async deviceKey => { joined = deviceKey; };
  const reconnect = ctx.page.retryDesktop(false, false, true);
  const forced = await refreshing;
  const selectedWhileRefreshing = ctx.calls.some(call => call.op === 'select_device');
  ready = true;
  finishRefresh();
  await reconnect;
  assert.equal(forced, false, 'a restart skips the background polling for ended rooms');
  assert.equal(selectedWhileRefreshing, false);
  assert.equal(ctx.calls.filter(call => call.op === 'select_device').length, 1);
  assert.equal(joined, key);
  assert.equal(ctx.session.multiRequested, true);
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

test('HTTP 400 business code 2007 shows the rejection prompt without signaling or recovery', async () => {
  const httpCalls = [];
  const { session, calls } = setup(command => {
    if (command.op === 'join') {
      return { request: { id: 77, url: 'https://synthetic.invalid/api/v1/room/join/by_device/synthetic',
        headers: { 'Content-Type': 'application/json' }, body: '{"force_join":false}' } };
    }
    if (command.op === 'join_response') {
      return { error: 'join_room_rejected_2007', joinHttp: 400, joinCode: 2007 };
    }
  }, {
    http: {
      RequestMethod: { POST: 'POST' },
      HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        request(url, options) {
          httpCalls.push({ url, options });
          return Promise.resolve({ responseCode: 400,
            result: '{"code":2007,"msg":"synthetic-server-secret","data":{"token":"synthetic-secret"}}' });
        },
        destroy() {},
      }),
    },
  });
  Object.assign(session, { busy: false, filesOnly: true });
  await session.joinConfirmed(key);
  assert.equal(session.text, 'UU 服务判定控制端版本过低（2007），请更新 UUHarmony。');
  assert.equal(httpCalls.length, 1);
  assert.deepEqual(calls.map(call => call.op), ['join', 'join_response', 'session_cancel', 'peer_close']);
  assert.equal(calls.filter(call => call.op === 'join').length, 1);
  assert.equal(calls.some(call => call.op === 'signal_offer' || call.op === 'signal_start'), false);
  assert.equal(session.ws, undefined);
  assert.equal(session.busy, false);
  assert.equal(session.text.includes('synthetic-server-secret'), false);
  assert.equal(session.text.includes('刚断线'), false);
});

function fakeSocket() {
  const handlers = {};
  return {
    handlers,
    on(name, fn) { handlers[name] = fn; },
    off(name) { delete handlers[name]; },
    async connect() { return true; },
    async close() { if (handlers.close) handlers.close({}, { code: 1000 }); },
    async send() { return true; },
  };
}

test('join diagnostics keep only validated request profile fields and no secrets', async () => {
  const scenarios = [
    { platform: '1', version: '4.49.0.6162', build: '6162', kind: 'normal', op: 'join' },
    { platform: '2', version: '4.45.0', build: '445000', kind: 'assist', op: 'assist_join' },
  ];
  for (const scenario of scenarios) {
    const { session, diag } = setup(command => {
      if (command.op === 'join' || command.op === 'assist_join') {
        return { request: { id: 9, url: 'https://synthetic.invalid/room?token=synthetic-url-token',
          headers: { 'x-param-plat': scenario.platform, 'x-param-vn': scenario.version,
            'x-param-vc': scenario.build, Authorization: 'Bearer synthetic-token',
            'X-Param-SIGN': 'synthetic-signature' }, body: '{"force_join":false}' } };
      }
      if (command.op === 'join_response') {
        return { error: 'join_room_rejected_2007', joinHttp: 400, joinCode: 2007,
          joinReason: 'controller_version_too_low' };
      }
    }, {
      http: {
        RequestMethod: { POST: 'POST' },
        HttpDataType: { STRING: 'string' },
        createHttp: () => ({
          request() {
            return Promise.resolve({ responseCode: 400,
              result: '{"code":2007,"msg":"当前客户端版本较低，请更新到最新版后再试"}' });
          },
          destroy() {},
        }),
      },
    });
    session.prepareVideo = async () => true;
    Object.assign(session, { busy: false });
    if (scenario.kind === 'assist') {
      session.prepareAssistance('synthetic-assist-id', 'synthetic-assist-code');
      await session.joinConfirmed('assistance');
    } else {
      await session.joinConfirmed(key);
    }
    const report = diag.render('1.0.0(1)', 'HarmonyOS / phone');
    assert.match(report, new RegExp(`join attempt=\\d+ kind=${scenario.kind} platform=${scenario.platform === '1' ? 'pc' : 'mobile'} wire=${scenario.platform}`));
    assert.match(report, new RegExp(`version=${scenario.version.replace(/\./g, '\\.')} build=${scenario.build}`));
    assert.match(report, /http=400 code=2007 reason=controller_version_too_low/);
    for (const secret of ['synthetic.invalid', 'synthetic-url-token', 'synthetic-token',
      'synthetic-signature', 'synthetic-assist-code', '当前客户端版本较低']) {
      assert.equal(report.includes(secret), false, secret);
    }
  }
});

test('join diagnostics keep the real HTTP status and mark a missing business code as unknown', async () => {
  const { session, diag } = setup(command => {
    if (command.op === 'join') {
      return { request: { id: 5, url: 'https://synthetic.invalid/room',
        headers: { 'x-param-plat': '1', 'x-param-vn': '4.49.0.6162', 'x-param-vc': '6162' }, body: '{}' } };
    }
    if (command.op === 'join_response') {
      return { error: 'authentication_expired' };
    }
  }, {
    http: {
      RequestMethod: { POST: 'POST' },
      HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        request() {
          return Promise.resolve({ responseCode: 401, result: '{"code":1120}' });
        },
        destroy() {},
      }),
    },
  });
  session.prepareVideo = async () => true;
  Object.assign(session, { busy: false, filesOnly: true });
  await session.joinConfirmed(key);
  const report = diag.render('1.0.0(1)', 'HarmonyOS / phone');
  assert.match(report, /join attempt=1 kind=normal platform=pc wire=1 version=4\.49\.0\.6162 build=6162 http=401 code=-1 reason=none/);
  assert.equal(report.includes('http=0'), false);
  assert.equal(report.includes('synthetic.invalid'), false);
});

test('join diagnostics refuse unrecognized or malicious reason text and invalid profile values', async () => {
  const { session, diag } = setup(command => {
    if (command.op === 'join') {
      return { request: { id: 3, url: 'https://synthetic.invalid/room',
        headers: { 'x-param-plat': 'synthetic', 'x-param-vn': 'not-a-version',
          'x-param-vc': 'x'.repeat(40) }, body: '{}' } };
    }
    if (command.op === 'join_response') {
      return { error: 'join_room_rejected_2007', joinHttp: 400, joinCode: 2007,
        joinReason: '当前客户端版本较低，请更新到最新版后再试' };
    }
  }, {
    http: {
      RequestMethod: { POST: 'POST' },
      HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        request() {
          return Promise.resolve({ responseCode: 400, result: '{"code":2007,"msg":"synthetic"}' });
        },
        destroy() {},
      }),
    },
  });
  session.prepareVideo = async () => true;
  Object.assign(session, { busy: false, filesOnly: true });
  await session.joinConfirmed(key);
  const report = diag.render('1.0.0(1)', 'HarmonyOS / phone');
  assert.match(report, /platform=unknown wire=unknown version=invalid build=invalid/);
  assert.match(report, /reason=none/);
  assert.equal(report.includes('当前客户端版本较低'), false);
  assert.equal(report.includes('synthetic'), false);
});

test('socket diagnostics separate 101, phase and HTTP status across instances', async () => {
  const socket = fakeSocket();
  const { session, diag } = setup(command => {
    if (command.op === 'signal_text') return { signal: { state: 'socket_wait', message: 'waiting_for_socket_connect' } };
  }, {
    webSocket: { createWebSocket: () => socket },
  });
  const run = session.epoch;
  await session.connect({ kind: 'connect', url: 'wss://synthetic.invalid/path?token=synthetic-token',
    headers: { Authorization: 'Bearer synthetic-token' } }, run);
  socket.handlers.open({}, { status: 101, message: '' });
  socket.handlers.message(undefined, '0{"sid":"synthetic-token"}');
  await session.chain;
  socket.handlers.error({ code: 7, data: '503' });
  const report = diag.render('1.0.0(1)', 'HarmonyOS / phone');
  assert.match(report, /event=requested phase=pre_upgrade sdk=0 http=0/);
  assert.match(report, /event=upgrade phase=post_upgrade_waiting_engineio sdk=0 http=101/);
  assert.match(report, /event=engineio_confirmed phase=after_engineio sdk=0 http=0/);
  assert.match(report, /event=failure phase=after_engineio sdk=7 http=503/);
  assert.equal(report.includes('synthetic.invalid'), false);
  assert.equal(report.includes('synthetic-token'), false);

  const early = fakeSocket();
  const second = setup(() => undefined, { webSocket: { createWebSocket: () => early } });
  const secondRun = second.session.epoch;
  await second.session.connect({ kind: 'connect', url: 'wss://synthetic.invalid/path' }, secondRun);
  early.handlers.error({ code: 3, data: 'not-a-status' });
  const earlyReport = second.diag.render('1.0.0(1)', 'HarmonyOS / phone');
  assert.match(earlyReport, /event=failure phase=pre_upgrade sdk=3 http=0/);

  const stale = fakeSocket();
  const third = setup(() => undefined, { webSocket: { createWebSocket: () => stale } });
  const thirdRun = third.session.epoch;
  await third.session.connect({ kind: 'connect', url: 'wss://synthetic.invalid/path' }, thirdRun);
  const staleHandlers = { open: stale.handlers.open, error: stale.handlers.error };
  await third.session.connect({ kind: 'connect', url: 'wss://synthetic.invalid/path' }, thirdRun);
  const before = third.diag.count();
  staleHandlers.open({}, { status: 101, message: '' });
  staleHandlers.error({ code: 9, data: '502' });
  assert.equal(third.diag.count(), before);
  third.session.epoch = thirdRun + 1;
  stale.handlers.error({ code: 9, data: '502' });
  assert.equal(third.diag.count(), before);
  assert.equal(third.diag.render('1.0.0(1)', 'HarmonyOS / phone').includes('502'), false);
});

test('a received message without Rust Engine.IO confirmation never reports after_engineio', async () => {
  const socket = fakeSocket();
  const { session, diag } = setup(() => undefined, {
    webSocket: { createWebSocket: () => socket },
  });
  const run = session.epoch;
  await session.connect({ kind: 'connect', url: 'wss://synthetic.invalid/path' }, run);
  socket.handlers.open({}, { status: 101, message: '' });
  socket.handlers.message(undefined, '0{"sid":"synthetic-token"}');
  await session.chain;
  socket.handlers.close({}, { code: 1006 });
  const report = diag.render('1.0.0(1)', 'HarmonyOS / phone');
  assert.match(report, /event=closed phase=post_upgrade_waiting_engineio sdk=1006 http=0/);
  assert.equal(report.includes('phase=after_engineio'), false);
});

test('socket diagnostics record a normal 101 handshake without private payloads', async () => {
  const socket = fakeSocket();
  const { session, diag } = setup(command => {
    if (command.op === 'signal_text') return { signal: { state: 'socket_wait', message: 'waiting_for_socket_connect' } };
  }, {
    webSocket: { createWebSocket: () => socket },
  });
  const run = session.epoch;
  await session.connect({ kind: 'connect', url: 'wss://synthetic.invalid/path?token=synthetic-token',
    headers: { Authorization: 'Bearer synthetic-token' } }, run);
  socket.handlers.open({}, { status: 101, message: '' });
  socket.handlers.message(undefined, '0{"sid":"synthetic-token"}');
  await session.chain;
  socket.handlers.close({}, { code: 1000 });
  const report = diag.render('1.0.0(1)', 'HarmonyOS / phone');
  assert.match(report, /event=upgrade phase=post_upgrade_waiting_engineio sdk=0 http=101/);
  assert.match(report, /event=closed phase=after_engineio sdk=1000 http=0/);
  assert.equal(report.includes('event=failure'), false);
  assert.equal(report.includes('synthetic.invalid'), false);
  assert.equal(report.includes('synthetic-token'), false);
});

test('H.265 fallback is offered for every first-frame or decode failure reason', () => {
  const { offerAvcRetry } = setup();
  for (const reason of ['remote_hevc_unsupported', 'media/unsupported_codec', 'no_sdp_answer',
    'video/waiting_parameter_sets_idr deadline=20s', 'video/no_access_unit', 'video/no_decode_output',
    'video/no_decoder_input', 'video/no_surface_render', 'video/no_rtp']) {
    assert.equal(offerAvcRetry(2, reason), true, reason);
  }
  assert.equal(offerAvcRetry(2, 'peer_failed'), false);
  assert.equal(offerAvcRetry(2, 'signal_timeout'), false);
  assert.equal(offerAvcRetry(1, 'video/no_rtp'), false);
  assert.equal(offerAvcRetry(1, 'media/unsupported_codec'), false);
});

test('ICE callbacks separate negotiation from delayed queue and bridge observations', () => {
  const logs = [];
  const { session, advanceTime } = setup(undefined, { hilog: {
    info(domain, tag, format, ...args) {
      if (tag === 'UUJoinTime' && format.includes('iceMs=')) logs.push(args);
    }
  } });
  session.startTiming();
  advanceTime(1120);
  session.observeJoin({ iceCheckingAt: 10010, iceConnectedAt: 10110 }, 10100, 11100);
  assert.deepEqual(logs, [[1, 100, 1010, 0, 1000, 20]]);
  session.markTiming('frame');
  session.startTiming();
  advanceTime(1030);
  session.observeJoin({ iceCheckingAt: 11130, iceConnectedAt: 12130 }, 12140, 12145);
  assert.deepEqual(logs[1], [2, 1000, 20, 0, 5, 5]);
});

test('switching monitors after video starts never triggers the H.265 startup timeout', () => {
  for (const multi of [false, true]) {
    const { session, advanceTime } = setup();
    Object.assign(session, { busy: true, roomCodec: 2, videoCodecPreference: 0,
      controlOpen: true, controlOpenedAt: 10000, firstFrame: true,
      multi: multi ? {} : undefined, primaryEverFrame: multi, legacyEverFrame: !multi });
    advanceTime(21000);
    session.firstFrame = false;
    session.multiOpening = multi;
    assert.equal(session.hevcFallbackTimedOut(), false);
    assert.equal(session.initialFrameTimedOut(), false);
  }
});

test('H.265 first-frame wait shortens to 5s and only applies before the first fallback', () => {
  const { session, advanceTime } = setup();
  Object.assign(session, { roomCodec: 2, videoCodecPreference: 0, firstFrame: false,
    answerAt: 10000, controlOpenedAt: 0, codecFallbackAttempted: false });
  advanceTime(5000);
  assert.equal(session.hevcFallbackTimedOut(), false);
  advanceTime(1);
  assert.equal(session.hevcFallbackTimedOut(), true);
  session.firstFrame = true;
  assert.equal(session.hevcFallbackTimedOut(), false);
  Object.assign(session, { firstFrame: false, codecFallbackAttempted: true });
  assert.equal(session.hevcFallbackTimedOut(), false);
  Object.assign(session, { codecFallbackAttempted: false, videoCodecPreference: 1 });
  assert.equal(session.hevcFallbackTimedOut(), false);
  Object.assign(session, { videoCodecPreference: 0, answerAt: 0, controlOpenedAt: 10000 });
  advanceTime(1);
  assert.equal(session.hevcFallbackTimedOut(), true);
});

test('join polling is fast, the HEVC answer wait is short and 2002 retries back off', () => {
  const client = source('SessionClient.ets');
  assert.ok(client.includes('this.pollFast=!this.firstFrame&&!this.dataOnly'));
  assert.ok(client.includes('this.pollFast?80:250'));
  assert.ok(client.includes('setInterval(()=>this.pollTick(run),250)'));
  assert.ok(client.includes('>=3500'));
  assert.ok(client.includes('>5000'));
  assert.ok(client.includes('this.hevcJoin2002Retries<2'));
  assert.ok(client.includes('this.hevcJoin2002Retries===1?600:1000'));
});

test('an H.265 decode failure starts exactly one automatic H.264 reconnect', async () => {
  const { session } = setup(() => undefined, { hardStopVideo() {}, stopVideo() {} });
  let joined;
  session.joinConfirmed = async (deviceKey, retryH264) => { joined = { deviceKey, retryH264 }; };
  Object.assign(session, { roomCodec: 2, videoCodecPreference: 0, deviceName: 'Test desktop',
    codecFallbackAttempted: false });
  assert.equal(await session.retryUnsupportedHevc(session.epoch, 'video/no_decode_output'), true);
  assert.deepEqual(joined, { deviceKey: key, retryH264: true });
  assert.equal(session.decoderPreference(), 1);
  const repeated = await session.retryUnsupportedHevc(session.epoch, 'video/no_decode_output');
  assert.equal(repeated, false);
});

test('a multi-window H.265 failure still falls back when the window is not focused', async () => {
  const { session } = setup(() => undefined, { hardStopVideo() {}, stopVideo() {} });
  let joined;
  session.joinConfirmed = async (deviceKey, retryH264) => { joined = { deviceKey, retryH264 }; };
  Object.assign(session, { roomCodec: 2, videoCodecPreference: 0, windowActive: false,
    multi: { seal() {}, async dispose() {} }, multiRequested: true, codecFallbackAttempted: false });
  assert.equal(await session.retryUnsupportedHevc(session.epoch, 'video/no_access_unit'), true);
  assert.deepEqual(joined, { deviceKey: key, retryH264: true });
});

test('switching back to H.265-first clears remembered H.264 fallbacks and keeps other preferences', async () => {
  const values = new Map([[`codec_${key}`, 1], [`codec_${otherKey}`, 1], [`fps_${key}`, 60]]);
  const { session, RemotePreferences } = setup(() => undefined, { preferences: { getPreferencesSync: () => ({
    getSync: (name, fallback) => values.get(name) ?? fallback,
    putSync: (name, value) => values.set(name, value),
    deleteSync: name => values.delete(name),
    getAllSync: () => Object.fromEntries(values),
    async flush() {},
  }) } });
  session.setVideoPreferences(new RemotePreferences({}));
  Object.assign(session, { busy: false, closing: false, selected: key, deviceCodecOverride: 1 });
  session.setVideoCodecPreference(1);
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal(values.get(`codec_${key}`), 1, 'H.264 choice is remembered for the selected device');
  session.setVideoCodecPreference(0);
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal(values.has(`codec_${key}`), false);
  assert.equal(values.has(`codec_${otherKey}`), false);
  assert.equal(values.get(`fps_${key}`), 60);
  assert.equal(session.deviceCodecOverride, -1);
});

test('PcTitleLayout removes the 360vp cap and lets monitor tabs fill available width', () => {
  const layoutCode = stripTypeScriptTypes(arkCode('PcTitleLayout.ts') + '\n({ pcTitleLayout });');
  const { pcTitleLayout } = vm.runInNewContext(layoutCode, {});
  const wide = pcTitleLayout(1280, 120);
  assert.ok(wide.tabsWidth > 700, `expected wide tabsWidth > 700, got ${wide.tabsWidth}`);
  const narrow = pcTitleLayout(680, 120);
  // The 680 vp title includes the device name. Account for the existing
  // controls, caption inset, padding and drag target, then check every free vp.
  assert.equal(narrow.showName, true);
  assert.equal(narrow.tabsWidth, 680 - 120 - 16 - 232 - 124 - narrow.dragWidth);
  assert.ok(wide.tabsWidth > narrow.tabsWidth);
});

test('inputQueueBusy reflects pending calls, slow sends, local queue and high link RTT', () => {
  const { session, advanceTime } = setup();
  assert.equal(session.inputQueueBusy, false, 'healthy session is not busy');

  session.inputPending = 1;
  assert.equal(session.inputQueueBusy, true);
  session.inputPending = 0;

  session.lastInputSendMs = 140;
  session.lastInputSendAt = 10000;
  assert.equal(session.inputQueueBusy, true);
  advanceTime(601);
  assert.equal(session.inputQueueBusy, false, 'slow send expires after 600ms');
  session.lastInputSendMs = 0;

  session.inputQueueMs = 130;
  session.lastInputSendAt = 10601;
  assert.equal(session.inputQueueBusy, true);
  advanceTime(601);
  assert.equal(session.inputQueueBusy, false, 'local queue signal expires after 600ms');
  session.inputQueueMs = undefined;

  session.lastLinkRttMs = 150;
  session.lastLinkRttAt = 11202;
  assert.equal(session.inputQueueBusy, true);
  advanceTime(5001);
  assert.equal(session.inputQueueBusy, false, 'high RTT expires after 5000ms');
});

test('pollTick defers optional metrics and keyboard heartbeat while input is queued', async () => {
  const poll = command => {
    if (command.op === 'peer_poll') return { controlOpen: true, connectionState: 'connected', iceState: 'connected' };
    if (command.op === 'peer_metrics') return { center: { settings: [] }, loss: { lossPercent: null } };
  };
  const busy = setup(poll, { videoMetrics: () => '{}' });
  Object.assign(busy.session, { peer: true, inputPending: 1, displayBlocked: false });
  busy.session.pollTick(busy.session.epoch);
  await busy.session.chain;
  assert.ok(busy.calls.some(call => call.op === 'peer_poll'));
  assert.equal(busy.calls.some(call => call.op === 'peer_metrics'), false);
  assert.equal(busy.calls.some(call => call.op === 'peer_input'), false);

  const healthy = setup(poll, {
    videoMetrics: () => '{}',
    center: { updateConnection() {}, reset() {}, sample() {} },
  });
  Object.assign(healthy.session, { peer: true, inputPending: 0, displayBlocked: false });
  healthy.session.pollTick(healthy.session.epoch);
  await healthy.session.chain;
  assert.ok(healthy.calls.some(call => call.op === 'peer_metrics'));
  assert.ok(healthy.calls.some(call => call.op === 'peer_input'), healthy.calls.map(call => call.op).join());
});

test('stale socket error never clears active ws, runs probes, or triggers Rust fallback', async () => {
  const sockets = [fakeSocket(), fakeSocket()];
  let index = 0;
  const webSocket = { createWebSocket: () => sockets[index++] };
  const { session, calls } = setup(() => undefined, { webSocket });
  const run = session.epoch;
  await session.connect({ kind: 'connect', url: 'wss://a.invalid/socket.io/' }, run);
  const stale = { ...sockets[0].handlers };
  await session.connect({ kind: 'connect', url: 'wss://b.invalid/socket.io/' }, run);
  const liveSocket = sockets[1];
  stale.error({ code: 200, data: '400' });
  stale.close({}, { code: 1000 });
  stale.message({ code: 1 }, '');
  assert.equal(session.closeObserved, false);
  assert.equal(session.isClosing, false);
  assert.equal(index, 2);
  assert.equal(session.ws, liveSocket);
  assert.equal(calls.some(c => c.op === 'ws_open'), false);

  session.epoch = run + 1;
  liveSocket.handlers.error({ code: 200, data: '400' });
  liveSocket.handlers.close({}, { code: 1000 });
  assert.equal(session.closeObserved, false);
  assert.equal(index, 2);
  assert.equal(calls.some(c => c.op === 'ws_open'), false);
});

const flush = () => new Promise(resolve => setImmediate(resolve));

for (const ack of [true, false]) {
  test('back precedes room cleanup and late callbacks cannot cancel a new session, ACK=' + ack, async () => {
    const events = [], timers = [], slots = [];
    let slot = 1, finishInput, finishLeave;
    const { session, page } = setup(undefined, {
      client: { activeSlot: () => slot, view: { loggedIn: true, wallpaperAccountKey: 'owner', devices: [] },
        refreshDevices: async () => true },
      hardStopVideo() { events.push('stop-render'); },
      windowPolicy: { applyRemote(remote) { events.push('remote:' + remote); return new Promise(() => {}); } },
      setTimeout(fn, delay) { if (delay === 300) timers.push(fn); return 1; },
      clearTimeout() {},
      async invokeNative(raw, _, account) {
        const { op } = JSON.parse(raw);
        slots.push(account);
        events.push(op);
        if (op === 'peer_input') return new Promise(resolve => { finishInput = resolve; });
        if (op === 'session_cancel') return JSON.stringify({ leaveRequest: { url: '', headers: {}, body: '' },
          actions: [{ kind: 'text', text: 'fallback' }] });
        return '{}';
      },
    });
    Object.assign(session, {
      surface: 'surface', peer: true, touchSupport: 2, videoTask: Promise.resolve('ready'), videoSettled: false,
      ws: { send: async message => { events.push(message); return true; } },
      closeSocket: async () => { events.push('socket-close'); },
      leaveOwnRoom: () => new Promise(resolve => { finishLeave = resolve; }),
    });
    Object.assign(page, {
      toolsOpen: true, keyboard: true, terminalOpen: true, retrying: true, tickTimer: -1,
      clearToolsTimer() {}, clearProxyPaste() {}, closeTerminal() { this.terminalOpen = false; },
      clearLocal() { events.push('local-reset'); }, stopGamepad() {}, syncAutoClipboard() {}, syncMicrophone() {},
      releasePageBindings() { events.push('unbind'); }, dialog: { close() {} }, mic: { observe() {}, dispose() {} },
      getUIContext: () => ({ getRouter: () => ({ back: () => events.push('back') }) }),
    });
    assert.equal(session.sendInput(mouse), true);
    await flush();
    assert.equal(session.sendInput(mouse), true); // queued behind an unresolved native send
    const old = session.generation;
    page.leave();
    const closing = session.cleanupTask;
    assert.ok(closing);
    assert.equal(session.generation, old + 1);
    assert.equal(session.isClosing, true);
    assert.equal(session.primarySurfaceAvailable, false);
    assert.equal(page.exitPending, true);
    assert.equal(page.keyboard || page.toolsOpen || page.terminalOpen || page.retrying, false);
    assert.deepEqual(events, ['peer_input', 'local-reset', 'unbind', 'stop-render', 'remote:false', 'back']);
    page.leave();
    page.onSurfaceDestroyed();
    page.aboutToDisappear();
    assert.equal(session.cancel('remote_page_closed'), closing);
    assert.equal(session.sendInput(mouse), false);
    assert.equal(session.sendTablet({ type: 2, points: [] }), false);
    assert.equal(session.prepareAssistance('device', 'code'), false);
    assert.equal(await session.select(key), false);
    await session.joinConfirmed(key);
    slot = 2; // even if the active slot changes underneath the page, cleanup owns slot 1
    await flush();
    assert.deepEqual(events.slice(-3), ['peer_release_all', 'peer_end_media', 'session_cancel']);
    assert.equal(session.isClosing, true);
    finishLeave(ack);
    await flush();
    if (ack) {
      assert.equal(events.includes('peer_close'), false);
      assert.equal(timers.length, 1);
      timers.shift()();
    }
    await closing;
    assert.equal(events.filter(e => e === 'fallback').length, ack ? 0 : 1);
    assert.equal(events.filter(e => e === 'peer_close').length, 1);
    assert.ok(slots.every(n => n === 1));
    assert.equal(session.isClosing || session.busy, false);
    assert.equal(session.cleanupTask, undefined);
    Object.assign(session, { busy: true, selected: key, peer: true, surface: 'replacement', epoch: old + 2 });
    finishInput('{"error":"delayed_input_failure"}');
    await session.chain;
    page.onSurfaceDestroyed();
    page.aboutToDisappear();
    page.leave();
    assert.equal(events.filter(e => e === 'back').length, 1);
    assert.equal(events.filter(e => e === 'peer_input').length, 1);
    assert.equal(session.surface, 'replacement');
    assert.equal(session.busy, true);
    assert.equal(session.isClosing, false);
    assert.equal(session.generation, old + 2);
  });
}

test('sealing a multi-screen room synchronously stops each live native generation once', async () => {
  const stops = [];
  const multi = vm.runInNewContext(stripTypeScriptTypes(arkCode('MultiVideoClient.ets') +
    '\nnew MultiVideoClient()'), {
    hardStopVideoSlot: (slot, generation) => stops.push([slot, generation]),
    stopVideoSlot() {}, setTimeout, clearTimeout, hilog: { info() {} },
  });
  for (const slot of [0, 1, 2]) {
    multi.slots.set(slot, { slot, generation: 41 + slot, settled: slot === 2, task: Promise.resolve() });
  }
  const queued = multi.preparePrimary('late', 1);
  multi.seal();
  multi.seal();
  assert.deepEqual(stops, [[0, 41], [1, 42]]);
  assert.equal(multi.send(1, 'primary', mouse), false);
  await assert.rejects(queued, /primary_renderer_prepare_failed/);
  await assert.rejects(multi.open(1, 1, 'new'), /room_closed/);
  await multi.dispose();
});

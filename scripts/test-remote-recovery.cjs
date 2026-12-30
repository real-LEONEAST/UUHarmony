const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const source = name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', name), 'utf8');
const arkCode = name => source(name).replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '');
const desktop = source('RemoteDesktop.ets');
const retryMethods = desktop.slice(desktop.indexOf('  private async beginOnSurface()'),
  desktop.indexOf('  private retrySingleWindow()'));
const code = stripTypeScriptTypes(arkCode('ConnectionDiagnostics.ets') + arkCode('RemoteConnectionModel.ets') +
  arkCode('DisplayModel.ts') + arkCode('FrameRate.ts') + arkCode('RemotePreferences.ets') +
  arkCode('SignalPolling.ts') + arkCode('SessionClient.ets') + `
  class DesktopPage {
    ${retryMethods}
    ${desktop.slice(desktop.indexOf('  private async changeMacModifierMode('),desktop.indexOf('  private hardwareGates()'))}
    ${desktop.slice(desktop.indexOf('  private safeReset('),desktop.indexOf('  private geometryKey:'))}
    ${desktop.slice(desktop.indexOf('  private canvasBlur()'),desktop.indexOf('  private toggleExternalKeyboard()'))}
    ${desktop.slice(desktop.indexOf('  private beginWatch():void'),desktop.indexOf('  private toggleViewport():void'))}
    ${desktop.slice(desktop.indexOf('  private switchingDisplay():boolean'),desktop.indexOf('  private cancelExit():void'))}
    ${desktop.slice(desktop.indexOf('  private leave(source:string='), desktop.indexOf('  private restoreViewModes():void'))}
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
  const view = { loggedIn: true, wallpaperAccountKey: 'account', devices: [], refreshes: 0 };
  const client = overrides.client
    ? { activeSlot: () => 0, ...overrides.client }
    : { activeSlot: () => 0, view, refreshDevices: async () => {view.refreshes++;return true;} };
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
    windowPolicy: { async applyRemote() {} },
    util: {
      Base64Helper: class {
        encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
        decodeSync(text) { return new Uint8Array(Buffer.from(text, 'base64')); }
      },
    },
    http: overrides.http || {
      RequestMethod: { GET: 'GET', POST: 'POST' },
      HttpDataType: { STRING: 0 },
      HttpProtocol: { HTTP1_1: 0 },
      createHttp: () => ({
        request: async () => ({ responseCode: 502, result: '' }),
        destroy() {},
      }),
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
    safeReset() {}, centerView: {}, retryRevision: 0, visible: true, surfaceId: 'surface', codecPreference: 0,
    desktopName: 'Test desktop', failureText: '', confirmedPlatform:{macTarget:false,harmonyHost:false} });
  return { session, page, route, view, calls, offerAvcRetry, RemotePreferences, diag, advanceTime: ms => { now += ms; } };
}

const diagnosticText = diag => diag.render('1.2.10(1002010)', 'HarmonyOS / 2in1');
const liveMetrics = () => ({ rendered: 17, decoded: 18, generation: 73, videoEpoch: 2, renderedEpoch: 2,
  width: 1920, height: 1080, running: true, nowMs: 3000, lastFrameMs: 2990 });
const sampleNetwork = display => ({ center: { settings: [], reported: {} }, loss: { lossPercent: null }, display });
const goodList = () => ({ displayEpoch: 2, screens: [], inventoryReceived: true, displayPending: false, inputBlocked: false });
const badList = (reason, count = 1) => ({ ...goodList(), inventoryReceived: false, inventoryReadOnly: true, inputBlocked: true,
  rejectedInventories: count, lastInventoryRejection: reason });
const videoState = () => JSON.stringify({ running: true, ready: true, generation: 73, error: 0 });

test('Mac assistance double omission permits input on current frames only and never tools', async () => {
  const metrics = liveMetrics(), warnings = [];
  const {session,calls} = setup(undefined,{videoStatus:videoState,videoMetrics:()=>JSON.stringify(metrics),
    hilog:{info(){},warn(...args){warnings.push(args)},error(){}}});
  Object.assign(session,{selected:'assistance',peer:true,answered:true,cursorTargetOs:'mac',peerGeneration:8,controlEcho:true});
  const summary={screenCount:1,screenTypes:[0],missingType:1,missingTrack:1,missingDimensions:0,missingTiers:0,
    hasCurrent:true,currentMatched:true,currentOnZero:true,trackZero:1,otherTracks:0,malformed:false};
  const state={...goodList(),inventorySummary:summary,basicInputOnly:true,switchCommandSupported:false,
    screens:[{id:7,screenType:0,videoTrackIndex:0}]};
  session.latestDisplay=state;
  session.displayState(state);
  session.readVideo();
  assert.equal(session.displayBlocked,false);
  assert.ok(session.sendInput(mouse));
  assert.ok(session.sendInput([{action:'key_press',key:65},{action:'key_release',key:65}]));
  await session.chain;
  assert.deepEqual(calls.map(c=>c.op),['peer_input','peer_input_batch']);
  metrics.renderedEpoch=1;
  session.readVideo();
  assert.equal(session.sendInput(mouse),false);
  for(const kind of ['privacy','resolution','fps','reboot','shutdown','lock_now','auto_lock']){
    assert.ok(JSON.parse(await session.setting({kind,value:2,confirmed:true})).error);
  }
  assert.equal(warnings.length,0);
  const bad={...badList('screen_track_invalid'),inventorySummary:summary,
    firstInventoryAnomaly:{summary:{...summary,name:'private-name'},reason:'untrusted-secret',blocked:true}};
  session.displayState(bad);session.displayState(bad);
  assert.equal(warnings.length,1);
  assert.match(JSON.stringify(warnings),/first_inventory_anomaly.*reason=unknown.*missing_f5=1 missing_track=1/);
  assert.doesNotMatch(JSON.stringify(warnings),/untrusted-secret|private-name/);
});

test('join failures use fixed localized messages and one sanitized warning', async () => {
  for(const [joinCode,error,text] of [[2001,'join_room_device_offline','目标设备当前离线（2001），请确认设备已开机或唤醒、网络正常且 UU 远程显示在线后重试'],
    [1131,'join_invalid_assistance_credentials','设备 ID 或验证码不正确（1131），请核对后重试'],
    [999999,'join_http_rejected','连接失败：join_http_rejected']]){
    const warnings=[];
    const {session}=setup(c=>c.op==='join'?{request:{id:77,url:'https://synthetic.invalid/',headers:{},body:'{}'}}:
      c.op==='join_response'?{error,joinHttp:400,joinCode,joinReason:'private-value'}:undefined,
      {http:{RequestMethod:{POST:'POST'},HttpDataType:{STRING:0},createHttp:()=>({request:async()=>({responseCode:400,result:'{}'}),destroy(){}})},
       hilog:{info(){},warn(...args){warnings.push(args)},error(){}}});
    Object.assign(session,{busy:false,filesOnly:true});
    await session.joinConfirmed(key);
    assert.equal(session.text,text);
    const events=warnings.filter(args=>args[2].includes('join_http_rejected'));
    assert.equal(events.length,1);
    assert.doesNotMatch(JSON.stringify(events),/private-value|999999/);
  }
});

test('Mac loginwindow keeps mouse and keyboard on the current single stream without complete display controls', async () => {
  const metrics = liveMetrics();
  const { session, calls, diag } = setup(undefined, { videoStatus: videoState, videoMetrics: () => JSON.stringify(metrics) });
  Object.assign(session, { peer: true, answered: true, cursorTargetOs: 'mac', peerGeneration: 8 });
  const summary = { screenCount: 1, screenTypes: [0], missingType: 1, missingTrack: 1, missingDimensions: 1,
    missingTiers: 1, hasCurrent: false, currentMatched: true, trackZero: 1, otherTracks: 0, currentOnZero: true };
  const partial = { ...goodList(), basicInputOnly: true, inventoryReceived: false, switchCommandSupported: false,
    inventorySummary: summary, lastInventoryRejection: 'screen_geometry_missing', rejectedInventories: 0 };
  const keyboard = [{ action: 'key_press', key: 65 }, { action: 'key_release', key: 65 }];
  const reports = [
    { ...goodList(), inventoryReceived: false, inventoryGeneration: 0 },
    { ...partial, lastInventoryRejection: 'screen_inventory_empty', inventorySummary: { ...summary,
      screenCount: 0, screenTypes: [], hasCurrent: true, currentMatched: false, currentOnZero: false, trackZero: 0 } },
    partial,
    { ...partial, inventoryReceived: true, screens: [{ id: 0, screenType: 0, resolutions: [] }] },
    { ...partial, lastInventoryRejection: 'screen_current_not_in_inventory' },
  ];
  for (const display of reports) {
    session.displayState(display);
    session.readVideo();
    assert.equal(session.firstFrame, true);
    assert.equal(session.displayBlocked, false);
    assert.doesNotMatch(session.displayText, /输入已暂停|输入已停止/);
    assert.ok(session.sendInput(mouse));
    session.displayState(display);
    assert.ok(session.sendInput(keyboard));
    await session.chain;
  }
  assert.equal(calls.filter(c => c.op === 'peer_input').length, reports.length);
  assert.equal(calls.filter(c => c.op === 'peer_input_batch').length, reports.length);
  assert.equal(calls.some(c => c.op === 'peer_release_all'), false);
  const text = diagnosticText(diag);
  assert.match(text, /message=7 reason=screen_geometry_missing blocked=0 screens=1 screen_types=\[0\] missing_f5=1 missing_track=1/);
  assert.match(text, /missing_dimensions=1 missing_tiers=1 has_current=0 current_matched=1/);
  for (const flag of ['watch', 'filesOnly', 'inputPaused']) {
    session[flag] = true;
    assert.equal(session.sendInput(keyboard), false);
    session[flag] = false;
  }
  for (const changes of [{ generation: 72 }, { renderedEpoch: 1 }, { rendered: 0 }, { height: 0 }]) {
    Object.assign(metrics, liveMetrics(), changes);
    session.readVideo();
    assert.equal(session.sendInput(keyboard), false);
  }
});

test('Mac basic input cannot authorize display commands or move queued events into another room', async () => {
  const { session, calls } = setup(undefined, { videoStatus: videoState, videoMetrics: () => JSON.stringify(liveMetrics()) });
  const partial = { ...goodList(), basicInputOnly: true, switchCommandSupported: false,
    screens: [{ id: 0, screenType: 0, primary: true, resolutions: [] }] };
  Object.assign(session, { peer: true, answered: true, cursorTargetOs: 'mac', peerGeneration: 8,
    latestDisplay: partial, controlEcho: true });
  session.displayState(partial);
  session.readVideo();
  for (const action of ['switch_screen', 'set_display_mode', 'create_virtual_screen', 'delete_virtual_screen', 'super_screen']) {
    const result = JSON.parse(await session.advancedCommand({ op: 'peer_advanced', event: { action, id: 0, confirmed: true } }));
    assert.ok(result.error, action);
  }
  assert.equal(calls.some(c => c.op === 'peer_advanced'), false);
  assert.ok(session.sendInput(mouse));
  session.peerGeneration++;
  await session.chain;
  assert.equal(calls.some(c => c.op === 'peer_input'), false);
});

test('video ingress has no per-packet JSON/history scan and never awaits an RTCP write', () => {
  const rust = name => fs.readFileSync(path.join(__dirname, '../rust/src', name), 'utf8');
  const adapter = rust('capture.rs');
  const peer = rust('peer.rs');
  const processor = peer.slice(peer.indexOf('let processor=tokio::spawn'), peer.indexOf('pc.on_track('));
  assert.match(processor, /st\.aus\.store\(cap\.frames\.total\(\)/);
  assert.match(processor, /if video_tick && sampled\.elapsed\(\)>=Duration::from_millis\(200\) \{\s*let sample=cap\.counters/);
  assert.doesNotMatch(processor, /send_video_pli\([^\n]*\.await|send_while_open|cap\.stats\(\)/);
  assert.doesNotMatch(adapter.slice(adapter.indexOf(' fn output('), adapter.indexOf(' pub fn counters(')),
    /json!|\.aus\b|\.remove\(0\)|\.stats\(/);
  assert.match(adapter, /self\.frames\.note\(key, rc == 0\)/);
});

test('the decoder poll exports performance only for the active media epoch without a separate stats call', () => {
  const metrics = { ...liveMetrics(), codec: 1, hardware: true, submitted: 19, accepted: 20 };
  const { session, diag, calls } = setup(undefined, { videoStatus: videoState, videoMetrics: () => JSON.stringify(metrics) });
  const peer = { connectionInfo: { local: 'srflx', remote: 'host', rttMs: 35, address: '10.0.0.9' },
    nackWrites: [9,8,1], legacyCapture: { epoch: 1, completeAus: 20, payloadBytes: 3000, device: key } };
  session.readVideo(peer);
  assert.doesNotMatch(diagnosticText(diag), /video_perf/);
  peer.legacyCapture.epoch = 2;
  session.readVideo(peer);
  metrics.nowMs += 1200;
  metrics.lastFrameMs += 1200;
  peer.legacyCapture.completeAus += 50;
  peer.legacyCapture.payloadBytes += 1500000;
  for (const name of ['accepted','submitted','decoded','rendered']) metrics[name] += 49;
  session.readVideo(peer);
  assert.match(diagnosticText(diag), /video_perf .*dt=1200 ice=srflx\/host rtt=35 kbps=10000 h264\/hw 1920x1080 frames=50\/49\/49\/49\/49 .*nack=9\/8\/1/);
  assert.doesNotMatch(diagnosticText(diag), /10\.0\.0\.9|a{64}/);
  assert.equal(calls.filter(c => c.op === 'peer_metrics').length, 0);
});

test('CONTROL and TEXT dispatch the same display observer and publish the single decoder epoch', () => {
  const peer = fs.readFileSync(path.join(__dirname, '../rust/src/peer.rs'), 'utf8');
  const handler = peer.slice(peer.indexOf('control.on_message('), peer.indexOf('text.on_message('));
  assert.match(handler, /st\.observe_display\(data,mac_target,multi_video,data_only\)/);
  assert.match(peer.slice(peer.indexOf('text.on_message(')), /st\.observe_display\(&m\.data,mac_target,multi_video,data_only\)/);
  assert.match(peer, /display\.observe_channel\(data,data_only,\|epoch\|unsafe\{s5_video_begin_epoch\(epoch\)\}\)/);
});

test('recovered Mac login waits for release and a matching decoder frame even across a missed sample', async () => {
  const metrics = liveMetrics();
  const display = { ...goodList(), basicInputOnly: true, displayEpoch: 3, rejectedInventories: 1,
    lastInventoryRejection: 'screen_track_ambiguous', changeKind: 'transport', inputBlocked: true };
  const { session, calls } = setup(c => c.op === 'peer_metrics' ? sampleNetwork(display) : undefined,
    { videoStatus: videoState, videoMetrics: () => JSON.stringify(metrics), center: { sample() {} } });
  Object.assign(session, { peer: true, answered: true, cursorTargetOs: 'mac', peerGeneration: 8 });
  await session.sampleMetrics(session.epoch);
  session.readVideo();
  assert.equal(session.sendInput(mouse), false);
  assert.equal(calls.filter(c => c.op === 'peer_release_all').length, 1);
  display.inputBlocked = false;
  metrics.videoEpoch = 3;
  await session.sampleMetrics(session.epoch);
  session.readVideo();
  assert.equal(session.sendInput(mouse), false);
  metrics.renderedEpoch = 3;
  await session.sampleMetrics(session.epoch);
  session.readVideo();
  assert.ok(session.sendInput(mouse));
  await session.chain;
});

test('Mac unsafe mappings keep current renders visible without granting input or tripping the first-frame deadline', async () => {
  const metrics = liveMetrics();
  let display;
  const ctx = setup(c => {
    if (c.op === 'peer_metrics') return sampleNetwork(display);
    if (c.op === 'peer_poll') return { controlOpen: true, echoReceived: true, mediaPackets: 3, accessUnits: 1 };
  }, { pcHost: { supported: true }, videoStatus: videoState, videoMetrics: () => JSON.stringify(metrics), center: { sample() {} } });
  const { session, page, diag, advanceTime } = ctx;
  Object.assign(session, { peer: true, answered: true, cursorTargetOs: 'mac', firstFrame: false, controlOpenedAt: 10000 });
  session.recordContext();
  page.recordMask();
  let count = 0;
  for (const reason of ['screen_invalid_wire', 'screen_track_invalid', 'screen_current_filtered', 'screen_track_ambiguous']) {
    display = badList(reason, ++count);
    if (reason === 'screen_current_filtered') display.inventorySummary = { screenCount: 1, screenTypes: [99], missingType: 0 };
    if (reason === 'screen_track_ambiguous') Object.assign(display, { inventoryReceived: true, inventoryReadOnly: false, trackAmbiguous: true });
    advanceTime(1100);
    session.pollTick(session.generation);
    await session.chain;
    page.hasFrame = session.firstFrame;
    page.centerView.display = display;
    page.recordMask();
    assert.equal(page.hasFrame, true);
    assert.equal(page.waitingMask(), false);
    assert.match(session.displayText, /输入已暂停/);
    assert.equal(session.sendInput(mouse), false);
    assert.equal(session.displayBlocked, true);
    advanceTime(21170);
    assert.equal(session.initialFrameTimedOut(), false);
    display = { ...goodList(), rejectedInventories: count };
    session.pollTick(session.generation);
    await session.chain;
    assert.equal(session.firstFrame, true);
    assert.equal(session.sendInput(mouse), true);
    await session.chain;
    assert.ok(diagnosticText(diag).includes('inventory_rejected reason=' + reason));
  }
  assert.match(desktop, /id\('macInventoryReadOnly'\)[\s\S]{1,360}hitTestBehavior\(HitTestMode.None\)/);
  const text = diagnosticText(diag);
  assert.match(text, /target_platform=mac role=desktop/);
  assert.match(text, /CONTROL=open echo=1 RTP=received AU=received/);
  assert.match(text, /mask_on reason=awaiting_frame/);
  assert.match(text, /mask_off reason=rendered/);
  assert.match(text, /inventory_restored/);
  assert.match(text, /reason=screen_current_filtered blocked=1 screens=1 screen_types=\[99\]/);
  assert.equal(text.match(/first_render/g).length, 1);
  assert.equal(ctx.calls.some(c => c.op === 'session_cancel'), false);
  assert.equal(ctx.calls.filter(c => c.op === 'peer_release_all').length, 4);
});

test('Windows and Harmony keep the ordinary frame and permission checks independent of Mac inventory', async () => {
  for (const harmony of [false, true]) {
    const { session, calls } = setup(undefined, { videoStatus: videoState, videoMetrics: () => JSON.stringify(liveMetrics()) });
    Object.assign(session, { peer: true, cursorTargetOs: 'win', harmonyTargetKey: harmony ? key : '' });
    assert.equal(session.harmonyDesktop, harmony);
    const state = { ...goodList(), inventoryReceived: false };
    session.displayState(state);
    session.readVideo();
    assert.ok(session.sendInput(mouse));
    await session.chain;
    const command = calls.find(c => c.op === 'peer_input');
    assert.equal(command.rejectedInventories, undefined);
    assert.equal(command.displayEpoch, undefined);
    session.displayState({ ...state, inputBlocked: true });
    session.readVideo();
    assert.equal(session.sendInput(mouse), false);
  }
});

test('read-only video expires on silence, never revives stale decoder frames, and resumes after a fresh render', async () => {
  const metrics = liveMetrics();
  let generation = metrics.generation;
  let display = badList('screen_inventory_empty');
  const {session,advanceTime} = setup(c=>c.op==='peer_metrics'?sampleNetwork(display):undefined,{
    videoStatus:()=>JSON.stringify({ready:true,running:true,generation}),
    videoMetrics:()=>JSON.stringify(metrics),center:{sample(){}},
  });
  Object.assign(session,{peer:true,cursorTargetOs:'mac',answered:true});
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.firstFrame,true);
  metrics.nowMs=metrics.lastFrameMs+500;
  session.readVideo();
  assert.equal(session.firstFrame,false);
  assert.equal(session.sendInput(mouse),false);
  display={...goodList(),rejectedInventories:1};
  advanceTime(250);
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.sendInput(mouse),false);
  metrics.lastFrameMs=metrics.nowMs;
  metrics.rendered++;
  generation=metrics.generation=74;
  session.readVideo();
  assert.equal(session.firstFrame,false);
  generation=metrics.generation=73;
  session.readVideo();
  assert.equal(session.sendInput(mouse),true);
  await session.chain;
});

test('static read-only login frame (>500ms) keeps mask off and avoids timeouts while preserving input gate', async () => {
  const metrics = { ...liveMetrics(), nowMs: 5000, lastFrameMs: 3000 };
  let released = false;
  let display = badList('screen_inventory_empty');
  const { session, page, diag, advanceTime } = setup(
    c => c.op === 'peer_metrics' ? sampleNetwork(display) : undefined,
    {
      pcHost: { supported: true },
      videoStatus: () => JSON.stringify({ ready: true, running: true, released, generation: metrics.generation }),
      videoMetrics: () => JSON.stringify(metrics),
      center: { sample() {} },
    },
  );
  Object.assign(session, {
    peer: true, answered: true, busy: true, cursorTargetOs: 'mac',
    controlOpen: true, controlOpenedAt: 10000, answerAt: 10000,
    roomCodec: 2, videoCodecPreference: 0, legacyEverFrame: false, firstFrame: false,
  });
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.firstFrame, false, 'static read-only frame must not authorize input');
  assert.equal(session.readOnlyFrameRendered, true);
  assert.equal(session.sendInput(mouse), false);
  page.hasFrame = session.firstFrame;
  page.centerView.display = display;
  assert.equal(page.waitingMask(), false, 'static read-only frame must not flash waiting mask');
  page.recordMask();
  assert.match(diagnosticText(diag), /mask_off reason=rendered/);
  advanceTime(6000);
  assert.equal(session.hevcFallbackTimedOut(), false);
  advanceTime(16000);
  assert.equal(session.initialFrameTimedOut(), false);
  // Real displayEpoch change invalidates the static rendered frame.
  display = { ...display, displayEpoch: 3 };
  advanceTime(250);
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.readOnlyFrameRendered, false);
  assert.equal(page.waitingMask(), true);
  // Recovering inventory with a still-stale frame must keep input blocked until a fresh frame arrives.
  display = { ...goodList(), displayEpoch: 3, rejectedInventories: 1 };
  metrics.videoEpoch = 3;
  metrics.renderedEpoch = 3;
  advanceTime(250);
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.readOnlyFrameRendered, false);
  assert.equal(session.firstFrame, false);
  assert.equal(session.sendInput(mouse), false);
  // Re-enter read-only static frame, then verify genuine native release drops visibility.
  display = { ...badList('screen_inventory_empty'), displayEpoch: 3, rejectedInventories: 2 };
  advanceTime(1100);
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.readOnlyFrameRendered, true);
  released = true;
  session.readVideo();
  assert.equal(session.readOnlyFrameRendered, false);
  assert.equal(page.waitingMask(), true);
});

test('a rejected and already restored list invalidates queued input and retries incomplete releases',async()=>{
  let releases=0;
  const {session,advanceTime,calls}=setup(c=>{
    if(c.op==='peer_metrics')return sampleNetwork({...goodList(),rejectedInventories:1});
    if(c.op==='peer_release_all'&&++releases===1)return {error:'input_release_incomplete'};
  },{videoStatus:videoState,videoMetrics:()=>JSON.stringify(liveMetrics()),center:{sample(){}}});
  Object.assign(session,{peer:true,peerGeneration:8,cursorTargetOs:'mac',displayEpoch:2});
  let resume;
  session.chain=new Promise(resolve=>{resume=resolve;});
  assert.ok(session.sendInput(mouse));
  await session.readMetrics();
  resume();await session.chain;
  assert.equal(session.sendInput(mouse),false);
  assert.equal(calls.some(c=>c.op==='peer_input'),false);
  advanceTime(250);
  await session.readMetrics();
  session.readVideo();
  assert.equal(releases,2);
  assert.ok(session.sendInput(mouse));
  assert.ok(session.sendInput([...mouse,{action:'mouse_release',button:1}]));
  await session.chain;
  for(const op of ['peer_input','peer_input_batch']){
    const command=calls.find(c=>c.op===op);
    assert.equal(command.roomGeneration,8);
    assert.equal(command.displayEpoch,2);
    assert.equal(command.rejectedInventories,1);
  }
});

test('no frame bypass on stale epochs, active switches, primary fallback, super transitions, Windows or watch input', () => {
  const metrics = liveMetrics();
  const { session } = setup(undefined, { videoStatus: videoState, videoMetrics: () => JSON.stringify(metrics) });
  Object.assign(session, { peer: true, cursorTargetOs: 'mac' });
  const bad = badList('screen_inventory_empty');
  for (const changes of [{ displayPending: true }, { displayError: 'screen_removed' }, { changeKind: 'switch' },
    { superScreen: { state: 'pending' } }, { changeKind: 'switch', screenFallback: {screenId: 0},
      remoteSwitchConfirmed: true, videoFrameObserved: false }]) {
    session.displayState({ ...bad, ...changes });
    session.readVideo();
    assert.equal(session.firstFrame, false);
  }
  for (const changes of [{ videoEpoch: 1 }, { renderedEpoch: 1 }, { generation: 72 }, { rendered: 0 }, { width: 0 }]) {
    Object.assign(metrics, liveMetrics(), changes);
    session.displayState(bad);
    session.readVideo();
    assert.equal(session.firstFrame, false);
  }
  Object.assign(metrics, liveMetrics());
  session.cursorTargetOs = 'win';
  session.displayState(bad);
  session.readVideo();
  assert.equal(session.firstFrame, false);
  Object.assign(session, { cursorTargetOs: 'mac', watch: true });
  session.displayState(goodList());
  session.readVideo();
  assert.equal(session.firstFrame, true);
  assert.equal(session.sendInput(mouse), false);
  assert.equal(session.ownedMacToolsAllowed, false);
});

function pcRebind() {
  const leases = [], timers = [], metrics = liveMetrics();
  const ctx = setup(undefined, {
    pcHost: { supported: true }, videoStatus: videoState, videoMetrics: () => JSON.stringify(metrics),
    setTimeout(fn,ms) { timers.push({fn,ms}); return timers.length; }, clearTimeout() {},
    updateVideoSurface(gen, id) { leases.push([gen, id]); metrics.rendered = 0; return true; },
  });
  Object.assign(ctx.session, { peer: true, answered: true, legacyEverFrame: true, primaryAttached: true,
    displayEpoch: 2, pcAccount: 'account', pcTarget: key, pcSlot: 0, surface: 'surface', surfaceOwner: 9 });
  Object.assign(ctx.page, { screenOwner: 9, joining: true, syncScreenOn() {},
    surfaceController: { getXComponentSurfaceId: () => 'second' } });
  return { ...ctx, leases, timers, metrics };
}

test('PC page rebinds its own decoder, waits for the new render and ignores expired deadlines', async () => {
  const { session, page, leases, timers, metrics, calls, diag } = pcRebind();
  const run = session.generation;
  page.onSurfaceDestroyed();
  assert.equal(session.isClosing, false);
  assert.equal(session.sendInput(mouse), false);
  assert.equal(session.setSurface('foreign', 10), false);
  assert.equal(session.setSurface('preview'), false);
  page.onSurfaceLoaded();
  timers[0].fn();
  await session.chain;
  session.readVideo();
  assert.equal(session.firstFrame, false);
  metrics.generation = 72; metrics.rendered = 18;
  session.readVideo();
  assert.equal(session.firstFrame, false);
  metrics.generation = 73;
  session.readVideo();
  assert.equal(session.firstFrame, true);
  assert.equal(session.rebindingSurface, false);
  timers[1].fn();
  assert.equal(session.generation, run);
  assert.deepEqual(leases, [[73,''],[73,'second']]);
  assert.ok(calls.some(c => c.op === 'peer_video_request'));
  assert.equal(calls.some(c => c.op === 'session_cancel' || c.op === 'join'), false);
  assert.match(diagnosticText(diag), /surface_destroy[\s\S]+surface_rebind[\s\S]+surface_frame/);
});

test('PC rebind checks the lease at the 10s deadline even when the peer poll is delayed',async()=>{
  for (const rendered of [18,0]) {
    const {session,page,timers,metrics,diag}=pcRebind();
    page.onSurfaceDestroyed();
    page.onSurfaceLoaded();
    assert.deepEqual(timers.map(t=>t.ms),[5000,10000]);
    session.readVideo();
    metrics.rendered=rendered;
    timers[1].fn();
    assert.equal(session.isClosing,rendered===0);
    if(rendered){
      assert.equal(session.firstFrame,true);
      assert.equal(session.rebindingSurface,false);
    }else{
      await session.cleanupTask;
      assert.match(diagnosticText(diag),/cancel source=surface_timeout/);
    }
    await session.chain;
  }
});

test('PC can reattach before CONTROL opens and a missing stats sample cannot expire a reattached surface', async () => {
  const { session, page, timers, metrics, calls } = pcRebind();
  Object.assign(session, { controlOpen: false, legacyEverFrame: false, firstFrame: false });
  page.onSurfaceDestroyed();
  page.onSurfaceLoaded();
  assert.equal(session.rebindingSurface, true);
  assert.equal(calls.some(c => c.op === 'peer_video_request'), false);
  session.controlOpen = true;
  metrics.rendered = null;
  session.readVideo();
  timers[1].fn();
  assert.equal(session.isClosing, false);
  metrics.rendered = 1;
  session.readVideo();
  assert.equal(session.firstFrame, true);
  assert.equal(session.rebindingSurface, false);
  await session.chain;
});

test('an explicit no-active-peer metrics reply is a disconnect even if the optional center update throws',async()=>{
  const {session,calls}=setup(c=>c.op==='peer_metrics'?{error:'no_active_peer'}:undefined,{
    videoMetrics:()=>JSON.stringify(liveMetrics()),center:{updateConnection(){throw Error('stats unavailable');}},
  });
  Object.assign(session,{peer:true,answered:true,cursorTargetOs:'mac',legacyEverFrame:true});
  await session.readMetrics();
  assert.equal(session.lastFailure,'peer_failed');
  assert.equal(calls.filter(c=>c.op==='session_cancel').length,1);
});

test('unexpected native decoder release still closes when optional metrics fail',async()=>{
  const {session,calls}=setup(c=>c.op==='peer_poll'?{controlOpen:true}:undefined,{
    videoStatus:()=>'{"released":true,"running":false,"error":0}',videoMetrics:()=>'invalid',
  });
  Object.assign(session,{peer:true,answered:true,cursorTargetOs:'mac',legacyEverFrame:true});
  session.pollTick(session.generation);
  await session.chain;
  assert.equal(session.lastFailure,'video/native_released');
  assert.equal(calls.filter(c=>c.op==='session_cancel').length,1);
});

test('PC surface guard excludes preview and lock sessions and leaves detached render slots independent', async () => {
  for (const flow of [{detailOwner: 1}, {directLockIntent: true}]) {
    const { session, page, leases } = pcRebind();
    Object.assign(session, flow);
    page.onSurfaceDestroyed();
    assert.equal(session.isClosing, true);
    assert.deepEqual(leases, []);
    await session.cleanupTask;
  }
  let closed = false;
  const { session, page } = setup(undefined, { pcHost: { supported: true }, detached: { hasPane: () => true } });
  Object.assign(session, { surface: 'surface', multi: {}, closeMultiPrimary() { closed = true; } });
  page.syncScreenOn = () => {};
  page.onSurfaceDestroyed();
  assert.equal(closed, true);
  assert.equal(session.isClosing, false);
  assert.equal(session.rebindingSurface, false);
});

test('PC detach timeout, account switch, logout and real exits invalidate all pending surface callbacks', async () => {
  for (const source of ['surface_timeout', 'account_switch', 'logout', 'page_pop', 'window_close']) {
    const { session, page, timers, view, leases, diag, calls } = pcRebind();
    page.onSurfaceDestroyed();
    if (source === 'surface_timeout') timers[0].fn();
    else if (source === 'account_switch' || source === 'logout') {
      if (source === 'logout') view.loggedIn = false;
      else view.wallpaperAccountKey = 'other';
      session.checkPcAccount();
    } else if (source === 'page_pop') {
      Object.assign(page, { dialog: { close() {} }, mic: { observe() {}, dispose() {} }, clearProxyPaste() {},
        clearToolsTimer() {}, closeTerminal() {}, stopGamepad() {}, releasePageBindings() {} });
      page.aboutToDisappear();
    } else session.cancel('user_disconnect',source);
    assert.equal(session.isClosing, true);
    page.onSurfaceLoaded();
    await session.cleanupTask;
    timers[0].fn();
    assert.equal(session.rebindingSurface, false);
    assert.deepEqual(leases, [[73,'']]);
    assert.equal(calls.filter(c => c.op === 'session_cancel').length, 1);
    assert.ok(diagnosticText(diag).includes('cancel source=' + source));
  }
});

test('exit sources survive real cancellation and each page action is wired separately', async () => {
  const entry = source('../entryability/EntryAbility.ets');
  assert.match(entry, /session.cancel\('user_disconnect','window_close'\)/);
  assert.match(source('DetachedCoordinator.ets'), /!this.hasPane\(\).*'detached_last_close'/);
  assert.match(desktop, /onBackPress\(\).*requestExit\('back_button'\)/);
  assert.match(desktop, /onDisconnect:.*requestExit\('toolbar_disconnect'\)/);
  assert.match(desktop, /bindRemoteClose\(.*requestExit\('titlebar_close'\)/);
  assert.match(desktop, /id\('cancelConnection'\).*leave\('waiting_back'\)/);
  for (const source of ['back_button', 'toolbar_disconnect', 'titlebar_close', 'waiting_back', 'detached_last_close',
    'live_preview_blur', 'lock_screen']) {
    const { session, diag } = setup();
    if (source === 'live_preview_blur' || source === 'lock_screen') {
      Object.assign(session, { detailOwner: 1, detailLock: source === 'lock_screen', windowActive: false });
      await session.cancelDetailSession(1);
    } else await session.cancel('user_disconnect', source);
    assert.ok(diagnosticText(diag).includes('cancel source=' + source));
  }
});

test('Mac capture conflicts revoke queued input until the matching inventory epoch is rendered', async () => {
  const metrics = liveMetrics();
  let display = { ...goodList(), selectedScreen: 7, currentReported: 7, changeKind: 'transport' };
  const { session, calls } = setup(c => c.op === 'peer_metrics' ? sampleNetwork(display) : undefined,
    { videoStatus: videoState, videoMetrics: () => JSON.stringify(metrics), center: { sample() {} } });
  Object.assign(session, { peer: true, answered: true, cursorTargetOs: 'mac', peerGeneration: 8 });
  session.displayState(display);
  session.readVideo();
  assert.ok(session.sendInput(mouse));
  display = { ...display, captureReported: 8, trackAmbiguous: true, inputBlocked: true,
    rejectedInventories: 1, lastInventoryRejection: 'screen_track_ambiguous' };
  session.displayState(display);
  await session.chain;
  assert.equal(calls.filter(c => c.op === 'peer_input').length, 0);
  session.readVideo();
  assert.equal(session.sendInput(mouse), false);
  display = { ...display, trackAmbiguous: false, selectedScreen: 8, currentReported: 8, displayEpoch: 3 };
  metrics.videoEpoch = 3;
  await session.sampleMetrics(session.epoch);
  session.readVideo();
  assert.equal(session.sendInput(mouse), false);
  metrics.renderedEpoch = 3;
  display.inputBlocked = false;
  await session.sampleMetrics(session.epoch);
  session.readVideo();
  assert.ok(session.sendInput(mouse));
  await session.chain;
  const sent = calls.filter(c => c.op === 'peer_input');
  assert.equal(sent.length, 1);
  assert.equal(sent[0].displayEpoch, 3);
  assert.equal(sent[0].rejectedInventories, 1);
});

test('Mac rejected types and failed or ambiguous super exits keep input locked without a client fallback', async () => {
  for (const state of [
    { ...badList('screen_type_missing'), inventorySummary: { screenCount: 2, missingType: 2 } },
    ...['error', 'pending'].map(status => ({ ...goodList(), selectedScreen: null, changeKind: 'switch',
      inputBlocked: true, displayError: 'screen_removed', superScreen: { state: status, seq: 52, enter: false },
      basicInputOnly: status === 'error', trackAmbiguous: status === 'pending',
      screens: [{ id: 7, screenType: 0, primary: true, videoTrackIndex: 0 },
        ...(status === 'pending' ? [{ id: 8, screenType: 0, videoTrackIndex: 0 }] : [])] }))
  ]) {
    const { session, calls } = setup(undefined, { videoStatus: videoState, videoMetrics: () => JSON.stringify(liveMetrics()) });
    Object.assign(session, { peer: true, answered: true, cursorTargetOs: 'mac', peerGeneration: 8,
      latestDisplay: state, controlEcho: true, macTools: true });
    session.displayState(state);
    session.readVideo();
    assert.equal(session.sendInput(mouse), false);
    if (state.superScreen) {
      assert.equal(session.advancedAllowed({ op: 'peer_advanced', event: { action: 'switch_screen', id: 7 } }), false);
    }
    await session.chain;
    assert.ok(!calls.some(c => c.op === 'peer_advanced' || c.op === 'peer_input'));
  }
});

test('Mac exit-only request without a frame remains room-bound and never enables input', async () => {
  const display = { ...goodList(), inputBlocked: true, superScreenActive: true, superScreenExitOnly: true,
    displayError: 'screen_removed', changeKind: 'switch', screens: [{ id: 9, screenType: 2 }] };
  const { session, calls } = setup(() => ({ ...display, superScreen: { state: 'pending', enter: false } }));
  Object.assign(session, { peer: true, peerGeneration: 73, cursorTargetOs: 'mac', macTools: true, controlEcho: true,
    windowActive: true, firstFrame: false, displayBlocked: true, latestDisplay: display, releaseInputs() {} });
  const exit = { op: 'peer_advanced', event: { action: 'super_screen', enter: false, confirmed: true } };
  const stale = session.advancedCommand(exit);
  session.peerGeneration++;
  assert.equal(JSON.parse(await stale).error, 'session_changed');
  assert.equal(calls.length, 0);
  assert.equal(session.sendInput(mouse), false);
  await session.advancedCommand(exit);
  assert.deepEqual(calls, [{ ...exit, roomGeneration: 74 }]);
  assert.equal(session.displayBlocked, true);
  assert.equal(session.firstFrame, false);
  assert.equal(session.sendInput(mouse), false);
});

test('Mac first-frame wait leaves the first real Message 7 anomaly and its sanitized rows intact', () => {
  const warnings = [];
  const { diag, session } = setup(undefined, { hilog: { info() {}, warn(...args) { warnings.push(args); }, error() {} } });
  const row = { index: 1, screenType: null, primary: 1, track: null, current: true, name: 'opaque' };
  const ready = { screenCount: 2, screenTypes: [0, 0], screenRows: [row], trackZero: 1 };
  for (const first of [null, { summary: ready, reason: '', blocked: true }, { summary: ready, reason: 'none', blocked: true }]) {
    session.recordInventory(7, { inventorySummary: ready, firstInventoryAnomaly: first }, '', true);
    assert.doesNotMatch(diagnosticText(diag), /first_inventory_anomaly/);
    assert.equal(warnings.length, 0);
  }
  const bad = { ...ready, trackZero: 2, screenRows: [row, { ...row, index: 2, track: 0, current: false }] };
  session.recordInventory(7, { inventorySummary: ready,
    firstInventoryAnomaly: { summary: bad, reason: 'screen_track_ambiguous', blocked: true } }, 'screen_geometry_missing', true);
  assert.equal(warnings.length, 1);
  assert.match(JSON.stringify(warnings), /first_inventory_anomaly.*reason=screen_track_ambiguous/);
  const report = diagnosticText(diag);
  assert.match(report, /first_inventory_anomaly epoch=7 message=7 reason=screen_track_ambiguous blocked=1 .*track_zero=2 .*2:type=omitted\/primary=1\/track=0\/current=0\]/);
  assert.match(report, /last_inventory epoch=7 message=7 reason=screen_geometry_missing/);
  assert.doesNotMatch(report, /opaque/);
});

test('Mac inventory diagnostics bound screen data, deduplicate samples and cap changing reports', () => {
  const { diag } = setup();
  const row = { index: 1, screenType: null, primary: 1, track: -1, current: true };
  const info = { screenCount: 33, screenTypes: new Array(4096).fill(99), malformed: true,
    screenRows: new Array(4096).fill(row) };
  const before = diag.count();
  for (let i = 0; i < 500; i++) diag.addInventory(1, info, 'screen_inventory_limit', true);
  assert.equal(diag.count(), before + 1);
  assert.match(diagnosticText(diag), /screen_types=\[99(?:,99){31}\]/);
  const entries = diagnosticText(diag).match(/screen_rows=\[([^\]]+)\]/)[1].split(',');
  assert.equal(entries.length, 32);
  assert.equal(entries[0], '1:type=omitted/primary=1/track=-1/current=1');
  for (let i = 0; i < 500; i++) diag.addInventory(1, info, 'screen_inventory_limit', i % 2 === 0);
  assert.ok(diag.count() <= 80);
  assert.ok(diagnosticText(diag).length <= 16 * 1024);
});

test('first abnormal and last Message 7 survive missed samples, rollover, truncation, and clear safely', async () => {
  const secret = 'private-name token=hidden ' + [192,168,0,7].join('.') + ' ' + key;
  const clean = { screenCount: 1, screenTypes: [0], trackZero: 1, otherTracks: 0, currentOnZero: true,
    name: secret, id: key, current: secret,
    screenRows: [{ index: 1, screenType: null, primary: 1, track: null, current: true, name: secret }] };
  const first = { reason: 'screen_track_ambiguous', blocked: true,
    summary: { ...clean, screenCount: 2, screenTypes: [0, 0, secret], trackZero: 2,
      screenRows: [...clean.screenRows,
        { index: 2, screenType: secret, primary: secret, track: 32, current: secret, id: key }] } };
  const inventory = { inventorySummary: clean, inventoryReason: '', inventoryBlocked: false, firstInventoryAnomaly: first };
  for (const closed of [false, true]) {
    const { session, diag } = setup(c => c.op === 'peer_close' ? { inventoryDiagnostics: inventory } : undefined);
    Object.assign(session, { peer: true, cursorTargetOs: 'mac', epoch: 8 });
    if (closed) await session.cancel('user_disconnect');
    else session.displayState({ ...goodList(), ...inventory });
    let text = diagnosticText(diag);
    assert.match(text, /first_inventory_anomaly epoch=8 message=7 reason=screen_track_ambiguous blocked=1 screens=2 screen_types=\[0,0,-1\]/);
    assert.match(text, /last_inventory epoch=8 message=7 reason=none blocked=0 screens=1/);
    assert.match(text, /first_inventory_anomaly [^\n]+ screen_rows=\[1:type=omitted\/primary=1\/track=omitted\/current=1,2:type=invalid\/primary=invalid\/track=invalid\/current=0\]/);
    assert.match(text, /last_inventory [^\n]+ screen_rows=\[1:type=omitted\/primary=1\/track=omitted\/current=1\]/);
    for (let i = 0; i < 100; i++) {
      diag.addInventory(9, { ...clean, screenCount: 33, screenTypes: Array(32).fill(255) }, 'screen_inventory_limit', !!(i % 2));
    }
    assert.equal(diag.count(), 80);
    text = diagnosticText(diag);
    assert.ok(text.length <= 16384 && text.includes('\n...\n'));
    assert.match(text, /first_inventory_anomaly epoch=8 message=7 reason=screen_track_ambiguous/);
    assert.match(text, /last_inventory epoch=9 message=7 reason=screen_inventory_limit blocked=1 screens=33/);
    assert.doesNotMatch(text, /private-name|hidden|192\.168|a{64}/);
    diag.clear();
    assert.doesNotMatch(diagnosticText(diag), /first_inventory_anomaly|last_inventory|message=7/);
  }
});

test('session diagnostics allow only fixed labels and numbers even for hostile input', () => {
  const { session, diag } = setup();
  const addresses = [[10,2,3,4],['010',0,0,1],[172,'016',5,7],[100,64,0,1],[192,168,2,9],[169,254,3,4]]
    .map(parts => parts.join('.'));
  const secret = 'token=hidden password=pw user' + '@example.net ' + key + ' ' + path.resolve('private', 'file') + ' ' + addresses[0];
  diag.addSession(1, 'cancel', secret);
  diag.addSession(1, secret, secret);
  diag.addSession(1, 'inventory_rejected', secret);
  diag.addInventory(1, { screenCount: secret, screenTypes: [secret, {}, 9999999, 99, 2], missingType: secret,
    missingTrack: secret, name: secret, current: secret, trackZero: secret, otherTracks: secret }, secret, false);
  diag.addContext(1, secret, secret);
  diag.addDecoder(1, -7, -8, 10, 9);
  diag.addDecoder(1, secret, secret, secret, secret, secret);
  diag.addTransport(1, secret, secret, secret, secret);
  for (const ip of addresses) {
    diag.addJoin(secret, { 'x-param-vn': ip, 'x-param-vc': secret }, 200, 10, secret, 1);
    assert.ok(!diagnosticText(diag).includes(ip));
  }
  for (const [target,role] of [['mac','assist'],['harmony','watch'],['win','filesOnly']]) {
    Object.assign(session, { selected: role==='assist'?'assistance':key, cursorTargetOs: target,
      harmonyTargetKey: target==='harmony'?key:'', watch: role==='watch', filesOnly: role==='filesOnly' });
    session.recordContext();
    assert.ok(diagnosticText(diag).includes('target_platform=' + target + ' role=' + role));
  }
  const report = diag.render(secret, secret, secret);
  assert.match(report, /buildTag=v1\.3\.0(?:\s|$)/);
  assert.match(report, /decoder_error code=-7 system=-8 decoded=10 rendered=9/);
  assert.match(report, /message=7 reason=unknown blocked=0 screens=-1 screen_types=\[-1,-1,-1,99,2\]/);
  assert.doesNotMatch(report, /hidden|token=|password=|example\.net|a{64}|private/);
  for (const ip of addresses) assert.ok(!report.includes(ip));
});

test('multi-video stats exceptions do not close a room or swallow an ICE disconnect',async()=>{
  let failed=false;
  const {session,diag,advanceTime}=setup(c=>c.op==='peer_poll'?
    {controlOpen:true,iceState:failed?'disconnected':'connected'}:undefined);
  Object.assign(session,{peer:true,answered:true,cursorTargetOs:'mac',multi:{
    async poll(){},snapshot(){return {streams:[],screens:[]};},log(){throw Error('bad optional stats');},seal(){},
    async dispose(){},
  }});
  session.pollTick(session.generation);
  await session.chain;
  assert.equal(session.isClosing,false);
  assert.equal(session.busy,true);
  assert.match(diagnosticText(diag),/stats_skipped reason=rtp_stats/);
  failed=true;
  advanceTime(1100);
  session.pollTick(session.generation);
  await session.chain;
  assert.equal(session.lastFailure,'peer_failed');
});

test('malformed or throwing optional stats never escape pollTick, genuine decoder errors still close', async () => {
  for (const failure of ['video_status','video_metrics','peer_metrics','loss','sample','video_stats','rtp_stats','display_frame']) {
    let broken = true;
    const fault = () => { throw new Error('private-stats'); };
    const ctx = setup(c => {
      if (c.op === 'peer_poll') return { controlOpen: true, mediaPackets: 10 };
      if (c.op === 'peer_metrics') {
        if (broken && failure === 'peer_metrics') fault();
        return { ...sampleNetwork(goodList()), loss: {lossPercent: broken && failure === 'loss'?'private-stats':null} };
      }
    }, {
      videoMetrics: () => broken && failure==='video_metrics'?'invalid':JSON.stringify(liveMetrics()),
      videoStatus: () => broken && failure==='video_status'?'invalid':videoState(),
      center: { sample() { if(broken && failure==='sample') fault(); },
        updateConnection() { if(broken && failure==='rtp_stats') fault(); } },
      hilog: { info(_,tag,fmt) { if(broken && failure==='video_stats' && fmt.startsWith('video_stats=')) fault(); },
        warn() {}, error() {} },
    });
    const { session, calls, diag } = ctx;
    Object.assign(session, { peer:true, answered:true, legacyEverFrame:true, displayEpoch:2, cursorTargetOs:'mac' });
    if (failure === 'display_frame') session.logDisplayFrame = () => { if (broken) fault(); };
    session.pollTick(session.generation);
    await session.chain;
    assert.match(diagnosticText(diag), /stats_skipped/, failure);
    assert.doesNotMatch(diagnosticText(diag), /private-stats|cancel source=/);
    assert.equal(session.busy, true);
    broken = false;
    ctx.advanceTime(1200);
    session.pollTick(session.generation);
    await session.chain;
    assert.equal(session.firstFrame, true);
    assert.equal(calls.some(c=>c.op==='session_cancel'), false);
  }
  const { session, diag } = setup(c => c.op==='peer_poll'?{controlOpen:true}:undefined,
    { videoStatus: ()=>'{"error":-8,"systemCode":-67,"decoded":12,"rendered":10}', videoMetrics: ()=>'bad' });
  Object.assign(session, { peer:true, answered:true });
  session.pollTick(session.generation);
  await session.chain;
  assert.match(diagnosticText(diag), /decoder_error code=-8 system=-67 decoded=12 rendered=10/);
  assert.match(diagnosticText(diag), /cancel source=video_failure/);
});

test('platform conflict before peer creation refreshes our participant and compensates leave once',async()=>{
  const events=[];
  const {session}=setup(command=>{
    if(command.op==='join')return {request:{id:23,url:'https://synthetic.invalid/',headers:{},body:''}};
    if(command.op==='join_response')return {roomJoined:true,error:'publisher_platform_mismatch'};
    if(command.op==='session_cancel'){
      assert.equal(command.allowLeaveRetry,true);events.push('cancel');
      return {leaveGeneration:77}; // No verified route yet. Do not send the installation ID.
    }
    if(command.op==='finish_leave'){
      assert.equal(command.leaveGeneration,77);
      if(!command.retry){assert.equal(command.acknowledged,true);events.push('confirmed');return {leaveConfirmed:true};}
      return {leaveRequest:{participantBinding:'registered_device'}};
    }
  },{
    client:{view:{wallpaperAccountKey:'a',loggedIn:true,refreshes:0,devices:[]},async refreshDevices(force,independent){
      assert.ok(force&&independent);this.view.refreshes++;events.push('refresh');return true;}},
    http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({
      request:async()=>({responseCode:200,result:'{}'}),destroy(){}})}
  });
  Object.assign(session,{busy:false,peer:false,prepareVideo:async()=>true,
    leaveOwnRoom:async req=>{events.push(req.participantBinding);return true;}});
  await session.joinConfirmed(key);
  assert.deepEqual(events,['refresh','cancel','refresh','registered_device','confirmed']);
  assert.equal(session.cloudCleanupUnconfirmed,false);
  assert.equal(session.roomJoined,false);
});

test('slow participant refresh waits for two distinct device-list responses and keeps compensation until the second',async()=>{
  const auth=source('AuthClient.ets');
  const Refresh=vm.runInNewContext(stripTypeScriptTypes(`(class {
    ${auth.slice(auth.indexOf('  async refreshDevices('),auth.indexOf('  async clearDeviceControl('))}
    ${auth.slice(auth.indexOf('  private devicesConfirmed()'),auth.indexOf('  private async execute('))}
  })`));
  const client=new Refresh(),events=[],pending=[];
  Object.assign(client,{epoch:0,ready:true,foreground:true,boot:async()=>{},
    view:{loggedIn:true,wallpaperAccountKey:'slow',devices:[],refreshes:0},
    execute:async()=>{
      client.epoch++;events.push('request');
      await new Promise(resolve=>pending.push(resolve));
      client.view.devicesUpdatedAtMs=Date.now();client.view.refreshes++;
    }});
  const {session}=setup(c=>{
    events.push(c.op);
    if(c.op==='session_cancel')return {leaveGeneration:80};
    if(c.op==='finish_leave')return c.retry?{leaveRequest:{participantBinding:'registered_device'}}:{leaveConfirmed:true};
  },{client:{view:client.view,refreshDevices:(...args)=>client.refreshDevices(...args)},
    setTimeout(fn,ms){if(ms===1200)queueMicrotask(fn);return 1;},clearTimeout(){}});
  Object.assign(session,{roomJoined:true,leaveOwnRoom:async r=>{events.push(r.participantBinding);return true;}});
  const existing=client.refreshDevices(true);
  await flush();
  const closing=session.cancel('publisher_platform_mismatch');
  await flush();
  assert.deepEqual(events,['request']);
  pending.shift()();await existing;await flush();
  assert.deepEqual(events,['request','request']);
  pending.shift()();await flush();
  assert.deepEqual(events,['request','request','session_cancel','request']);
  assert.equal(session.isClosing,true);
  pending.shift()();await closing;
  assert.equal(client.view.refreshes,3);
  assert.deepEqual(events.slice(4,6),['finish_leave','registered_device']);
  assert.equal(session.cloudCleanupUnconfirmed,false);
});

test('an unchanged list revision preserves the pending leave and reports cloud uncertainty on disconnect and 2002',async()=>{
  const calls=[];
  let fresh=false;
  const {session}=setup(command=>{
    calls.push(command.op);
    if(command.op==='session_cancel')return {leaveGeneration:75};
    if(command.op==='join')return {request:{id:1,url:'https://synthetic.invalid/',headers:{},body:''}};
    if(command.op==='join_response')return {joinCode:2002};
    if(command.op==='finish_leave')return {leaveUnconfirmed:true};
  },{client:{view:{wallpaperAccountKey:'a',loggedIn:true,refreshes:1,devices:[]},
    async refreshDevices(){if(fresh)this.view.refreshes++;return true;}},
    http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>( {
      request:async()=>({responseCode:200,result:'{}'}),destroy(){}})}});
  Object.assign(session,{roomJoined:true,refreshEndedRoom:async()=>{},prepareVideo:async()=>true});
  await session.cancel('user_disconnect');
  assert.match(session.text,/云端清理未确认/);assert.doesNotMatch(session.text,/资源已释放/);
  assert.equal(session.pendingLeaveGeneration,75);
  assert.equal(calls.includes('finish_leave'),false);
  fresh=true;
  Object.assign(session,{selected:key,cursorTargetOs:'mac'});
  await session.joinConfirmed(key);
  assert.ok(calls.indexOf('finish_leave')>=0&&calls.indexOf('finish_leave')<calls.indexOf('join'));
  assert.match(session.text,/云端清理未确认.*2002/);
  assert.equal(session.pendingLeaveGeneration,75);
  assert.doesNotMatch(session.text,/其他设备控制/);
});

for(const failedPost of [false,true]){
  test('a third refresh recovers the same leave generation after '+(failedPost?'failed HTTP':'two ambiguous lists'),async()=>{
    const events=[];
    const view={wallpaperAccountKey:'owner',loggedIn:true,refreshes:0,devices:[]};
    const {session}=setup(c=>{
      if(c.op==='session_cancel'&&view.refreshes===1)return {roomJoined:true,leaveGeneration:91};
      if(c.op==='finish_leave'){
        assert.equal(c.leaveGeneration,91);
        if(!c.retry){
          assert.equal(c.acknowledged,true);events.push('ack');return {leaveConfirmed:true};
        }
        events.push('bind'+view.refreshes);
        if(!failedPost&&view.refreshes===2)return {leaveUnconfirmed:true};
        return {leaveRequest:{participantBinding:'registered_device',route:view.refreshes}};
      }
      if(c.op==='join'){events.push('join');return {request:{id:3,url:'https://synthetic.invalid/',headers:{},body:''}};}
      if(c.op==='join_response')return {joinCode:2002};
    },{client:{view,async refreshDevices(force,independent){
      assert.ok(force&&independent);events.push('refresh'+(++view.refreshes));return true;
    }},http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({
      request:async()=>({responseCode:200,result:'{}'}),destroy(){}})}});
    Object.assign(session,{roomJoined:true,prepareVideo:async()=>true,refreshEndedRoom:async()=>{},
      leaveOwnRoom:async req=>{events.push('post'+req.route);return req.route===3;}});
    await session.cancel('user_disconnect');
    assert.equal(session.pendingLeaveGeneration,91);
    assert.equal(session.cloudCleanupUnconfirmed,true);
    assert.deepEqual(events,['refresh1','refresh2','bind2',...(failedPost?['post2']:[])]);
    Object.assign(session,{selected:key,cursorTargetOs:'mac'});
    await session.joinConfirmed(key);
    assert.deepEqual(events.slice(-5),['refresh3','bind3','post3','ack','join']);
    assert.equal(session.pendingLeaveGeneration,undefined);
    assert.equal(session.cloudCleanupUnconfirmed,false);
  });
}

for(const outcome of ['success','failure','timeout','missing native ACK']){
  test('cancel during in-flight reconnect leave blocks another clear and join until '+outcome,async()=>{
    const events=[];
    const ok={responseCode:200,result:'{"code":0}'};
    let complete,expire;
    const {session,view,calls}=setup(c=>{
      if(c.op==='finish_leave'){
        if(!c.retry){
          if(outcome==='missing native ACK'&&view.refreshes===1){events.push('unconfirmed');return {};}
          events.push('ack');return {leaveConfirmed:true};
        }
        events.push('sign');
        return {leaveRequest:{url:'https://synthetic.invalid/leave',headers:{},body:'',participantBinding:'registered_device'}};
      }
      if(c.op==='join'){events.push('join');return {error:'test_end'};}
    },{
      http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({
        request(){events.push('post');return complete?Promise.resolve(ok):new Promise(resolve=>{complete=resolve;});},
        destroy(){events.push('destroy');}
      })},
      setTimeout(fn,ms){if(ms===2200)expire=fn;return 1;},clearTimeout(){}
    });
    Object.assign(session,{busy:false,unconfirmedAccount:'account',unconfirmedTarget:key,pendingLeaveGeneration:93,
      prepareVideo:async()=>true,refreshEndedRoom:async()=>{}});
    const reconnect=session.joinConfirmed(key);
    await flush();
    assert.deepEqual(events,['sign','post']);
    const exit=session.cancel('user_disconnect');
    await flush();
    const selected=await session.select(key);
    const concurrent=session.joinConfirmed(key);
    await flush();
    assert.deepEqual(events,['sign','post']);
    assert.equal(selected,false);
    assert.equal(session.isClosing,true);
    assert.equal(session.cancel(),exit);
    assert.equal(view.refreshes,1);
    if(outcome==='timeout')expire();
    else complete(outcome==='failure'?{responseCode:503,result:'{}'}:ok);
    await Promise.all([exit,reconnect,concurrent]);
    assert.equal(session.isClosing||session.busy,false);
    const confirmed=outcome==='success';
    const first=['sign','post','destroy',...(outcome==='missing native ACK'?['unconfirmed']:[])];
    assert.deepEqual(events,[...first,...(confirmed?['ack']:[])]);
    assert.equal(session.pendingLeaveGeneration,confirmed?undefined:93);
    assert.equal(session.cloudCleanupUnconfirmed,!confirmed);
    assert.equal(await session.select(key),true);
    await session.joinConfirmed(key);
    if(outcome==='timeout'){complete(ok);await flush();}
    assert.equal(view.refreshes,confirmed?1:2);
    assert.deepEqual(events,[...first,...(confirmed?[]:['sign','post','destroy']),'ack','join']);
    const acks=calls.filter(c=>c.op==='finish_leave'&&!c.retry);
    assert.equal(acks.length,outcome==='missing native ACK'?2:1);
    assert.ok(acks.every(c=>c.leaveGeneration===93&&c.acknowledged===true));
    assert.equal(session.pendingLeaveGeneration,undefined);
  });
}

test('a busy assistance request only attributes a pending leave to the same known partner',async()=>{
  let partner;
  const {session}=setup(c=>{
    if(c.op==='assist_join'){
      partner=c.connectId;
      return {assistanceTarget:partner==='unknown'?undefined:'assistance:'+partner,
        request:{id:1,url:'https://synthetic.invalid/',headers:{},body:''}};
    }
    if(c.op==='join_response')return initial?{roomJoined:true,error:'publisher_platform_mismatch'}:{joinCode:2002};
  },{http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({
    request:async()=>({responseCode:200,result:'{}'}),destroy(){}})}});
  let initial=true;
  Object.assign(session,{busy:false,selected:'',prepareVideo:async()=>true});
  for(const id of ['first','second','unknown','first']){
    assert.equal(session.prepareAssistance(id,'fixture'),true);
    await session.joinAssistance();
    assert.equal(session.assistancePending,false);
    assert.equal(session.unconfirmedTarget,'');
    assert.equal(session.cloudCleanupUnconfirmed,false);
    assert.doesNotMatch(session.text,/云端清理|刷新设备列表/);
    if(initial){assert.match(session.text,/协助设备平台未确认/);}
    else if(id==='first'){assert.match(session.text,/上次协助可能尚未结束.*2002/);}
    else{assert.match(session.text,/协助设备暂时忙碌.*2002/);assert.doesNotMatch(session.text,/云端清理|其他设备控制|接管/);}
    initial=false;
  }
});

test('an owned installation ACK needs a fresh explicit empty participant list',async()=>{
  for(const list of [[],undefined,['other']]){
    const finish=[];
    const {session,view}=setup(c=>{
      if(c.op==='session_cancel')return {roomJoined:true,leaveGeneration:10,leaveRequest:{participantBinding:'unobserved'}};
      if(c.op==='finish_leave'){finish.push(c.retry);return {leaveConfirmed:!c.retry};}
    });
    view.devices=[{key,participants:list}];
    Object.assign(session,{roomJoined:true,leaveOwnRoom:async()=>true,refreshEndedRoom:async()=>{}});
    await session.cancel();
    const empty=list?.length===0;
    assert.deepEqual(finish,[!empty]);
    assert.equal(session.cloudCleanupUnconfirmed,!empty);
    assert.equal(session.text.includes('资源已释放'),empty);
  }
});

test('a late accepted assistance room with no native route is a signal-only exit',async()=>{
  const {session}=setup(c=>c.op==='session_cancel'?{roomJoined:true}:undefined);
  Object.assign(session,{selected:'assistance',roomJoined:false,peer:false});
  await session.cancel();
  assert.equal(session.cloudCleanupUnconfirmed,false);
  assert.doesNotMatch(session.text,/云端清理|刷新设备列表|资源已释放/);
});

test('assistance without publisher metadata still sends signal disconnect and surfaces send failure',async()=>{
  for(const sent of [true,false]){
    const {session}=setup(c=>c.op==='session_cancel'?{roomJoined:true,actions:[{kind:'text',text:'41'}]}:undefined);
    const messages=[];
    Object.assign(session,{selected:'assistance',roomJoined:true,ws:{async send(text){messages.push(text);return sent;}},
      closeSocket:async()=>{}});
    await session.cancel('user_disconnect');
    assert.deepEqual(messages,['41']);
    assert.equal(session.cloudCleanupUnconfirmed,false);
    assert.doesNotMatch(session.text,/云端清理|刷新设备列表|资源已释放/);
    assert.equal(session.text.includes('协助退房未确认'),!sent);
  }
});

for (const result of ['ack', 'http failure', 'io failure', 'timeout', 'verified leave']) {
  test('HTTPS polling assistance cancellation waits for the disconnect POST: ' + result, async () => {
    const verified = result === 'verified leave';
    const requests = [];
    const timers = new Map();
    let timerId = 0;
    const {session, calls, view} = setup(c => c.op === 'session_cancel' ? {
      roomJoined:true, assistanceLeave:true,
      leaveRequest:verified ? {participantBinding:'confirmed'} : undefined,
      actions:[{kind:'text', text:'41'}, {kind:'close'}],
    } : undefined, {
      setTimeout(fn, delay) { timers.set(++timerId, {fn, delay}); return timerId; },
      clearTimeout(id) { timers.delete(id); },
    });
    let leaves = 0;
    Object.assign(session, {
      selected:'assistance', roomJoined:true, pollingUrl:'wss://synthetic.invalid/', pollingToken:'synthetic',
      leaveOwnRoom:async () => { leaves++; return true; },
      createPollingTransport:() => ({
        request(req) {
          const task = {...Promise.withResolvers(), req, aborted:false, abort() { this.aborted = true; }};
          requests.push(task);
          return task;
        },
      }),
    });
    session.startPollingSignaling(session.epoch);
    const polling = session.pollingClient;
    requests[0].resolve({status:200, body:'0{"sid":"synthetic"}'});
    await flush();
    assert.equal(polling.isOpen, true);
    const pendingGet = requests[1];
    assert.equal(pendingGet.req.method, 'GET');
    if (!verified) assert.equal(polling.sendText('40'), true);
    const closing = session.cancel('user_disconnect');
    assert.equal(session.cancel(), closing);
    pendingGet.resolve({status:200, body:'1'});
    await flush();
    assert.equal(polling.isOpen, true);
    assert.equal(polling.sendText('late'), false);
    assert.equal(leaves, verified ? 1 : 0);
    assert.equal(view.refreshes, 0);
    assert.equal(calls.filter(c => c.op === 'session_cancel').length, 1);
    if (verified) {
      assert.equal(requests.length, 2);
      const wait = [...timers.values()].find(t => t.delay === 300);
      assert.ok(wait);
      wait.fn();
    } else {
      assert.equal(requests.length, 3);
      assert.equal(requests[2].req.body, '40');
      requests[2].resolve({status:200, body:'ok'});
      await flush();
      const post = requests[3];
      assert.equal(post.req.method, 'POST');
      assert.equal(post.req.body, '41');
      assert.equal(session.closing, true);
      assert.equal(polling.isActive, true);
      assert.equal(post.aborted, false);
      const deadline = [...timers.values()].find(t => t.delay === 2000);
      assert.ok(deadline);
      if (result === 'timeout') deadline.fn();
      else if (result === 'io failure') post.reject(new Error('synthetic'));
      else post.resolve({status:result === 'ack' ? 200 : 503, body:'ok'});
    }
    await closing;
    assert.equal(session.closing, false);
    assert.equal(session.pollingSig, false);
    assert.equal(session.pollingClient, undefined);
    assert.equal(polling.isActive, false);
    assert.deepEqual([polling.sid, polling.token, polling.baseUrl, session.pollingToken, session.pollingUrl], ['', '', '', '', '']);
    assert.equal([...timers.values()].some(t => t.delay === 2000), false);
    if (result === 'timeout') {
      assert.equal(requests[3].aborted, true);
      requests[3].resolve({status:200, body:'ok'});
      await flush();
    }
    assert.equal(requests.length, verified ? 2 : 4);
    assert.equal(session.cloudCleanupUnconfirmed, false);
    assert.doesNotMatch(session.text, /云端清理|刷新设备列表/);
    const failed = !verified && result !== 'ack';
    assert.equal(session.assistanceLeaveMessage.includes('协助退房未确认'), failed);
    assert.equal(session.text.includes('协助退房未确认'), failed);
  });
}

test('verified assistance POST failure stays visible without replacing an owned pending leave',async()=>{
  const {session}=setup(c=>c.op==='session_cancel'?{roomJoined:true,leaveGeneration:7,
    leaveRequest:{participantBinding:'confirmed'}}:c.op==='finish_leave'?{leaveRequest:{participantBinding:'unobserved'}}:undefined);
  let attempts=0;
  Object.assign(session,{roomJoined:true,selected:'assistance',assistanceTarget:'assistance:known',
    unconfirmedAccount:'account',unconfirmedTarget:key,pendingLeaveGeneration:6,
    leaveOwnRoom:async()=>{attempts++;return false;}});
  await session.cancel('user_disconnect');
  assert.equal(attempts,1,'never POST an unverified retry');
  assert.match(session.assistanceLeaveMessage,/协助退房未确认/);
  assert.match(session.text,/协助退房未确认/);
  assert.doesNotMatch(session.text,/云端清理|刷新设备列表|资源已释放/);
  assert.equal(session.cloudCleanupUnconfirmed,true);
  assert.equal(session.pendingLeaveGeneration,6);
  assert.equal(session.unconfirmedTarget,key);
});

test('assistance compensation reuses its own verified participant without an owned-list refresh',async()=>{
  const {session}=setup(c=>c.op==='session_cancel'?{leaveRequest:{participantBinding:'registered_device'},assistanceLeave:true,leaveGeneration:2}:
    c.op==='finish_leave'?(c.retry?{leaveRequest:{participantBinding:'registered_device'}}:{leaveConfirmed:true}):undefined);
  let sends=0,refreshes=0;
  Object.assign(session,{roomJoined:true,selected:'assistance',refreshParticipant:async()=>{refreshes++;return false;},
    leaveOwnRoom:async()=>++sends===2});
  await session.cancel();
  assert.equal(refreshes,0);assert.equal(sends,2);assert.equal(session.cloudCleanupUnconfirmed,false);
});

test('H264 busy retry stops the old renderer and reselects the same target before joining',async()=>{
  const events=[];
  let request=0,release;
  const {session}=setup(command=>{
    events.push(command.op);
    if(command.op==='join')return {request:{id:++request,url:'https://synthetic.invalid/',headers:{},body:''}};
    if(command.op==='join_response')return request===1?{joinCode:2002,error:'remote_session_busy'}:{joinPassed:true};
    if(command.op==='select_device'){assert.equal(command.deviceKey,key);return {selectionValid:true,macTarget:true,harmonyHost:false};}
  },{
    setTimeout(fn,delay){if(delay===600)queueMicrotask(fn);return 1;},clearTimeout(){},
    stopVideo(){events.push('stop');release();},
    http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({
      request:async()=>({responseCode:200,result:'{}'}),destroy(){}})}
  });
  Object.assign(session,{busy:false,cursorTargetOs:'mac',readVideo(){},apply:async()=>{},startTimer(){},
    prepareVideo:async()=>{
      if(!session.videoSettled)throw Error('previous decoder still running');
      events.push('prepare');session.videoSettled=false;
      session.videoTask=new Promise(resolve=>{release=()=>{session.videoSettled=true;resolve('done');};});return true;
    }});
  await session.joinConfirmed(key,true);
  assert.deepEqual(events,['prepare','join','join_response','stop','select_device','prepare','join','join_response']);
  assert.equal(session.hevcJoin2002Retries,1);
  release();
});

for(const changed of ['macTarget','harmonyHost']){
  test('HEVC downgrade refuses a change in '+changed,async()=>{
    const {session}=setup(c=>c.op==='select_device'?{selectionValid:true,macTarget:false,harmonyHost:false,[changed]:true}:undefined);
    let joins=0;
    Object.assign(session,{roomCodec:2,videoCodecPreference:0,joinConfirmed:async()=>{joins++;}});
    assert.equal(await session.retryUnsupportedHevc(session.epoch),true);
    assert.equal(joins,0);assert.equal(session.selected,'');assert.equal(session.lastFailure,'device_selection_changed');
  });
  test('H264 2002 retry refuses a change in '+changed,async()=>{
    let joins=0;
    const {session}=setup(c=>{
      if(c.op==='join')return {request:{id:++joins,url:'https://synthetic.invalid/',headers:{},body:''}};
      if(c.op==='join_response')return {joinCode:2002};
      if(c.op==='select_device')return {selectionValid:true,macTarget:false,harmonyHost:false,[changed]:true};
    },{setTimeout(fn,ms){if(ms===600)queueMicrotask(fn);return 1;},clearTimeout(){},
       http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({
         request:async()=>({responseCode:200,result:'{}'}),destroy(){}})}});
    Object.assign(session,{busy:false,prepareVideo:async()=>true});
    await session.joinConfirmed(key,true);
    assert.equal(joins,1);assert.equal(session.lastFailure,'device_selection_changed');
  });
}

test('Mac peer_start forwards only the generation that delivered the signal config',async()=>{
  const {session,calls}=setup(c=>c.op==='peer_start'?{offer:'v=0'}:undefined);
  const accepted={peerConfig:{iceServers:[]},roomGeneration:37};
  await session.apply(accepted,session.generation-1);
  assert.equal(calls.length,0);
  await session.apply(accepted,session.generation);
  const start=calls.find(c=>c.op==='peer_start');
  assert.equal(start.roomGeneration,37);
  assert.deepEqual(start.config,accepted.peerConfig);
});

test('the watch button synchronously revokes before the first release even with a blocked Up',async()=>{
  const events=[];
  let resume,watch;
  const {session,page}=setup(undefined,{
    revokeNativeClipboard(room,rev){events.push(['revoke',room,rev]);return true;},
    center:{apply(request){watch=session.setting(request);}},
    async invokeNative(raw){
      const c=JSON.parse(raw);events.push([c.op,c.revokeClipboard]);
      if(c.op==='peer_release_all')await new Promise(resolve=>{resume=resolve;});
      return c.op==='peer_setting'?'{"localApplied":true,"watch":true}':'{}';
    }
  });
  Object.assign(session,{cursorTargetOs:'mac',peer:true,peerGeneration:37});
  Object.assign(page,{controlEnabled:true,watching:()=>false,safeReset(){session.releaseInputs();}});
  page.beginWatch();
  assert.deepEqual(events,[['revoke',37,1]]);
  await flush();
  assert.deepEqual(events[1],['peer_release_all',true]);
  assert.ok(JSON.parse(await session.advancedCommand({op:'peer_clipboard',event:{action:'peek'}})).error);
  resume();await watch;
  assert.equal(events.filter(e=>e[0]==='peer_release_all').length,1);
});

test('clipboard disable bypasses a full queue and invalidates older listen/send even while native Up waits',async()=>{
  const revisions=[];
  let resume;
  const {session,calls}=setup(undefined,{revokeNativeClipboard(room,rev){revisions.push([room,rev]);return true;}});
  Object.assign(session,{peer:true,peerGeneration:23,cursorTargetOs:'mac',chain:new Promise(resolve=>{resume=resolve;})});
  const queued=Array.from({length:8},(_,i)=>session.advancedCommand({op:'peer_clipboard',event:{action:i%2?'listen':'send'}}));
  assert.equal(session.advancedPending,8);
  const disabled=await session.advancedCommand({op:'peer_clipboard',event:{action:'disable'}});
  assert.deepEqual(JSON.parse(disabled),{listening:false,persistent:false});
  assert.deepEqual(revisions,[[23,1]]);assert.equal(calls.length,0);
  resume();await Promise.all(queued);await session.chain;
  assert.deepEqual(calls.map(c=>c.event.action),['disable']);
  assert.equal(calls[0].roomGeneration,23);assert.equal(calls[0].clipboardRevision,1);
  const cancel=session.cancel();
  assert.deepEqual(revisions.at(-1),[23,2]);
  await cancel;
});

test('unconfirmed native revocation fails closed instead of reporting cleared',async()=>{
  const {session}=setup(undefined,{revokeNativeClipboard:()=>false});
  Object.assign(session,{peer:true,peerGeneration:5,cursorTargetOs:'mac'});
  const reply=JSON.parse(await session.advancedCommand({op:'peer_clipboard',event:{action:'disable'}}));
  assert.equal(reply.error,'clipboard_revoke_failed');
  await session.cleanupTask;
  assert.equal(session.busy,false);
});

test('assistance and read-only roles cannot read or write clipboard data on either platform',async()=>{
  for(const cursorTargetOs of ['mac','windows']){
    for(const change of [{selected:'assistance'},{assistanceId:'id',assistanceCode:'code'},{watch:true},{filesOnly:true}]){
      const {session,calls}=setup();
      Object.assign(session,{cursorTargetOs,peer:true,peerGeneration:5},change);
      for(const action of ['peek','applied','listen','send','fallback']){
        const reply=await session.advancedCommand({op:'peer_clipboard',event:{action}});
        assert.ok(JSON.parse(reply).error,action);
      }
      assert.equal(calls.length,0);
    }
  }
});

test('watch entry revokes held input and rejects clipboard reads and sends before the next poll',async()=>{
  const {session,calls}=setup(c=>c.op==='peer_setting'?{localApplied:true,watch:c.event.enabled}:undefined);
  Object.assign(session,{cursorTargetOs:'mac',peer:true});
  const watch=session.setting({kind:'watch',enabled:true});
  assert.equal(session.watch,true);
  for(const action of ['listen','peek','send']){
    const result=await session.advancedCommand({op:'peer_clipboard',event:{action}});
    assert.ok(JSON.parse(result).error);
  }
  await watch;
  assert.deepEqual(calls.map(c=>c.op),['peer_release_all','peer_setting']);
  assert.equal(calls[0].revokeClipboard,true);
  assert.equal(session.sendInput(mouse),false);
  await session.setting({kind:'watch',enabled:false});
  assert.equal(session.watch,false);
});

test('Mac release and media teardown revoke clipboard before cloud leave',async()=>{
  const {session,calls}=setup();
  Object.assign(session,{cursorTargetOs:'mac',peer:true});
  session.setForeground(false);
  await session.chain;
  assert.ok(calls.some(c=>c.op==='peer_release_all'&&c.revokeClipboard===true));
  assert.ok(!calls.some(c=>c.op==='peer_microphone'));
  session.setForeground(true);
  await session.cancel('user_cancel');
  const last=calls.filter(c=>c.op==='peer_release_all').at(-1);
  assert.equal(last.revokeClipboard,true);
  assert.ok(calls.indexOf(last)<calls.findIndex(c=>c.op==='session_cancel'));
  const peer=fs.readFileSync(path.join(__dirname,'../rust/src/peer.rs'),'utf8');
  const watch=peer.slice(peer.indexOf('if e["kind"]=="watch"'),peer.indexOf('if e["kind"]=="watch"')+780);
  assert.match(watch,/p\.state\.hold\.stop\(\)[\s\S]*clipboard\.lock\(\)\.unwrap\(\)\.disable\(\)[\s\S]*if !p\.mac_target \{let _=microphone/);
  assert.match(peer,/generation\.changed\(\)=>break,[\s\S]*?send_text_bytes\(&packet\)/);
  const input=peer.slice(peer.indexOf('async fn input('),peer.indexOf('async fn touch_send('));
  assert.match(input,/starts_hold\(&event,p\.mac_target\)\{transmit_one\(p,&InputEvent::Heartbeat,Some\(command\)\)\.await\?;\}[\s\S]*?transmit\(p,&event,Some\(command\)\)\.await\?;[\s\S]*?hold\.sent/);
  assert.match(peer,/if !\*held\.borrow_and_update\(\)[\s\S]*?held\.changed\(\)=>continue/);
  assert.match(peer,/Ice::Disconnected\|Ice::Failed\|Ice::Closed=>\{[\s\S]*?observed\.hold\.stop\(\)[\s\S]*?observed\.clipboard\.lock\(\)\.unwrap\(\)\.disable\(\)/);
  assert.match(peer,/p\.mac_target && p\.room_generation==generation[\s\S]*?p\.ending=true/);
});


test('Mac experimental display and multi-video require an owner while unrelated settings remain blocked', () => {
  const rustSource = name => fs.readFileSync(path.join(__dirname, '../rust/src', name), 'utf8');
  const sessionSource = rustSource('session.rs');
  const peer = rustSource('peer.rs');
  const center = rustSource('center.rs');
  const desktopPage = source('RemoteDesktop.ets');
  const panel = source('RemoteOperationsPanel.ets');
  const sessionClient = source('SessionClient.ets');
  assert.match(sessionSource, /Some\("peer_advanced"\) => matches!\(v\["event"\]\["action"\]\.as_str\(\),Some\("status"\|"switch_screen"\|"set_display_mode"\)\)/);
  const controls=rustSource('advanced_controls.rs');
  assert.match(sessionSource, /if owned_mac_operation\(v\) \{return role==MacRole::Desktop/);
  assert.ok(sessionSource.includes('let mac_owner=dev["platform"]==4&&!c.suspended&&v["watch"]!=true'));
  assert.ok(sessionSource.includes('let mac_tool_ok=mac_owner&&(mapping.is_some() || v["terminalOnly"]==true || v["catalogOnly"]==true || v["filesOnly"]==true)'));
  assert.ok(sessionSource.includes('!mac_owner || data_only || force_join || session_client_type(c)!=Ok(3)'));
  assert.match(sessionSource, /Some\("peer_files_prepare"\|"peer_files_status"\|"peer_files_read"\) => role==MacRole::Desktop/);
  assert.match(sessionSource, /if force_join && \(!force_confirmed \|\| data_only\) \{ return err\("explicit_takeover_confirmation_required"\) \}/);
  assert.match(sessionSource, /for kind in \["resolution","quality","chroma","unlock"\]/);
  assert.match(sessionSource, /Some\("auto_lock"\|"lock_now"\) => role==MacRole::Desktop/);
  assert.match(sessionSource, /assistance_multi_video_unsupported/);
  assert.match(peer, /lock_setting_role_forbidden/);
  assert.match(peer, /flush_fallback_switch\(p\)\.await/);
  assert.match(peer, /state\.settings\.cancel\(revision\)/);
  assert.match(peer, /wait_cancellable\(revision,Duration::from_secs\(2\),p\.channels\[0\]\.send/);
  assert.match(sessionClient, /cancelNativeSettings\(this\.peerGeneration,\+\+this\.settingRevision\)/);
  assert.match(controls, /mac_logical_size_required/);
  assert.match(sessionSource, /Some\("privacy"\) => matches!\(v\["event"\]\["value"\]\.as_u64\(\),Some\(1\|2\)\)/);
  assert.match(peer, /mac_super_ready\(enter,inventory\)/);
  assert.match(controls, /if enter && self\.mac_primary\(\)\.is_none\(\) \{ return Err\("mac_primary_required"\); \}/);
  assert.match(controls, /mac_dpi_unsupported/);
  assert.match(controls, /published_resolution_tier/);
  assert.match(peer, /fallback_failed_switch/);
  assert.ok(center.includes('self.mac_target&&dpi_scale.is_some()&&(resolution_change||logical_width.is_some()||logical_height.is_some())'));
  assert.match(center, /\(16,f16\),\(17,f17\)/);
  assert.match(panel, /macScreenRows/);
  assert.ok(panel.includes("if(!this.macTarget||(this.ownedFilesAvailable&&!this.multiMode)){this.displayEntry('缩放'"));
  assert.match(panel, /超级屏（Mac 实验性）/);
  assert.match(desktopPage, /Mac 未报告唯一物理主屏/);
  assert.ok(desktopPage.includes('!session.ownedMacToolsAllowed||!screen.dpiScale?.dpis?.includes(option.value)'));
  assert.match(sessionClient, /p\.display\.changeKind!=='fallback'/);
});

test('Mac and assistance never inherit Windows cursor capture preference', async () => {
  const calls=[];
  const {session}=setup(c=>{
    if(c.op==='select_device')return {selectionValid:true,macTarget:true,harmonyHost:false};
    if(c.op==='join'){calls.push(c);return {request:{id:calls.length,url:'https://synthetic.invalid/join',headers:{},body:'{}'},cursorTarget:'mac'};}
    if(c.op==='join_response')return {joinPassed:true,roomJoined:true,cursorTarget:'mac'};
  },{http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({request:async()=>({responseCode:200,result:'{}'}),destroy(){}})}});
  const videoPreferences={loadWindowsCursorCapture:()=>true,loadTargetFps:()=>0,loadDeviceCodec:()=>-1,saveTargetFps:async()=>{},saveDeviceCodec:async()=>{}};
  Object.assign(session,{busy:false,cursorTargetOs:'mac',cursorCaptureFlag:true,cursorRevision:7,videoPreferences,prepareVideo:async()=>true,apply:async()=>{},startTimer(){},clearInterval(){}});
  await session.joinConfirmed(key);
  assert.equal(calls[0].captureWindowsCursor,false);
  assert.equal(session.cursorCaptureEnabled,false);
  assert.equal(session.cursorRevision,0);
  // Assistance clears Mac/Windows cursor state before any join response is known.
  session.cursorCaptureFlag=true;session.cursorRevision=9;session.busy=false;session.closing=false;
  assert.equal(session.prepareAssistance('partner','code'),true);
  assert.equal(session.cursorCaptureEnabled,false);
  assert.equal(session.cursorRevision,0);
  assert.equal(session.cursorShape,undefined);
});

test('Mac owned desktop opens terminal and port mapping while watch and assistance stay closed',async()=>{
  const allowed=setup(c=>c.op==='join'?{request:{id:1,url:'https://synthetic.invalid/join',headers:{},body:'{}'}}:undefined,{
    http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({request:async()=>({responseCode:200,result:'{}'}),destroy(){}})},
  });
  let joins=0;
  Object.assign(allowed.session,{busy:false,selected:key,cursorTargetOs:'mac',macTools:true,watch:false,detailOwner:0,prepareVideo:async()=>true,
    joinConfirmed:async()=>{joins++;allowed.session.busy=true;}});
  assert.equal(allowed.session.ownedMacToolsAllowed,true);
  await allowed.session.joinTerminalConfirmed(key);
  assert.equal(joins,1);
  assert.equal(allowed.session.terminalOnly,true);
  const mapping=setup(c=>c.op==='join'?{request:{id:1,url:'https://synthetic.invalid/join',headers:{},body:'{}'}}:undefined,{
    http:{RequestMethod:{POST:1},HttpDataType:{STRING:1},createHttp:()=>({request:async()=>({responseCode:200,result:'{}'}),destroy(){}})},
  });
  let mapJoins=0;
  Object.assign(mapping.session,{busy:false,selected:key,cursorTargetOs:'mac',macTools:true,watch:false,detailOwner:0,prepareVideo:async()=>true,
    joinConfirmed:async()=>{mapJoins++;mapping.session.busy=true;}});
  const rule={ruleId:1,localPort:16768,remoteHost:'127.0.0.1',remotePort:6768};
  assert.equal(await mapping.session.joinPortMappingConfirmed(key,rule),true);
  assert.equal(mapJoins,1);
  for(const mutate of [
    s=>{s.watch=true;},
    s=>{s.selected='assistance';s.assistanceId='partner';s.assistanceCode='code';},
    s=>{s.detailOwner=1;},
  ]){
    const term=setup();
    let termJoins=0;
    Object.assign(term.session,{busy:false,selected:key,cursorTargetOs:'mac',macTools:true,watch:false,detailOwner:0,joinConfirmed:async()=>{termJoins++;}});
    mutate(term.session);
    assert.equal(term.session.ownedMacToolsAllowed,false);
    await term.session.joinTerminalConfirmed(key);
    assert.equal(termJoins,0);
    assert.equal(term.session.terminalOnly,false);
    const pm=setup();
    let pmJoins=0;
    Object.assign(pm.session,{busy:false,selected:key,cursorTargetOs:'mac',macTools:true,watch:false,detailOwner:0,joinConfirmed:async()=>{pmJoins++;}});
    mutate(pm.session);
    assert.equal(pm.session.ownedMacToolsAllowed,false);
    assert.equal(await pm.session.joinPortMappingConfirmed(key,rule),false);
    assert.equal(pmJoins,0);
    assert.equal(pm.session.mappingRules.size,0);
  }
});

test('Mac terminal error and refusal prompts stay non-fatal and map to Chinese',async()=>{
  const model=fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages/TerminalSessionModel.ts'),'utf8');
  const helpers=vm.runInNewContext(stripTypeScriptTypes(model.replace(/^export /gm,'')+'\n({terminalCommandErrorText,terminalFailureText,terminalCanEnter,terminalCanKill})'));
  assert.equal(helpers.terminalCommandErrorText('mac_terminal_unavailable',true),'Mac 终端不可用（可能处于锁屏、未授权或拒绝终端请求）；桌面控制不受影响。');
  assert.match(helpers.terminalFailureText('open_rejected',true),/Mac 拒绝了终端请求.*桌面控制不受影响/);
  assert.match(helpers.terminalFailureText('open_timeout_unknown',true),/打开未确认.*桌面控制不受影响/);
  assert.equal(helpers.terminalCommandErrorText('terminal_channel_not_ready',true),'正在等待 Mac 终端通道就绪…');
  assert.equal(helpers.terminalCommandErrorText('terminal_channel_not_ready',false),'终端操作未完成，请检查会话状态。');
  assert.equal(helpers.terminalCommandErrorText('mac_terminal_unavailable',false),'Mac 终端不可用（可能处于锁屏、未授权或拒绝终端请求）；桌面控制不受影响。');
  const terminal=source('Terminal.ets');
  assert.match(terminal,/terminalCommandErrorText\(value\.error,session\.macTarget\)/);
  assert.match(terminal,/terminalFailureText\(value\.errorDetail\|\|'',session\.macTarget\)/);
  const desktop=source('RemoteDesktop.ets');
  const panel=source('RemoteOperationsPanel.ets');
  assert.match(desktop,/terminalFailureText\(value\.errorDetail\|\|'',true\)/);
  assert.match(desktop,/ownedMacToolsAllowed/);
  assert.match(desktop,/session\.macTarget&&\(!session\.ownedMacToolsAllowed\|\|this\.viewOnly\)/);
  assert.match(panel,/this\.deviceKey!=='assistance' && !this\.watch && !this\.viewOnly/);
});

test('Mac TERM and Message 27 gates stay owned-desktop only and preserve stop-before-refresh',()=>{
  const rust=name=>fs.readFileSync(path.join(__dirname,'../rust/src',name),'utf8');
  const sessionSource=rust('session.rs');
  const peer=rust('peer.rs');
  const wire=rust('wire.rs');
  const terminalClient=rust('terminal_client.rs');
  assert.match(sessionSource,/Some\("peer_terminal"\|"peer_port_mapping_attach"\|"peer_port_mapping_stop"\) => role==MacRole::Desktop/);
  assert.match(sessionSource,/let mac_owned=l\.mac_tool_room\(c\);/);
  assert.match(sessionSource,/room\.source==LeaveSource::Owned && !l\.assistance/);
  assert.match(sessionSource,/\(l\.capture_type==PORT_MAPPING \|\| l\.mac_target\) && l\.mapping_stopping/);
  assert.match(sessionSource,/mac_desktop\(dev\) && desktop_allowed\(dev,&c\.id\.device_id,&c\.id\.previous_mobile_device_id\)/);
  assert.match(peer,/cleanup_stop=v\["op"\]\.as_str\(\)==Some\("peer_port_mapping_stop"\)&&!p\.watch&&!p\.assist/);
  assert.match(peer,/p\.state\.terminal_env\.lock\(\)\.unwrap\(\)\.begin\(\)/);
  assert.match(peer,/terminal_check_env_request\(2_000_002\)/);
  assert.match(peer,/terminal_check_env_result\(&m\.data\)/);
  assert.match(peer,/if p\.mac_target&&!matches!\(action,"close"\|"detach"\|"detach_selected"\)/);
  assert.match(peer,/let mapping_handled=mapping\.receive\(&message\.data\)/);
  assert.match(peer,/std::mem::take\(&mut p\.port_mapping\)/);
  assert.doesNotMatch(peer,/if !mac_target \{let st=state\.clone\(\);channels\[4\]/);
  assert.match(wire,/pub fn terminal_check_env_request/);
  assert.match(wire,/pub fn terminal_check_env_result/);
  assert.match(terminalClient,/fn session_id\(v: &Value\)/);
  assert.match(terminalClient,/v\.get\("session_id"\)\.or_else\(\|\| v\.get\("sessionId"\)\)/);
});

test('Mac modifier changes require platform 4 and release inputs on change, blur, platform switch and exit', async () => {
  const {session,page,calls}=setup(undefined,{TrackpadEnd:{Reset:0}});
  const saved=[];
  Object.assign(session,{cursorTargetOs:'mac',peer:true,macTools:false,macPublisher4:false});
  delete page.safeReset;
  Object.assign(page,{macModifierMode:'standard',hardwareGates(){},clearLocal(){},clearProxyPaste(){},
    preferences:{saveMacModifierMode:async mode=>{saved.push(mode);return true;}}});
  await page.changeMacModifierMode('ctrl');
  assert.equal(session.effectiveMacModifierMode,'standard','OS-name fallback alone cannot enable swapping');
  assert.deepEqual(saved,[]);
  session.macPublisher4=true;
  await page.changeMacModifierMode('ctrl');
  await session.chain;
  assert.equal(session.effectiveMacModifierMode,'ctrl');
  assert.equal(calls.filter(c=>c.op==='peer_release_all').length,1);
  session.macPublisher4=false;
  assert.equal(session.effectiveMacModifierMode,'standard');
  session.macTools=true;
  await page.changeMacModifierMode('alt');
  assert.equal(session.effectiveMacModifierMode,'alt');
  page.canvasBlur();
  session.applyCursorTarget('win');
  await session.chain;
  assert.equal(calls.filter(c=>c.op==='peer_release_all').length,4);
  assert.equal(session.effectiveMacModifierMode,'standard');
  await page.changeMacModifierMode('ctrl');
  assert.deepEqual(saved,['ctrl','alt']);
  await session.cancel('user_exit');
  const ops=calls.map(c=>c.op);
  assert.equal(ops.filter(op=>op==='peer_release_all').length,5);
  assert.ok(ops.lastIndexOf('peer_release_all')<ops.indexOf('peer_close'));
});

test('Mac selection disables Windows helpers before video setup and does not leak into the next session', async () => {
  const {session,calls}=setup(command=>command.op==='select_device'
    ? {selectionValid:true,macTarget:command.deviceKey===key,harmonyHost:false} : undefined);
  Object.assign(session,{busy:false,prepareVideo:async()=>true,cancel:async()=>{}});
  assert.equal(await session.select(key,'Mac'),true);
  assert.equal(session.macTarget,true);
  assert.equal(session.separateWindowsAvailable,false);
  Object.assign(session,{controlEcho:true,busy:true});
  assert.equal(session.windowsUnlockAllowed(),false);
  Object.assign(session,{busy:false,multiRequested:true});
  await session.joinConfirmed(key);
  const join=calls.find(command=>command.op==='join');
  assert.equal(join.multiVideo,false);
  assert.equal(join.captureWindowsCursor,false);
  session.busy=false;
  assert.equal(await session.select(otherKey,'Windows'),true);
  assert.equal(session.macTarget,false);
  assert.equal(session.separateWindowsAvailable,true);
});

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

test('Mac blur, background, and disconnect release input without invoking Windows tools', async () => {
  const {session,calls}=setup();
  Object.assign(session,{peer:true,cursorTargetOs:'mac'});
  session.setWindowActive(false);
  await session.chain;
  assert.equal(calls.filter(c=>c.op==='peer_release_all').length,1);
  assert.equal(session.sendInput(mouse),false);
  session.setWindowActive(true);
  session.setForeground(false);
  await session.chain;
  assert.equal(calls.filter(c=>c.op==='peer_release_all').length,2);
  assert.equal(calls.some(c=>c.op==='peer_terminal'||c.op==='peer_microphone'),false);
  await session.cancel('test');
  const ops=calls.map(c=>c.op);
  assert.equal(ops.filter(op=>op==='peer_release_all').length,3);
  assert.ok(ops.lastIndexOf('peer_release_all')<ops.indexOf('peer_close'));
  assert.equal(session.macTarget,false);
});

function surfaceHarness() {
  const updates = [], timers = [], slots = [];
  let rendered = 5, slot = 0, accept = true;
  const client = { activeSlot: () => slot, view: { loggedIn: true, wallpaperAccountKey: 'owner', devices: [] },
    refreshDevices: async () => true };
  const ctx = setup(undefined, {
    client,
    updateVideoSurface(generation, id) {
      updates.push([generation, id]);
      rendered = 0;
      return accept;
    },
    videoStatus: () => JSON.stringify({ generation: 77, ready: true, running: true }),
    videoMetrics: () => JSON.stringify({ generation: 77, rendered, renderedEpoch: 3, videoEpoch: 3, width: 1280, height: 720 }),
    setTimeout(fn, ms) { timers.push({ fn, ms }); return timers.length; },
    clearTimeout(id) { timers[id - 1].cleared = true; },
    async invokeNative(raw, _, slot) {
      const command = JSON.parse(raw);
      ctx.calls.push(command);
      if (command.op === 'session_cancel') slots.push(slot);
      return '{"sent":true}';
    },
  });
  Object.assign(ctx.session, { peer: true, answered: true, surface: '100', displayEpoch: 3, legacyEverFrame: true });
  Object.assign(ctx.page, { surfaceId: '100', syncScreenOn() {}, surfaceController: { getXComponentSurfaceId: () => '101' } });
  return { ...ctx, updates, timers, slots, view: client.view, changeSlot() { slot++; },
    draw() { rendered++; ctx.session.readVideo(); }, refuse() { accept = false; } };
}

test('mobile decoder rebinds across either lifecycle ordering, gates input until a fresh frame and keeps the room', async () => {
  for (const destroyFirst of [true, false]) for (const loadFirst of [true, false]) {
    const ctx = surfaceHarness();
    const { page, session, calls, timers, updates } = ctx;
    const run = session.epoch;
    if (destroyFirst) page.onSurfaceDestroyed();
    session.suspendMobileDesktop();
    if (!destroyFirst) page.onSurfaceDestroyed();
    ctx.advanceTime(15000);
    for (const timer of timers) timer.fn();
    assert.ok(session.busy && !session.isClosing);
    assert.equal(session.firstFrame, false);
    assert.equal(session.sendInput(mouse), false);
    if (loadFirst) page.onSurfaceLoaded();
    session.resumeMobileDesktop(Promise.resolve());
    if (!loadFirst) page.onSurfaceLoaded();
    page.onSurfaceLoaded();
    session.surfaceDestroyed('100');
    assert.deepEqual(updates, [[77, ''], [77, '101']]);
    assert.equal(session.sendInput(mouse), false);
    ctx.draw();
    assert.ok(session.firstFrame);
    assert.equal(session.epoch, run);
    assert.equal(session.sendInput(mouse), true);
    await session.chain;
    assert.equal(calls.filter(c => c.op === 'peer_video_request').length, 1);
    assert.equal(calls.some(c => ['join', 'session_cancel', 'peer_close'].includes(c.op)), false);
    assert.match(ctx.diag.render('', ''), /surface_destroy[\s\S]*surface_ready[\s\S]*surface_rebind[\s\S]*surface_frame/);
  }
});

test('rebind failure or foreground frame timeout takes the single recovery path and ignores stale timers', async () => {
  for (const refuse of [true, false]) {
    const ctx = surfaceHarness();
    ctx.session.suspendMobileDesktop();
    ctx.page.onSurfaceDestroyed();
    ctx.session.resumeMobileDesktop(Promise.resolve());
    if (refuse) ctx.refuse();
    ctx.page.onSurfaceLoaded();
    if (!refuse) ctx.timers.at(-1).fn();
    await ctx.session.cleanupTask;
    assert.equal(ctx.session.lastFailure, 'surface_destroyed');
    assert.ok(ctx.session.takeMobileDesktopReturn(key));
    assert.equal(ctx.session.takeMobileDesktopReturn(key), undefined);
    for (const t of ctx.timers) t.fn();
    assert.equal(ctx.calls.filter(c => c.op === 'session_cancel').length, 1);
    assert.match(ctx.diag.render('', ''), /source=surface_rebind_failed/);
  }
});

test('an interrupted rebind ignores the previous foreground deadline and preserves the same decoder', () => {
  const { session, page, timers, updates, draw } = surfaceHarness();
  session.suspendMobileDesktop();
  page.onSurfaceDestroyed();
  session.resumeMobileDesktop(Promise.resolve());
  page.onSurfaceLoaded();
  const prior = timers.at(-1);
  session.suspendMobileDesktop();
  session.resumeMobileDesktop(Promise.resolve());
  prior.fn();
  assert.equal(session.isClosing, false);
  page.onSurfaceDestroyed();
  page.onSurfaceLoaded();
  draw();
  timers.forEach(timer => timer.fn());
  assert.deepEqual(updates, [[77, ''], [77, '101'], [77, ''], [77, '101']]);
  assert.equal(session.isClosing, false);
  assert.ok(session.busy && session.firstFrame);
});

test('user exit, real page pop, logout or slot switch while detached never bind another surface or reconnect', async () => {
  for (const reason of ['user_disconnect', 'remote_page_closed', 'logout', 'account_switch']) {
    const ctx = surfaceHarness();
    ctx.page.onSurfaceDestroyed();
    ctx.session.suspendMobileDesktop();
    if (reason === 'account_switch') ctx.changeSlot();
    else if (reason === 'logout') ctx.view.loggedIn = false;
    else {
      ctx.session.setMobileDesktopRoute('');
      await ctx.session.cancel(reason);
    }
    ctx.session.checkMobileAccount();
    await ctx.session.cleanupTask;
    ctx.session.resumeMobileDesktop(Promise.resolve());
    ctx.session.setSurface('102');
    ctx.timers.forEach(t => t.fn());
    assert.deepEqual(ctx.updates, [[77, '']]);
    assert.deepEqual(ctx.slots, [0]);
    assert.equal(ctx.session.takeMobileDesktopReturn(key), undefined);
    assert.equal(ctx.session.busy, false);
    assert.ok(ctx.diag.render('', '').includes('source=' + (reason === 'user_disconnect' ? 'user_exit' : reason)));
  }
});

test('non-mobile surfaces retain normal teardown and session diagnostics never retain raw source or event fields', async () => {
  const ctx = surfaceHarness();
  ctx.session.setMobileDesktopRoute('');
  ctx.page.onSurfaceDestroyed();
  await ctx.session.cleanupTask;
  assert.deepEqual(ctx.updates, []);
  assert.equal(ctx.session.lastFailure, 'surface_destroyed');
  const secret = 'password token=private redacted-user 203.0.113.11 ' + key;
  ctx.diag.addSession(4, 'onBackground');
  ctx.diag.addSession(4, secret, secret);
  ctx.diag.addSession(4, 'cancel', secret);
  ctx.diag.addSession(4, 'onForeground');
  const report = ctx.diag.render('', '');
  assert.match(report, /onBackground[\s\S]*cancel source=other[\s\S]*onForeground/);
  assert.doesNotMatch(report + JSON.stringify(ctx.diag.events), /password|token=|redacted-user|203\.0\.113|a{64}/);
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
  const { session, page, calls } = setup(c=>c.op==='select_device'?{selectionValid:true,macTarget:false,harmonyHost:true}:undefined);
  session.harmonyTargetKey=key;
  page.confirmedPlatform.harmonyHost=true;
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

for(const mobile of [true,false]){
  for(const initial of ['mac','harmony','windows']){
    test((mobile?'mobile recovery':'manual H.264 retry')+' checks the confirmed platform for '+initial,async()=>{
      const {session,page}=setup(c=>c.op==='select_device'?{
        selectionValid:true,macTarget:initial==='windows',harmonyHost:false
      }:undefined);
      let joins=0;
      Object.assign(session,{busy:false,cursorTargetOs:initial==='mac'?'mac':'',harmonyTargetKey:initial==='harmony'?key:'',
        joinConfirmed:async()=>{joins++;session.busy=true;session.roomCodec=2;}});
      await page.beginOnSurface();
      assert.equal(joins,1);
      assert.equal(page.confirmedPlatform.macTarget,initial==='mac');
      assert.equal(page.confirmedPlatform.harmonyHost,initial==='harmony');
      if(mobile)session.suspendMobileDesktop();
      await session.cancel(mobile?'peer_failed':'video/no_decode_output');
      let intent;
      if(mobile){
        session.resumeMobileDesktop(Promise.resolve());
        intent=session.takeMobileDesktopReturn(key);
        assert.equal(intent.macTarget,initial==='mac');assert.equal(intent.harmonyHost,initial==='harmony');
      }else{page.failureText='video/no_decode_output';}
      await page.retryDesktop(false,!mobile,false,intent);
      assert.equal(joins,1);
      assert.equal(session.selected,'');
      assert.equal(page.failureText,'device_selection_changed');
      assert.match(page.signalText,/重新确认/);
    });
  }
}

test('matching Mac reselect still permits a manual AVC retry after teardown clears the live flags',async()=>{
  const {session,page}=setup(c=>c.op==='select_device'?{selectionValid:true,macTarget:true,harmonyHost:false}:undefined);
  const joins=[];
  Object.assign(session,{busy:false,cursorTargetOs:'mac',joinConfirmed:async()=>{
    joins.push([session.macTarget,session.harmonyDesktop,session.videoCodecPreference]);
    session.busy=true;session.roomCodec=2;
  }});
  await page.beginOnSurface();
  await session.cancel('video/no_decode_output');
  assert.equal(session.macTarget,false);
  page.failureText='video/no_decode_output';
  await page.retryDesktop(false,true);
  assert.deepEqual(joins,[[true,false,0],[true,false,1]]);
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
      return ready ? { selectionValid: true, macTarget:false, harmonyHost:false } : { error: 'auth_busy' };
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

test('Mac watch revokes queued file, terminal and mapping commands and clears borrowed rules',async()=>{
  const { session,calls }=setup(c=>{
    if(c.op==='peer_setting')return {localApplied:true,watch:c.event.enabled};
    if(c.op==='port_mapping_start')return {portMapping:{ruleId:c.portMapping.ruleId,state:'listening',activeConnections:1,lastError:''}};
  });
  const rule={ruleId:1,localPort:16768,remoteHost:'127.0.0.1',remotePort:6768};
  Object.assign(session,{macTools:true,cursorTargetOs:'mac',peer:true,answered:true,controlEcho:true,fileChannelOpen:true});
  const updates=[];
  session.observePortMapping(value=>updates.push(value));
  assert.equal(await session.joinPortMappingConfirmed(key,rule),true);
  let next;
  session.chain=new Promise(resolve=>{next=resolve;});
  const file=session.advancedCommand({op:'peer_files_read'});
  const term=session.terminalCommand({action:'open',confirmed:true});
  const mapping=session.joinPortMappingConfirmed(key,{...rule,ruleId:2,localPort:16769});
  const watch=session.setting({kind:'watch',enabled:true});
  assert.equal(session.filesReady,false);
  next();
  await Promise.all([file,term,mapping,watch]);
  assert.equal(session.mappingRules.size,0);
  assert.equal(session.mappingStates.size,0);
  assert.equal(session.busy,true);
  assert.equal(updates.at(-1).state,'idle');
  assert.equal(calls.filter(c=>c.op==='port_mapping_start').length,1);
  assert.ok(!calls.some(c=>c.op==='peer_terminal'||c.op.startsWith('peer_files_')));
  await session.setting({kind:'watch',enabled:false});
  assert.equal(session.filesReady,true);
  assert.equal(await session.joinPortMappingConfirmed(key,rule),true);
  assert.equal(session.mappingRules.size,1);
});

test('Mac tools require a confirmed platform 4 and never run in assistance or another tool room',async()=>{
  for(const invalid of [{macTools:false},{selected:'assistance'},{watch:true},{detailOwner:1},{selected:''}]){
    const {session,calls}=setup();
    Object.assign(session,{peer:true,cursorTargetOs:'mac',macTools:true,controlEcho:true,fileChannelOpen:true},invalid);
    for(const op of ['peer_files_prepare','peer_files_read','peer_files_status']){
      assert.equal(JSON.parse(await session.advancedCommand({op})).error,'mac_desktop_only');
    }
    assert.equal(JSON.parse(await session.terminalCommand({action:'list'})).error,'mac_desktop_only');
    assert.equal(session.filesReady,false);
    assert.equal(calls.length,0);
  }
});

test('Mac owned filesOnly joins independently, filesReady only for file role, and blocks desktop tools',async()=>{
  {
    const {session,calls}=setup(c=>c.op==='peer_files_status'?{hostProtocolOnly:true}:undefined);
    let joins=0;
    Object.assign(session,{macTools:true,cursorTargetOs:'mac',watch:false,detailOwner:0,
      busy:false,closing:false,foreground:true,selected:key,peer:true,controlOpen:true,fileChannelOpen:true,controlEcho:true,
      joinConfirmed:async(deviceKey)=>{joins++;assert.equal(deviceKey,key);assert.equal(session.filesOnly,true);}});
    assert.equal(session.ownedMacToolsAllowed,true);
    await session.joinFilesConfirmed(key);
    assert.equal(joins,1);
    assert.equal(session.filesOnly,true);
    assert.equal(session.filesReady,true);
    session.busy=true;
    // Independent file session only reaches peer_files_* and never terminal/settings/desktop ops.
    assert.equal(JSON.parse(await session.filesCommand({op:'peer_files_status'})).hostProtocolOnly,true);
    assert.equal(JSON.parse(await session.advancedCommand({op:'peer_advanced',event:{action:'switch_screen'}})).error,'active_foreground_session_required');
    assert.equal(JSON.parse(await session.terminalCommand({action:'open'})).error,'mac_desktop_only');
    assert.equal(session.separateWindowsAvailable,false);
    for(const kind of ['watch','privacy','host_mute','fps','reboot','shutdown','auto_lock','lock_now']) {
      assert.equal(JSON.parse(await session.setting({kind,enabled:true,value:2,confirmed:true})).error,'detail_read_only_session');
    }
    for(const action of ['status','super_screen','create_virtual_screen','delete_virtual_screen','set_display_mode']) {
      assert.ok(JSON.parse(await session.advancedCommand({op:'peer_advanced',event:{action,confirmed:true}})).error);
    }
    assert.ok(JSON.parse(await session.catalogCommand({op:'peer_catalog',event:{action:'scan'}})).error);
    for(const action of ['list','select','upload_ticket','bind_custom','check_upload']) {
      assert.equal(JSON.parse(await session.privacyWallpaperRequest(action)).error,'owned_desktop_required');
    }
    assert.equal(calls.filter(c=>c.op!=='peer_files_status').length,0);
    // filesReady stays off for Mac terminalOnly/portMapping data sessions.
    session.filesOnly=false;session.terminalOnly=true;
    assert.equal(session.filesReady,false);
    session.terminalOnly=false;session.portMappingOptions={ruleId:1,localPort:16768,remoteHost:'127.0.0.1',remotePort:6768};
    assert.equal(session.filesReady,false);
    session.portMappingOptions=undefined;
  }
  for(const invalid of [{watch:true},{macTools:false},{detailOwner:1},{selected:'assistance'},{assistanceId:'partner',assistanceCode:'sample'},{selected:''}]){
    const {session}=setup();
    let joins=0;
    Object.assign(session,{macTools:true,cursorTargetOs:'mac',watch:false,detailOwner:0,
      busy:false,closing:false,foreground:true,selected:key,joinConfirmed:async()=>{joins++;}},invalid);
    assert.equal(session.ownedMacToolsAllowed,false,JSON.stringify(invalid));
    await session.joinFilesConfirmed(key);
    assert.equal(joins,0,JSON.stringify(invalid));
    assert.equal(session.filesOnly,false,JSON.stringify(invalid));
  }
  {
    // Windows filesOnly keeps its existing watch join flag and ready gate.
    const {session,calls}=setup();
    Object.assign(session,{macTools:false,cursorTargetOs:'',watch:false,detailOwner:0,
      busy:false,closing:false,foreground:true,selected:key});
    let joinedWatch;
    session.joinConfirmed=async()=>{joinedWatch=session.filesOnly;};
    await session.joinFilesConfirmed(key);
    assert.equal(joinedWatch,true);
    assert.equal(session.filesOnly,true);
    assert.equal(session.filesReady,false);
    assert.equal(calls.length,0);
  }
});

test('unconfirmed Mac watch revocation tears down a still-authorized native peer',async()=>{
  const {session,calls}=setup(c=>c.op==='peer_setting'?{error:'bridge_failure'}:undefined);
  Object.assign(session,{peer:true,macTools:true,cursorTargetOs:'mac'});
  await session.setting({kind:'watch',enabled:true});
  assert.equal(session.busy,false);
  assert.ok(calls.some(c=>c.op==='session_cancel'));
  assert.ok(calls.some(c=>c.op==='peer_close'));
});

test('Mac desktop stops borrowed listeners before participant refresh',async()=>{
  const events=[];
  const {session}=setup(c=>{
    events.push(c.op);
    if(c.op==='port_mapping_stop')return {stopped:true,remaining:0};
  });
  Object.assign(session,{macTools:true,cursorTargetOs:'mac',peer:true,roomJoined:true,
    refreshParticipant:async()=>{events.push('refresh');return true;},refreshEndedRoom:async()=>{}});
  session.mappingRules.set(3,{ruleId:3});
  await session.cancel('user_cancel');
  assert.ok(events.indexOf('port_mapping_stop')>=0);
  assert.ok(events.indexOf('refresh')>events.indexOf('port_mapping_stop'));
  assert.ok(events.indexOf('session_cancel')>events.indexOf('refresh'));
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

for(const mac of [false,true]) for(const lastRule of [false,true]){
  test((mac?'Mac ':'')+'standalone '+(lastRule?'last rule':'page exit')+' verifies stop before a slow device refresh and keeps room clear before peer close',async()=>{
    const events=[];
    let stopped=false,releaseRefresh,confirmStop;
    const {session}=setup(undefined,{client:{
      view:{wallpaperAccountKey:'owner',loggedIn:true,devices:[],refreshes:0},
      async refreshDevices(){
        events.push('refresh');
        await new Promise(resolve=>{releaseRefresh=resolve;});
        this.view.refreshes++;return true;
      }},
      async invokeNative(raw){
        const c=JSON.parse(raw);
        events.push(c.op);
        if(c.op==='port_mapping_stop'){
          assert.equal(c.ruleId,undefined);
          await new Promise(resolve=>{confirmStop=resolve;});stopped=true;
          return '{"stopped":true,"remaining":0}';
        }
        if(c.op==='session_cancel')return '{"leaveRequest":{"participantBinding":"registered_device"}}';
        return '{}';
      }});
    const rule={ruleId:3};
    Object.assign(session,{roomJoined:true,peer:true,portMappingOptions:rule,mappingReady:true,cursorTargetOs:mac?'mac':'',
      leaveOwnRoom:async()=>{events.push('clear');return true;},refreshEndedRoom:async()=>{}});
    session.mappingRules.set(rule.ruleId,rule);
    const end=session.stopPortMapping(lastRule?rule.ruleId:undefined,key);
    await flush();
    assert.deepEqual(events,['port_mapping_stop']);
    confirmStop();await flush();
    assert.equal(stopped,true);
    assert.deepEqual(events,['port_mapping_stop','refresh']);
    releaseRefresh();await end;
    assert.deepEqual(events,['port_mapping_stop','refresh','session_cancel','clear','peer_close']);
  });
}

test('a mapping stop that still reports active rules skips the slow refresh until native teardown',async()=>{
  const events=[];
  const {session}=setup(c=>{
    events.push(c.op);
    if(c.op==='port_mapping_stop')return {stopped:true,remaining:1};
    if(c.op==='session_cancel')return {mappingStopped:false,leaveGeneration:9};
  });
  Object.assign(session,{roomJoined:true,peer:true,portMappingOptions:{ruleId:3},
    refreshParticipant:async()=>{events.push('unexpected-refresh');return false;},refreshEndedRoom:async()=>{}});
  await session.stopPortMapping();
  assert.deepEqual(events,['port_mapping_stop','session_cancel','peer_close']);
});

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
      if (command.op === 'port_mapping_stop') return {stopped:true,remaining:0};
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
    assert.deepEqual(calls.map(call => call.op), ['port_mapping_stop', 'session_cancel', 'peer_close']);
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
  const { session } = setup(c=>c.op==='select_device'?{selectionValid:true,macTarget:false,harmonyHost:false}:undefined, { hardStopVideo() {}, stopVideo() {} });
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
  const { session } = setup(c=>c.op==='select_device'?{selectionValid:true,macTarget:false,harmonyHost:false}:undefined, { hardStopVideo() {}, stopVideo() {} });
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

function syntheticHeaders(value) {
  return { 'X-NRD-AUTH': value };
}

function createSocketTracker(options = {}) {
  const sockets = [];
  return {
    sockets,
    webSocket: {
      TlsProtocol: { TLS_V_1_2: 1 },
      createWebSocket() {
        const index = sockets.length;
        const handlers = {};
        const socket = {
          handlers,
          opts: null,
          tokenAtConnect: undefined,
          on(name, fn) { handlers[name] = fn; },
          off(name) { delete handlers[name]; },
          async connect(url, opts) {
            socket.url = url;
            socket.opts = opts;
            socket.tokenAtConnect = opts && opts.header ? opts.header['X-NRD-AUTH'] : undefined;
            if (options.onConnect) options.onConnect(socket, index);
            return true;
          },
          async close() { if (handlers.close) handlers.close({}, { code: 1000 }); },
          async send() { return true; },
        };
        sockets.push(socket);
        return socket;
      },
    },
  };
}

function signalingHarness(opts = {}) {
  const { sockets, webSocket } = createSocketTracker(opts);
  const net = { netId: 1, bearerTypes: [1], interfaceName: 'wlan0' };
  const deadlines = [];
  const replies = [];
  const ctx = setup(command => {
    if (command.op === 'ws_poll') return replies.shift() || { status: 'connecting' };
    if (command.op === 'ws_open' || command.op === 'ws_send') return { ok: true };
    if (command.op === 'signal_text') return { signal: { state: 'socket_wait', message: 'ok' } };
  }, {
    webSocket, connection: {
      getDefaultNetSync: () => net, getNetCapabilitiesSync: () => net, getConnectionPropertiesSync: () => net,
    },
    setTimeout(fn, ms) { deadlines.push({ fn, ms }); return deadlines.length; },
    clearTimeout(id) { deadlines[id - 1].cleared = true; },
    setInterval: () => 1, clearInterval() {},
  });
  const { session, calls } = ctx;
  const endpoint = 'wss://EDGE.invalid:443/socket.io/?token=must-not-cache';
  const connect = async (url = endpoint, token = 'room-secret') => {
    session.busy = true;
    session.controlOpen = false;
    session.selected = key;
    await session.connect({ kind: 'connect', url, headers: syntheticHeaders(token) }, session.epoch);
  };
  const poll = async data => {
    replies.push(data);
    await session.rustTick(session.epoch);
    await session.chain;
  };
  const confirm = () => poll({ status: 'open', http: 101, frames: [{ type: 'text', text: '0{}' }] });
  const finishFallback = async () => {
    await connect();
    sockets.at(-1).handlers.error({ code: 200, data: '400' });
    await confirm();
    ctx.advanceTime(15000);
    await poll({ status: 'open' });
    await session.cancel('user_disconnect');
  };
  const opens = () => calls.filter(c => c.op === 'ws_open');
  return { ...ctx, sockets, deadlines, connect, poll, confirm, finishFallback, opens };
}

test('NetworkKit accepts a late 101 until SignalCore declares the handshake timed out', async () => {
  for (const ms of [2900, 3100, 5000, 11999]) {
    const ctx = signalingHarness();
    await ctx.connect();
    ctx.advanceTime(ms);
    for (const timer of ctx.deadlines.slice()) if (!timer.cleared && timer.ms <= ms) timer.fn();
    const primary = ctx.sockets[0];
    assert.equal(ctx.session.ws, primary);
    assert.equal(primary.opts.skipServerCertVerification, false);
    primary.handlers.open({}, { status: 101 });
    primary.handlers.message(undefined, '0{"sid":"test","pingInterval":25000,"pingTimeout":20000}');
    await ctx.session.chain;
    assert.equal(ctx.session.wsEngineConfirmed, true);
    assert.equal(ctx.opens().length, 0);
    assert.doesNotMatch(diagnosticText(ctx.diag), /fallback_requested|primary_timeout|rust_preferred/);
  }
});

test('SignalCore ticks can expire a pending NetworkKit promise using the room timeout', async () => {
  let settle;
  const socket = fakeSocket();
  socket.connect = () => new Promise(resolve => { settle = resolve; });
  const { session, calls, advanceTime } = setup(command => {
    if (command.op === 'signal_tick' && command.nowMs >= 14500) {
      return { signal: { state: 'timed_out', message: 'handshake_timeout' }, actions: [{ kind: 'close' }] };
    }
  }, { webSocket: { createWebSocket: () => socket }, setInterval: () => 1, clearInterval() {} });
  Object.assign(session, { controlOpen: false, firstFrame: false, began: 10000 });
  await session.apply({ actions: [{ kind: 'connect', url: 'wss://test.invalid/', headers: syntheticHeaders('test') }] }, session.epoch);
  const late = { ...socket.handlers };
  for (const ms of [3100, 1400]) {
    advanceTime(ms);
    session.pollTick(session.epoch);
    await session.chain;
  }
  await session.cleanupTask;
  settle(false);
  late.open({}, { status: 101 });
  late.error({ code: 200, data: 400 });
  await flush();
  assert.deepEqual(calls.filter(c => c.op === 'signal_tick').map(c => c.nowMs), [13100, 14500]);
  assert.equal(session.lastFailure, 'signal_timeout');
  assert.equal(calls.filter(c => c.op === 'session_cancel').length, 1);
  assert.equal(calls.some(c => c.op === 'ws_open'), false);
  assert.equal(session.signalUrl, '');
});

test('NetworkKit creation failures clear credentials without attempting a Rust connection', async () => {
  for (const fail of [() => Promise.resolve(false), () => Promise.reject(new Error('rejected')),
    () => { throw new Error('sync'); }]) {
    const socket = fakeSocket();
    socket.connect = fail;
    const { session, calls } = setup(undefined, { webSocket: { createWebSocket: () => socket } });
    await session.connect({ url: 'wss://test.invalid/', headers: syntheticHeaders('test') }, session.epoch);
    await flush();
    await session.cleanupTask;
    assert.equal(session.lastFailure, 'join_transport_failure');
    assert.equal(calls.some(c => c.op === 'ws_open'), false);
    assert.equal(session.signalUrl, '');
    assert.deepEqual(Object.keys(session.signalHeaders), []);
  }
});


test('even a stable HTTP 400 fallback returns to NetworkKit with fresh credentials on the next join', async () => {
  const ctx = signalingHarness();
  await ctx.finishFallback();
  await ctx.connect(undefined, 'fresh');
  assert.equal(ctx.sockets.length, 2);
  assert.equal(ctx.sockets[1].tokenAtConnect, 'fresh');
  assert.equal(ctx.opens().length, 1);
  ctx.sockets[1].handlers.error({ code: 200, data: 400 });
  assert.equal(ctx.opens().length, 2);
  assert.equal(ctx.opens()[1].token, 'fresh');
  assert.doesNotMatch(diagnosticText(ctx.diag), /fresh|room-secret|rust_preferred|primary_retry/);
});

test('HTTP 400 via open before upgrade switches once and ignores late callbacks', async () => {
  const ctx = signalingHarness();
  await ctx.connect();
  const late = { ...ctx.sockets[0].handlers };
  late.open({}, { status: 400 });
  late.error({ code: 200, data: 400 });
  late.close({}, { code: 1000 });
  late.open({}, { status: 101 });
  await ctx.confirm();
  assert.equal(ctx.opens().length, 1);
  assert.equal(ctx.session.rustSig, true);
  assert.equal(ctx.session.wsEngineConfirmed, true);
  assert.equal(ctx.session.signalUrl, '');
});

test('HTTP 400 after an upgrade or first packet must never move an active session', async () => {
  for (const upgraded of [true, false]) {
    const ctx = signalingHarness();
    await ctx.connect();
    const handlers = ctx.sockets[0].handlers;
    if (upgraded) handlers.open({}, { status: 101 });
    else handlers.message(undefined, '0{}');
    await ctx.session.chain;
    handlers.error({ code: 200, data: 400 });
    await ctx.session.cleanupTask;
    assert.equal(ctx.opens().length, 0);
    assert.equal(ctx.session.lastFailure, 'websocket_transport_error');
  }
});

test('short and stable Rust sessions record sanitized TLS failures and always retry via NetworkKit', async () => {
  for (const [ms, detail] of [[920, 'tls_alert'], [10000, 'tls_record'], [920, 'tls_eof'],
    [15000, 'reset'], [920, 'eof'], [920, 'tls_other']]) {
    const ctx = signalingHarness();
    await ctx.connect();
    ctx.sockets[0].handlers.error({ code: 200, data: 400 });
    await ctx.confirm();
    ctx.advanceTime(ms);
    await ctx.poll({ status: 'open' });
    await ctx.poll({ status: 'error', detail, frames: [{ type: 'error' }] });
    await ctx.session.cleanupTask;
    assert.ok(diagnosticText(ctx.diag).includes('fallback_failure phase=after_engineio sdk=0 http=0 detail=' + detail));
    await ctx.connect();
    assert.equal(ctx.sockets.length, 2);
    assert.equal(ctx.opens().length, 1);
  }
  const { diag } = setup();
  diag.addSocket(2, 'fallback_failure', 'after_engineio', 0, 0, 'tls_alert token=hidden', 'secret_alert', 'secret_dir');
  assert.doesNotMatch(diagnosticText(diag), /token=|hidden|secret_alert|secret_dir/);
});

test('M2 diagnostics record allowlisted TLS alert, direction, signal meta, and ICE/DTLS transport fields', async () => {
  const signalWs = fs.readFileSync(path.join(__dirname, '../rust/src/signal_ws.rs'), 'utf8');
  for (const dir of ['"connect"', '"recv"', '"send"', '"pong"']) {
    assert.ok(signalWs.includes(dir), 'signal_ws.rs missing direction ' + dir);
  }
  assert.match(signalWs, /"alert": alert, "dir": dir/);

  const ctx = signalingHarness();
  await ctx.session.apply({
    signal: { state: 'engine_wait', message: 'waiting', signalingCandidates: 3, wsConnectTimeoutMs: 12000 },
    actions: [],
  }, ctx.session.epoch);
  await ctx.connect();
  ctx.sockets[0].handlers.error({ code: 200, data: 400 });
  await ctx.confirm();
  await ctx.poll({ status: 'error', detail: 'tls_alert', alert: 'handshake_failure', dir: 'recv', frames: [{ type: 'error' }] });
  await ctx.session.cleanupTask;
  ctx.diag.addTransport(ctx.session.epoch, true, true, 5, 2, 'connected', 'connected', 'connected', 1, true);
  ctx.diag.addTransport(ctx.session.epoch + 1, true, false, 0, 0, 'token=bad', 'evil', 'bad', 999, false);
  ctx.diag.addSignalMeta(ctx.session.epoch + 1, 999, -5);
  const text = diagnosticText(ctx.diag);
  assert.match(text, /signal_meta candidates=3 wsTimeoutMs=12000/);
  assert.match(text, /signal_meta candidates=-1 wsTimeoutMs=-1/);
  assert.match(text, /fallback_failure phase=after_engineio sdk=0 http=0 detail=tls_alert dir=recv alert=handshake_failure/);
  assert.match(text, /CONTROL=open echo=1 RTP=received AU=received ICE=connected DTLS=connected PC=connected tracks=1 videoReq=1/);
  assert.match(text, /CONTROL=open echo=0 RTP=waiting AU=waiting ICE=unknown DTLS=unknown PC=unknown tracks=-1 videoReq=0/);
  assert.doesNotMatch(text, /token=bad|evil/);
});

test('a missing Rust handle or failed fallback ends the attempt without an in-room retry loop', async () => {
  for (const status of ['none', 'error', 'closed']) {
    const ctx = signalingHarness();
    await ctx.connect();
    ctx.sockets[0].handlers.error({ code: 200, data: 400 });
    if (status === 'none') await ctx.confirm();
    await ctx.poll({ status });
    await ctx.session.cleanupTask;
    assert.equal(ctx.sockets.length, 1);
    assert.equal(ctx.opens().length, 1);
    assert.equal(ctx.calls.filter(c => c.op === 'session_cancel').length, 1);
    await ctx.connect();
    assert.equal(ctx.sockets.length, 2);
  }
});

test('late rejected NetworkKit promise cannot cancel a fallback or block signal processing', async () => {
  let reject;
  const socket = fakeSocket();
  socket.connect = () => new Promise((_, fail) => { reject = fail; });
  const { session, calls } = setup(c => c.op === 'ws_open' ? { ok: true } : undefined, {
    webSocket: { createWebSocket: () => socket }, setInterval: () => 1, clearInterval() {},
  });
  await session.connect({ url: 'wss://test.invalid/', headers: syntheticHeaders('test') }, session.epoch);
  socket.handlers.error({ code: 200, data: 400 });
  reject(new Error('late'));
  await flush();
  assert.equal(calls.filter(c => c.op === 'ws_open').length, 1);
  assert.equal(session.rustSig, true);
  assert.equal(session.isClosing, false);
});

test('a late Rust poll from an old connection cannot tear down its replacement', async () => {
  const ctx = signalingHarness();
  await ctx.connect();
  ctx.sockets[0].handlers.error({ code: 200, data: 400 });
  const pending = ctx.poll({ status: 'error', detail: 'reset' });
  await ctx.connect();
  const primary = ctx.sockets.at(-1);
  primary.handlers.open({}, { status: 101 });
  primary.handlers.message(undefined, '0{}');
  await pending;
  await ctx.session.chain;
  assert.equal(ctx.session.ws, primary);
  assert.equal(ctx.session.wsEngineConfirmed, true);
  assert.doesNotMatch(diagnosticText(ctx.diag), /ws_reset/);
});


test('reset after confirmation stops the socket before cancel and yields exactly one foreground recovery', async () => {
  const ctx = signalingHarness();
  await ctx.connect();
  ctx.sockets[0].handlers.error({ code: 200, data: 400 });
  await ctx.confirm();
  const { session, diag } = ctx;
  ctx.advanceTime(25000);
  await session.apply({ signal: { state: 'ready', pings: 1 } }, session.epoch);
  session.suspendMobileDesktop();
  await ctx.poll({ status: 'error', detail: 'reset', frames: [{ type: 'error' }] });
  await session.cleanupTask;
  session.resumeMobileDesktop(Promise.resolve());
  assert.ok(session.takeMobileDesktopReturn(key));
  assert.equal(session.takeMobileDesktopReturn(key), undefined);
  const report = diag.render('', '');
  assert.match(report, /heartbeat gapMs=25000/);
  assert.match(report, /fallback_failure phase=after_engineio .*detail=reset[\s\S]*stopRust source=ws_reset[\s\S]*cancel source=ws_reset[\s\S]*reconnect source=auto_recover/);
  assert.equal(ctx.calls.filter(c => c.op === 'session_cancel').length, 1);
});

test('pre_upgrade HTTP 400 triggers Rust fallback, records diagnostics, clears credentials, and sends 41 on cancel', async () => {
  const { sockets, webSocket } = createSocketTracker();
  const timers = [];
  let pollCount = 0;
  const { session, calls, diag } = setup(command => {
    if (command.op === 'ws_poll') {
      pollCount += 1;
      if (pollCount === 1) {
        return { status: 'open', http: 101, code: 0, detail: '', frames: [{ type: 'text', text: '0{"sid":"s"}' }] };
      }
      return { status: 'open', http: 101, code: 0, detail: '', frames: [] };
    }
    if (command.op === 'signal_text') {
      return { signal: { state: 'socket_wait', message: 'ok' }, actions: [{ kind: 'text', text: '40' }] };
    }
    if (command.op === 'ws_send') return { ok: true };
    if (command.op === 'session_cancel') return { actions: [{ kind: 'text', text: '41' }] };
  }, {
    webSocket,
    setInterval: (fn, ms) => { const id = timers.length + 1; timers.push({ id, fn, ms, cleared: false }); return id; },
    clearInterval: id => { const t = timers.find(item => item.id === id); if (t) t.cleared = true; },
  });

  const run = session.epoch;
  await session.connect({
    kind: 'connect',
    url: 'wss://synthetic.invalid/socket.io/?transport=websocket&EIO=4',
    headers: syntheticHeaders('synthetic-room-secret'),
  }, run);
  sockets[0].handlers.error({ code: 200, data: '400', message: 'bad request' });

  const openCall = calls.find(c => c.op === 'ws_open');
  assert.ok(openCall);
  assert.equal(openCall.token, 'synthetic-room-secret');
  assert.equal(session.signalUrl, '');
  assert.deepEqual(Object.keys(session.signalHeaders), []);

  await session.rustTick(run);
  await session.chain;
  assert.ok(calls.some(c => c.op === 'ws_send' && c.kind === 'text' && c.data === '40'));

  const report = diag.render('1.2.5(1002005)', 'HarmonyOS / 2in1');
  assert.match(report, /event=failure phase=pre_upgrade sdk=200 http=400/);
  assert.match(report, /event=fallback_requested phase=pre_upgrade sdk=0 http=0/);
  assert.match(report, /event=fallback_upgrade phase=post_upgrade_waiting_engineio sdk=0 http=101/);
  assert.match(report, /event=first_packet phase=post_upgrade_waiting_engineio sdk=0 http=0/);
  assert.match(report, /event=engineio_confirmed phase=after_engineio sdk=0 http=0/);
  assert.equal(report.includes('synthetic.invalid'), false);
  assert.equal(report.includes('synthetic-room-secret'), false);

  await session.cancel('user_cancel');
  const send41Index = calls.findIndex(c => c.op === 'ws_send' && c.data === '41');
  const closeIndex = calls.findIndex(c => c.op === 'ws_close');
  assert.ok(send41Index >= 0 && closeIndex > send41Index);
  assert.equal(timers[0].cleared, true);
});

test('Rust fallback failure records HTTP status and error detail in diagnostics', async () => {
  for (const [http, detail, expected] of [[400, 'http', /event=fallback_failure phase=pre_upgrade sdk=0 http=400 detail=http/],
    [0, 'tls_other', /event=fallback_failure phase=pre_upgrade sdk=0 http=0 detail=tls_other/]]) {
    const { sockets, webSocket } = createSocketTracker();
    const { session, diag } = setup(command => {
      if (command.op === 'ws_poll') return { status: 'error', http, code: 0, detail, frames: [] };
    }, {
      webSocket,
      setInterval: () => 1,
      clearInterval() {},
    });
    const run = session.epoch;
    await session.connect({
      kind: 'connect',
      url: 'wss://synthetic.invalid/socket.io/',
      headers: syntheticHeaders('synthetic-secret'),
    }, run);
    sockets[0].handlers.error({ code: 200, data: '400' });
    await session.rustTick(run);
    await session.cleanupTask;
    const report = diag.render('1.2.5(1002005)', 'HarmonyOS / 2in1');
    assert.match(report, expected);
    assert.equal(session.lastFailure, 'websocket_transport_error');
    assert.equal(report.includes('synthetic.invalid'), false);
    assert.equal(report.includes('synthetic-secret'), false);
  }
});

test('non-400 pre_upgrade errors never trigger Rust fallback and still clear credentials', async () => {
  for (const status of ['503', '0']) {
    const { sockets, webSocket } = createSocketTracker();
    const { session, calls } = setup(() => undefined, { webSocket });
    const run = session.epoch;
    await session.connect({
      kind: 'connect',
      url: 'wss://synthetic.invalid/socket.io/',
      headers: syntheticHeaders('synthetic-secret'),
    }, run);
    sockets[0].handlers.error({ code: 200, data: status });
    await session.cleanupTask;
    assert.equal(sockets.length, 1);
    assert.equal(calls.some(c => c.op.startsWith('ws_')), false);
    assert.equal(session.lastFailure, 'websocket_transport_error');
    assert.deepEqual(Object.keys(session.signalHeaders), []);
  }
});

test('stale socket error never clears active ws, runs probes, or triggers Rust fallback', async () => {
  const { sockets, webSocket } = createSocketTracker();
  const { session, calls } = setup(() => undefined, { webSocket });
  const run = session.epoch;
  await session.connect({ kind: 'connect', url: 'wss://a.invalid/socket.io/', headers: syntheticHeaders('t1') }, run);
  const stale = { ...sockets[0].handlers };
  await session.connect({ kind: 'connect', url: 'wss://b.invalid/socket.io/', headers: syntheticHeaders('t2') }, run);
  const liveSocket = sockets[1];
  stale.error({ code: 200, data: '400' });
  stale.close({}, { code: 1000 });
  stale.message({ code: 1 }, '');
  assert.equal(session.closeObserved, false);
  assert.equal(session.isClosing, false);
  assert.equal(sockets.length, 2);
  assert.equal(session.ws, liveSocket);
  assert.equal(calls.some(c => c.op === 'ws_open'), false);

  session.epoch = run + 1;
  liveSocket.handlers.error({ code: 200, data: '400' });
  liveSocket.handlers.close({}, { code: 1000 });
  assert.equal(session.closeObserved, false);
  assert.equal(sockets.length, 2);
  assert.equal(calls.some(c => c.op === 'ws_open'), false);
});

test('normal 101 upgrade clears signal credentials and never runs probes or ws_*', async () => {
  const { sockets, webSocket } = createSocketTracker();
  const { session, calls } = setup(() => undefined, { webSocket });
  const run = session.epoch;
  await session.connect({
    kind: 'connect',
    url: 'wss://synthetic.invalid/socket.io/',
    headers: syntheticHeaders('synthetic-secret'),
  }, run);
  sockets[0].handlers.open({}, { status: 101, message: '' });
  assert.equal(sockets.length, 1);
  assert.equal(session.signalUrl, '');
  assert.deepEqual(Object.keys(session.signalHeaders), []);
  assert.equal(calls.some(c => c.op.startsWith('ws_')), false);
});

test('manual probes expire after exit and cannot cross account boundaries', async () => {
  for (const change of ['expiry', 'logout', 'switch']) {
    const ctx = signalingHarness();
    await ctx.finishFallback();
    if (change === 'expiry') {
      ctx.advanceTime(120000);
      ctx.deadlines.find(d => d.ms === 120000).fn();
    } else {
      if (change === 'logout') ctx.view.loggedIn = false;
      else ctx.view.wallpaperAccountKey = 'new-account';
      ctx.session.checkMobileAccount();
    }
    assert.equal(ctx.session.probeToken, '');
    assert.equal(ctx.session.probeUrl, '');
    assert.equal(await ctx.session.runSelfCheck(), 'no_endpoint');
    assert.doesNotMatch(diagnosticText(ctx.diag), /room-secret|must-not-cache|new-account|wss:/);
  }
});

test('manual runSelfCheck returns no_endpoint without prior connect and runs only 4 safe probes after failure', async () => {
  const { sockets, webSocket } = createSocketTracker({
    onConnect(socket, index) {
      if (index >= 1) {
        queueMicrotask(() => {
          if (socket.handlers.error) {
            socket.handlers.error({ code: 200, data: '400', message: 'handshake failed at synthetic.invalid' });
          }
        });
      }
    },
  });
  const { session, diag } = setup(() => undefined, { webSocket });

  assert.equal(await session.runSelfCheck(), 'no_endpoint');
  assert.equal(sockets.length, 0);

  const run = session.epoch;
  await session.connect({
    kind: 'connect',
    url: 'wss://synthetic.invalid/socket.io/',
    headers: syntheticHeaders('synthetic-probe-secret'),
  }, run);
  assert.equal(sockets.length, 1);
  sockets[0].handlers.error({ code: 200, data: '503' });
  await session.cleanupTask;
  assert.equal(session.busy, false);
  assert.equal(await session.runSelfCheck(), 'done');
  assert.equal(sockets.length, 5);
  for (let i = 1; i <= 4; i++) {
    assert.equal(sockets[i].tokenAtConnect, 'synthetic-probe-secret');
    assert.equal(sockets[i].opts.skipServerCertVerification, false);
  }
  assert.equal(sockets[1].opts.proxy, undefined);
  assert.equal(sockets[1].opts.minSupportTlsProtocol, undefined);
  assert.equal(sockets[2].opts.proxy, 'no-proxy');
  assert.equal(sockets[2].opts.minSupportTlsProtocol, undefined);
  assert.equal(sockets[3].opts.proxy, undefined);
  assert.equal(sockets[3].opts.minSupportTlsProtocol, 1);
  assert.equal(sockets[4].opts.proxy, 'no-proxy');
  assert.equal(sockets[4].opts.minSupportTlsProtocol, 1);

  const report = diag.render('1.2.5(1002005)', 'HarmonyOS / 2in1');
  for (const profile of ['base', 'noproxy', 'tls12', 'noproxy_tls12']) {
    assert.match(report, new RegExp(`ws_probe profile=${profile} result=err sdk=200 http=400`));
  }
  assert.equal(report.includes('skipcert'), false);
  assert.equal(report.includes('alloff'), false);
  assert.equal(report.includes('synthetic.invalid'), false);
  assert.equal(report.includes('synthetic-probe-secret'), false);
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

test('Mac normal join 2002 never auto-force-joins and only explicit forceJoin sends forceJoinConfirmed', async () => {
  const bodies = [];
  let respondCode = 2002;
  const { session } = setup(c => {
    if (c.op === 'select_device') return { selectionValid: true, macTarget: true, harmonyHost: false };
    if (c.op === 'join') {
      bodies.push([c.forceJoin === true, c.forceJoinConfirmed === true]);
      return { request: { id: bodies.length, url: 'https://synthetic.invalid/join', headers: {}, body: c.forceJoin ? '{"force_join":true}' : '{"force_join":false}' }, cursorTarget: 'mac' };
    }
    if (c.op === 'join_response') {
      return respondCode === 2002
        ? { roomJoined: false, joinPassed: false, joinHttp: 200, joinCode: 2002, error: 'remote_session_busy' }
        : { roomJoined: true, joinPassed: true, joinHttp: 200, joinCode: 0, cursorTarget: 'mac' };
    }
    if (c.op === 'session_cancel') return {};
  }, {
    http: { RequestMethod: { POST: 1 }, HttpDataType: { STRING: 1 }, createHttp: () => ({
      request: async () => ({ responseCode: 200, result: '{}' }), destroy() {} }) },
  });
  Object.assign(session, { busy: false, foreground: true, selected: key, cursorTargetOs: 'mac', prepareVideo: async () => true });

  // Normal Mac connect hits 2002: exactly one non-forced join, no silent force escalation.
  await session.joinConfirmed(key);
  assert.deepEqual(bodies, [[false, false]]);
  assert.match(session.text, /Mac 正在被其他设备控制.*设备详情确认接管/);
  assert.doesNotMatch(session.text, /连接失败：/);

  // H.264 retry path never carries forceJoin even if caller asks.
  session.busy = false; session.selected = key; session.cursorTargetOs = 'mac'; session.hevcJoin2002Retries = 2;
  await session.joinConfirmed(key, true, true);
  assert.deepEqual(bodies, [[false, false], [false, false]]);

  // Explicit user-confirmed takeover sends forceJoinConfirmed once and does not loop on 2002.
  session.busy = false; session.selected = key; session.cursorTargetOs = 'mac';
  await session.joinConfirmed(key, false, true);
  assert.deepEqual(bodies, [[false, false], [false, false], [true, true]]);
  assert.match(session.text, /Mac 接管未完成（2002）/);
  assert.doesNotMatch(session.text, /连接失败：/);

  // Non-2002 rejection of explicit Mac force_join also gives a clear non-fatal Chinese message.
  respondCode = 2007;
  bodies.length = 0;
  const origResponse = session.command.bind(session);
  session.command = async command => {
    const r = await origResponse(command);
    if (command.op === 'join_response') return { roomJoined: false, joinPassed: false, joinHttp: 400, joinCode: 2007, error: 'join_room_rejected_2007' };
    return r;
  };
  session.busy = false; session.selected = key; session.cursorTargetOs = 'mac';
  await session.joinConfirmed(key, false, true);
  assert.match(session.text, /Mac 接管被拒绝或未完成（服务代码 2007），可直接重试普通连接/);
  assert.doesNotMatch(session.text, /连接失败：/);

  // Subsequent ordinary Mac join still runs non-forced.
  respondCode = 0;
  session.command = origResponse;
  session.busy = false; session.selected = key; session.cursorTargetOs = 'mac';
  await session.joinConfirmed(key);
  assert.deepEqual(bodies.at(-1), [false, false]);
  assert.equal(session.busy, true);
  clearInterval(session.timer); session.timer = -1; session.busy = false; session.epoch++;
});

test('Mac assistance platform 4 joins with macTarget and leaves only its verified route', async () => {
  for (const flagPresent of [true, false]) {
    const events = [];
    const sentUrls = [];
    let leaveAttempts = 0;
    const leaveUrl = 'https://api.nrd.nie.163.com/api/v1/room/clear/remote-publisher/verified-local-route';
    const { session, view } = setup(c => {
      if (c.op === 'assist_join') return {
        assistanceTarget: 'assistance:opaque-mac', cursorTarget: 'mac',
        request: { id: 7, url: 'https://synthetic.invalid/assist', headers: {}, body: '{}' },
      };
      if (c.op === 'join_response') return { roomJoined: true, joinPassed: true, cursorTarget: 'mac' };
      if (c.op === 'session_cancel') {
        events.push('cancel');
        return {
          roomJoined: true, leaveGeneration: 77,
          ...(flagPresent ? { assistanceLeave: true } : {}),
          leaveRequest: { url: leaveUrl, headers: {}, body: '', participantBinding: 'registered_device' },
        };
      }
      if (c.op === 'finish_leave') {
        if (!c.retry) { events.push('ack'); return { leaveConfirmed: true }; }
        events.push('retry-route');
        return { leaveRequest: { url: leaveUrl, headers: {}, body: '', participantBinding: 'registered_device' } };
      }
    }, {
      http: { RequestMethod: { POST: 1 }, HttpDataType: { STRING: 1 }, createHttp: () => {
        return { async request(url) {
          sentUrls.push(url);
          if (url === leaveUrl && ++leaveAttempts === 1) return { responseCode: 503, result: '{}' };
          return { responseCode: 200, result: '{"code":0}' };
        }, destroy() {} };
      } },
    });
    Object.assign(session, { busy: false, foreground: true, selected: '', prepareVideo: async () => true, refreshEndedRoom: async () => {} });
    view.devices = [{ key: 'a'.repeat(64), participants: ['someone'] }];
    let joined=0;
    assert.equal(session.prepareAssistance('mac-partner', 'code123',()=>{joined++;}), true);
    await session.joinAssistance();
    assert.equal(joined,1);
    assert.equal(session.assistanceJoined,undefined);
    assert.equal(session.macTarget, true);
    assert.equal(session.cursorTargetOs, 'mac');
    assert.equal(session.selected, 'assistance');
    assert.equal(session.assistanceTarget, 'assistance:opaque-mac');

    let ownedRefreshes = 0;
    session.refreshParticipant = async () => { ownedRefreshes++; return false; };
    // Simulate an in-flight owned-list refresh that returns nothing useful: must not overwrite assistance routing.
    await session.cancel('user_disconnect');
    assert.equal(ownedRefreshes, 0, 'assistance leave never relies on my_binded_devices refresh');
    assert.equal(cloudCleanByWholeDevice(sentUrls), false);
    const leavePosts = sentUrls.filter(url => !url.startsWith('https://synthetic.invalid/assist'));
    assert.ok(leavePosts.length > 0 && leavePosts.every(url => url === leaveUrl), 'only the verified participant clear URL is posted: '+JSON.stringify(sentUrls));
    assert.equal(session.cloudCleanupUnconfirmed, false);
    assert.equal(session.pendingLeaveGeneration, undefined);
    assert.ok(events.includes('ack'));
    clearInterval(session.timer); session.timer = -1;
  }
});

function cloudCleanByWholeDevice(urls) {
  return urls.some(url => url.includes('/room/clear/by_device/'));
}

test('assistance leave without a verified participant never guesses a route or clears the whole machine', async () => {
  const posted = [];
  const { session, view } = setup(c => {
    if (c.op === 'session_cancel') return {
      roomJoined: true, leaveGeneration: 88, assistanceLeave: true,
      leaveRequest: { url: 'https://synthetic.invalid/should-not-send', headers: {}, body: '', participantBinding: 'unobserved' },
    };
    if (c.op === 'finish_leave') {
      if (!c.retry) return { leaveConfirmed: true };
      return { leaveUnconfirmed: true };
    }
  }, {
    http: { RequestMethod: { POST: 1 }, HttpDataType: { STRING: 1 }, createHttp: () => ({
      async request(url) { posted.push(url); return { responseCode: 200, result: '{"code":0}' }; },
      destroy() {},
    }) },
  });
  Object.assign(session, { busy: true, roomJoined: true, selected: 'assistance', assistanceTarget: 'assistance:mac', refreshEndedRoom: async () => {} });
  view.devices = [];
  await session.cancel('user_disconnect');
  clearInterval(session.timer); session.timer = -1;
  assert.deepEqual(posted, []);
  assert.equal(session.cloudCleanupUnconfirmed, false);
  assert.equal(session.pendingLeaveGeneration, undefined);
  assert.doesNotMatch(session.text, /云端清理|刷新设备列表|资源已释放/);

  // If native retry has no participant route, finishLeave surfaces pending and never posts by_device clear.
  const calls = [];
  const retrySession = setup(c => {
    if (c.op === 'session_cancel') return { roomJoined: true, leaveGeneration: 89, assistanceLeave: true };
    if (c.op === 'finish_leave') { calls.push(c); return { leaveUnconfirmed: true }; }
  }, {
    http: { RequestMethod: { POST: 1 }, HttpDataType: { STRING: 1 }, createHttp: () => ({
      async request(url) { posted.push(url); return { responseCode: 200, result: '{"code":0}' }; },
      destroy() {},
    }) },
  });
  Object.assign(retrySession.session, { busy: true, roomJoined: true, selected: 'assistance', assistanceTarget: 'assistance:mac', refreshEndedRoom: async () => {} });
  await retrySession.session.cancel('user_disconnect');
  assert.deepEqual(posted, []);
  assert.deepEqual(calls, []);
  assert.equal(retrySession.session.cloudCleanupUnconfirmed, false);
  assert.equal(retrySession.session.pendingLeaveGeneration, undefined);
  assert.doesNotMatch(retrySession.session.text, /云端清理|刷新设备列表|资源已释放/);
  clearInterval(retrySession.session.timer); retrySession.session.timer = -1;
});

test('Windows 2002 busy and owned room participant refresh behavior remain unchanged', async () => {
  const { session } = setup(c => {
    if (c.op === 'select_device') return { selectionValid: true, macTarget: false, harmonyHost: false };
    if (c.op === 'join') return { request: { id: 1, url: 'https://synthetic.invalid/join', headers: {}, body: '{"force_join":false}' } };
    if (c.op === 'join_response') return { joinCode: 2002, error: 'remote_session_busy' };
    if (c.op === 'session_cancel') return {};
  }, {
    http: { RequestMethod: { POST: 1 }, HttpDataType: { STRING: 1 }, createHttp: () => ({
      request: async () => ({ responseCode: 200, result: '{}' }), destroy() {} }) },
  });
  Object.assign(session, { busy: false, selected: key, cursorTargetOs: '', harmonyTargetKey: '', prepareVideo: async () => true });
  await session.joinConfirmed(key);
  assert.equal(session.joinBusy, true);
  assert.equal(session.joinBusyDeviceKey, key);
  assert.equal(session.lastFailure, '目标设备正在被其他设备控制（2002）');

  // Ordinary owned room without verifiedOnly still refreshes participant route on retry.
  let refreshes = 0;
  const owned = setup(c => {
    if (c.op === 'session_cancel') return {
      roomJoined: true, leaveGeneration: 91,
      leaveRequest: { url: 'https://synthetic.invalid/owned', headers: {}, body: '', participantBinding: 'unobserved' },
    };
    if (c.op === 'finish_leave') return c.retry
      ? { leaveRequest: { url: 'https://synthetic.invalid/owned-route', headers: {}, body: '', participantBinding: 'registered_device' } }
      : { leaveConfirmed: true };
  }, {
    http: { RequestMethod: { POST: 1 }, HttpDataType: { STRING: 1 }, createHttp: () => ({
      request: async () => ({ responseCode: 200, result: '{"code":0}' }), destroy() {} }) },
  });
  Object.assign(owned.session, { busy: true, roomJoined: true, selected: key, refreshEndedRoom: async () => {},
    refreshParticipant: async () => { refreshes++; return true; } });
  await owned.session.cancel('user_disconnect');
  assert.ok(refreshes >= 1, 'owned room still refreshes participants before retry');
  assert.equal(owned.session.cloudCleanupUnconfirmed, false);
  clearInterval(owned.session.timer); owned.session.timer = -1;
  clearInterval(session.timer); session.timer = -1;
});

test('release cancels queued security requests synchronously and subsequent sends use the new revision',async()=>{
  const signals=[];
  const {session,calls}=setup(c=>c.op==='peer_setting'?{sent:true}:undefined,{
    cancelNativeSettings:(room,revision)=>signals.push([room,revision]),
    center:{view:{autoLockSupported:true}}
  });
  let resume;
  Object.assign(session,{cursorTargetOs:'mac',peer:true,peerGeneration:73,chain:new Promise(resolve=>{resume=resolve;})});
  const pending=session.setting({kind:'auto_lock',enabled:true,confirmed:true});
  session.releaseInputs();
  assert.deepEqual(signals,[[73,1]]);
  resume();
  assert.equal(JSON.parse(await pending).error,'setting_cancelled');
  await session.chain;
  assert.equal(calls.filter(c=>c.op==='peer_setting').length,0);
  await session.setting({kind:'auto_lock',enabled:true,confirmed:true});
  const setting=calls.find(c=>c.op==='peer_setting');
  assert.equal(setting.settingRevision,1);
  assert.equal(setting.roomGeneration,73);
});

test('Mac display and file commands carry the room, reject stale queues and release input gates on denial', async () => {
  const { session, calls } = setup(() => ({ error: 'unavailable' }));
  Object.assign(session, { peer: true, peerGeneration: 73, cursorTargetOs: 'mac', macTools: true, controlEcho: true,
    windowActive: true, foreground: true, releaseInputs() {}, latestDisplay: { selectedScreen: 4,
      screens: [{ id: 0, screenType: 0 }, { id: 4, screenType: 1 }, { id: 7, screenType: 2 }] } });
  const op = (action, id) => ({ op: 'peer_advanced', event: { action, id, confirmed: true } });
  for (const command of [op('delete_virtual_screen', 4), op('super_screen')]) {
    const result = session.advancedCommand(command);
    assert.equal(session.displayBlocked, true);
    await result;
    assert.equal(session.displayBlocked, false);
  }
  await session.advancedCommand({ op: 'peer_files_status' });
  assert.deepEqual(calls.map(c => c.roomGeneration), [73, 73, 73]);
  assert.ok(calls.every(c => !('toolRoom' in c)));
  const file = session.advancedCommand({ op: 'peer_files_read' });
  session.peerGeneration++;
  assert.equal(JSON.parse(await file).error, 'session_changed');
  session.latestDisplay.virtualDisplay = { pending: true };
  assert.equal(session.advancedAllowed(op('super_screen')), false);
  session.latestDisplay.virtualDisplay = undefined;
  session.latestDisplay.superScreen = { state: 'pending' };
  assert.equal(session.advancedAllowed(op('create_virtual_screen')), false);
  session.latestDisplay.superScreen = undefined;
  session.selected = 'assistance';
  assert.equal(session.advancedAllowed(op('switch_screen', 0)), false);
  assert.equal(session.advancedAllowed(op('set_display_mode', 0)), false);
  for (const id of [4, 7]) assert.equal(session.advancedAllowed(op('switch_screen', id)), false);
  assert.equal(calls.length, 3);
});

test('static Mac login frame recovers input on same-epoch exit from readOnlyInventory without hanging mask or timeout', async () => {
  let metrics = { running: true, generation: 1, rendered: 1, videoEpoch: 3, renderedEpoch: 3, width: 1920, height: 1080, nowMs: 5000, lastFrameMs: 2500 };
  let video = { ready: true, running: true, generation: 1, codec: 2, width: 1920, height: 1080, rendered: 1 };
  let display = {
    displayEpoch: 3, inventoryReceived: false, inventoryReadOnly: true,
    inputBlocked: true, displayPending: false, displayError: null,
    rejectedInventories: 1, lastInventoryRejection: 'screen_geometry_missing',
    screens: [],
  };
  const { session, advanceTime } = setup(
    c => c.op === 'peer_metrics' ? sampleNetwork(display) : c.op === 'peer_release_all' ? { sent: true } : undefined,
    {
      videoMetrics: () => JSON.stringify(metrics),
      videoStatus: () => JSON.stringify(video),
      center: { sample() {} },
    },
  );
  Object.assign(session, {
    busy: true, closing: false, peer: true, answered: true, controlOpen: true,
    controlOpenedAt: Date.now() - 25000, answerAt: Date.now() - 25000,
    roomCodec: 2, videoCodecPreference: 0, cursorTargetOs: 'mac', displayEpoch: 3,
  });
  // Enter read-only inventory on epoch 3.
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.firstFrame, false);
  assert.equal(session.readOnlyFrameRendered, true);
  assert.equal(session.initialFrameTimedOut(), false);
  assert.equal(session.hevcFallbackTimedOut(), false);

  // Exit read-only inventory on the EXACT SAME epoch 3 while frame stays static (2500ms old).
  display = {
    displayEpoch: 3, inventoryReceived: true, inventoryReadOnly: false,
    inputBlocked: false, displayPending: false, displayError: null,
    rejectedInventories: 1, screens: [{ id: 0, screenType: 0 }],
  };
  advanceTime(1100);
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.inventoryNeedsFrame, false);
  assert.equal(session.firstFrame, true);
  assert.equal(session.initialFrameTimedOut(), false);
  assert.equal(session.hevcFallbackTimedOut(), false);

  // If epoch DOES advance to 4, static frame stays blocked and mask/timeout guard does NOT bypass epoch change.
  display = {
    displayEpoch: 3, inventoryReceived: false, inventoryReadOnly: true,
    inputBlocked: true, displayPending: false, displayError: null,
    rejectedInventories: 2, lastInventoryRejection: 'screen_track_ambiguous',
    screens: [],
  };
  advanceTime(1100);
  await session.readMetrics();
  display = {
    displayEpoch: 4, inventoryReceived: true, inventoryReadOnly: false,
    inputBlocked: false, displayPending: false, displayError: null,
    rejectedInventories: 2, screens: [{ id: 0, screenType: 0 }],
  };
  metrics = { ...metrics, videoEpoch: 4, renderedEpoch: 4, nowMs: 7000, lastFrameMs: 2500 };
  advanceTime(1100);
  await session.readMetrics();
  session.readVideo();
  assert.equal(session.firstFrame, false);
  assert.equal(session.readOnlyFrameRendered, false);
});

test('Rust fallback failure tries HTTPS polling on same candidate, then fails over to next candidate and records candIdx', async () => {
  const { sockets, webSocket } = createSocketTracker();
  const nextCalls = [];
  const pollingCalls = [];
  let pollIdx = 0;
  const { session, calls, diag } = setup(command => {
    if (command.op === 'signal_next_candidate') {
      nextCalls.push(command);
      return {
        signal: { state: 'engine_wait', message: 'waiting_for_engine_open', signalingCandidates: 2, candidateIndex: 1, wsConnectTimeoutMs: 12000 },
        actions: [{ kind: 'connect', url: 'wss://node2.invalid/socket.io/?transport=websocket&EIO=4', headers: syntheticHeaders('tok-2') }],
      };
    }
    if (command.op === 'ws_poll') {
      pollIdx++;
      if (pollIdx === 1) {
        return { status: 'error', http: 0, code: 0, detail: 'tls_alert', alert: 'unexpected_message', dir: 'recv', frames: [{ type: 'error' }] };
      }
      return { status: 'open', http: 101, code: 0, detail: '', frames: [] };
    }
    return undefined;
  }, {
    webSocket,
    http: {
      RequestMethod: { GET: 'GET', POST: 'POST' },
      HttpDataType: { STRING: 0 },
      HttpProtocol: { HTTP1_1: 0 },
      createHttp: () => ({
        request: async (url, options) => {
          pollingCalls.push({ url, options });
          return { responseCode: 502, result: '' };
        },
        destroy() {},
      }),
    },
    setInterval: () => 1,
    clearInterval() {},
  });
  Object.assign(session, { busy: true });
  const run = session.epoch;
  await session.apply({
    signal: { state: 'engine_wait', message: 'waiting_for_engine_open', signalingCandidates: 2, candidateIndex: 0, wsConnectTimeoutMs: 12000 },
    actions: [{ kind: 'connect', url: 'wss://node1.invalid/socket.io/?transport=websocket&EIO=4', headers: syntheticHeaders('tok-1') }],
  }, run);
  assert.equal(sockets.length, 1);
  sockets[0].handlers.error({ code: 200, data: '400' });
  await session.rustTick(run);
  await flush();
  await flush();
  assert.equal(pollingCalls.length, 1);
  assert.equal(pollingCalls[0].url.startsWith('https://node1.invalid/socket.io/?EIO=4&transport=polling&t='), true);
  assert.equal(pollingCalls[0].options.header['X-NRD-CONTROLLING'], '0');
  assert.equal(pollingCalls[0].options.header['streamer_version'], 'V3.1.14');
  assert.equal(pollingCalls[0].options.header['streamer_flag'], '{"sdp_flags":{"gzip_sdp":false}}');
  assert.equal(pollingCalls[0].options.maxRedirects, 0);
  assert.equal(pollingCalls[0].options.remoteValidation, 'system');
  assert.equal(nextCalls.length, 1);
  assert.equal(sockets.length, 2);
  assert.equal(session.isClosing, false);
  assert.equal(calls.filter(c => c.op === 'session_cancel').length, 0);
  const report = diag.render('1.2.11(1002011)', 'HarmonyOS / 2in1');
  assert.match(report, /signal_meta candidates=2 wsTimeoutMs=12000 candIdx=0/);
  assert.match(report, /signal_meta candidates=2 wsTimeoutMs=12000 candIdx=1/);
  assert.match(report, /fallback_failure phase=pre_upgrade sdk=0 http=0 detail=tls_alert dir=recv alert=unexpected_message candIdx=0/);
  assert.match(report, /polling_requested phase=pre_upgrade sdk=0 http=0 candIdx=0/);
  assert.match(report, /polling_failure phase=pre_upgrade sdk=0 http=502 detail=http candIdx=0/);
  assert.equal(report.includes('node1.invalid'), false);
  assert.equal(report.includes('node2.invalid'), false);
  assert.equal(report.includes('tok-1'), false);
  assert.equal(report.includes('tok-2'), false);
});

test('control refusal shows only the bounded ACK code even when disconnect fails', async () => {
  for (const [termReason, ackCode, expected] of [
    ['ack_rejected', 900005, '当前账号已有其他远控会话，请先断开其他会话后重试（900005）。'],
    ['ack_rejected', 321, '信令服务拒绝了控制请求（321）。'],
    ['ack_rejected', 0, '信令服务拒绝了控制请求（0）。'],
    ['ack_rejected', '900005', '连接失败：signal_closed'],
    ['ack_rejected', 1.5, '连接失败：signal_closed'],
    ['ack_rejected', 1000000, '连接失败：signal_closed'],
    ['ack_format_error', 900005, '连接失败：signal_closed'],
  ]) {
    const { session } = setup();
    session.controlOpen = false;
    const signal = { state: 'failed', termReason, ackCode, message: 'control_refused_or_malformed' };
    const actions = [{kind:'close'}];
    if (ackCode === 321) {
      session.ws = { send: async () => { throw new Error('disconnected'); }, close: async () => {} };
      actions.unshift({kind:'text',text:'41'});
    }
    await session.apply({signal,actions},session.epoch);
    assert.equal(session.text, expected);
  }
});

test('protocol terminal precedes cancellation and never reports the payload', async () => {
  for (const termReason of ['recv_eio_close', 'recv_sio_disconnect', 'recv_sio_connect_error', 'ack_rejected',
    'ack_format_error', 'ack_extra_items', 'ack_missing_client_id', 'ack_missing_ice_servers', 'ack_bad_ice_id',
    'ack_app_id_mismatch', 'parse_error']) {
    const { session, diag } = setup();
    const state = ['recv_eio_close', 'recv_sio_disconnect'].includes(termReason) ? 'closed' : 'failed';
    const signal = { state, termReason, ackCode: 900005, message: 'opaque', socketConnected: true,
      controlAck: false, textFrames: 3, offers: 0, candidateIndex: 1 };
    await session.apply({ signal, actions: [{ kind: 'text', text: '41' }, { kind: 'close' }] }, session.epoch);
    const report = diagnosticText(diag);
    const ack = termReason === 'ack_rejected' ? '900005' : 'none';
    const summary = report.indexOf('signal_terminal termReason=' + termReason + ' closeCode=none ackCode=' + ack +
      ' state=' + state + ' socketConnected=true controlAck=false textFrames=3 offers=0 candIdx=1');
    assert.ok(summary >= 0 && report.indexOf('cancel source=signal_closed') > summary);
    assert.equal(report.split('signal_terminal').length, 2);
    assert.ok(!report.includes('opaque'));
  }
});

test('Rust WS Close, bare EOF and deferred write failures carry only bounded diagnostics', async () => {
  for (const [detail, closeCode, dir, term] of [
    ['closed', 1000, 'recv', 'ws_close'], ['closed', 1008, 'recv', 'ws_close'],
    ['closed', null, 'recv', 'ws_close'], ['eof', null, 'recv', 'ws_eof'],
    ['tls_eof', null, 'recv', 'ws_eof'], ['send_failed', null, 'send_40', 'send_40_failed'],
    ['send_timeout', null, 'send_control', 'send_control_failed'],
  ]) {
    const closed = detail === 'closed' || detail === 'eof';
    const result = { status: closed ? 'closed' : 'error', detail, closeCode, dir, reason: 'opaque',
      frames: [{ type: closed ? 'close' : 'error' }] };
    const { session, diag } = setup(undefined, { wsCall: async () => JSON.stringify(result) });
    session.rustSig = true;
    await session.apply({ signal: { state: 'control_wait', socketConnected: true, textFrames: 2,
      controlAck: false, offers: 0, candidateIndex: 0 } }, session.epoch);
    await session.rustTick(session.epoch);
    const report = diagnosticText(diag);
    assert.ok(report.includes('signal_terminal termReason=' + term + ' closeCode=' + (closeCode ?? 'none') +
      ' ackCode=none state=control_wait socketConnected=true controlAck=false textFrames=2 offers=0 candIdx=0'));
    assert.ok(!report.includes('opaque') && !report.includes('sdk=1000'));
  }
});

test('handshake enqueue failure and rejection are classified before bridge cleanup', async () => {
  for (const [action, term] of [
    [{ kind: 'text', text: '40' }, 'send_40_failed'],
    [{ kind: 'text', text: '451-11[opaque]' }, 'send_control_failed'],
    [{ kind: 'binary', base64: 'AA==' }, 'send_control_failed'],
  ]) {
    const { session, diag } = setup();
    session.ws = { send: async () => { if (action.kind === 'binary') throw Error('opaque'); return false; } };
    await assert.rejects(session.apply({ actions: [action] }, session.epoch));
    const report = diagnosticText(diag);
    assert.ok(report.includes('termReason=' + term) && !report.includes('opaque'));
  }
});

test('terminal whitelist drops arbitrary labels, non-integers and out-of-range codes', () => {
  const { diag } = setup();
  for (const code of ['900005', 1000000, -1, 123.5, NaN]) {
    diag.addSignalTerminal(1, 'ack_rejected', { state: 'opaque', ackCode: code }, 1000);
    diag.addSignalTerminal(1, 'ws_close', { state: 'opaque' }, code);
  }
  diag.addSignalTerminal(1, 'opaque', { state: 'opaque', textFrames: 'opaque', offers: -5,
    socketConnected: 'opaque', controlAck: 'opaque', candidateIndex: 999 });
  const report = diagnosticText(diag);
  assert.ok(!/opaque|ackCode=\d|closeCode=\d/.test(report));
  assert.ok(report.includes('termReason=unknown closeCode=none ackCode=none state=unknown ' +
    'socketConnected=false controlAck=false textFrames=-1 offers=-1 candIdx=-1'));
});

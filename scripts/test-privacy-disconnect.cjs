// Run with Node 24. Exercise the actual ArkTS methods without a device or native bridge.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { runInNewContext } = require('node:vm');
const read = file => readFileSync(join(__dirname, '..', file), 'utf8');
const client = read('entry/src/main/ets/pages/SessionClient.ets');
const peer = read('rust/src/peer.rs');
assert.doesNotMatch(client + peer, /peer_restore_privacy/);
const end = peer.slice(peer.indexOf('Some("peer_end_media")'), peer.indexOf('Some("peer_video_request")'));
assert.match(end, /begin_end_media/);
assert.match(end, /detach_selected/);
assert.doesNotMatch(end, /setting\(|privacy_restore/);
const method = start => {
  const offset = client.indexOf(start);
  assert.ok(offset > 0);
  return client.slice(offset, client.indexOf('\n  }', offset) + 4);
};
const center = { view: { privacyCurrent: 1 } };
const sent = [];
let ok = true;
const env = { center, hilog: { info() {} }, invoke: async json => {
  sent.push(JSON.parse(json).event.value);
  return JSON.stringify({ sent: ok });
} };
const session = runInNewContext(stripTypeScriptTypes(`new class {
  ${method('private privacyReplacement(')}
  ${method('async setting(request:')}
  ${method('private async pollMulti(')}
}()`), env);
let inventory = { inventoryReceived: true, screens: [{ id: 0 }, { id: 5 }] };
const switches = [];
Object.assign(session, { busy: true, foreground: true, windowActive: true, controlOpen: true,
  primaryScreen: 0, primaryAttached: true, surface: 'surface', epoch: 1, chain: Promise.resolve(),
  detachedScreens: new Map(), detailSettingAllowed: () => true,
  multi: { snapshot: () => inventory, poll: async () => {} },
  switchMultiPrimary: async id => switches.push(id) });
const change = value => session.setting({ kind: 'privacy', value, confirmed: true });
(async () => {
  const next = { inventoryReceived: true, currentReported: 7, screens: [{ id: 5 }, { id: 7 }],
    streams: [{ screenId: 0, open: true, error: 'screen_removed' }] };
  ok = false;
  await change(3);
  assert.equal(session.privacySwitchUntil, 0);
  ok = true;
  await change(3);
  const target = patch => session.privacyReplacement({ ...next, ...patch });
  assert.equal(target(), -1);
  center.view.privacyCurrent = 3;
  assert.equal(target({ captureReported: 5 }), -1);
  assert.equal(target({ screens: [...next.screens, { id: 8 }] }), -1);
  assert.equal(target({ screens: [...next.screens, { id: 0 }] }), -1);
  session.detachedScreens.set(7, 1);
  assert.equal(target(), -1);
  session.detachedScreens.clear();
  inventory = next;
  await session.pollMulti();
  assert.deepEqual(switches, [7]);
  assert.equal(target(), -1);
  session.primaryScreen = 7;
  await change(1);
  center.view.privacyCurrent = 1;
  assert.equal(target({ screens: [{ id: 0 }, { id: 5 }], currentReported: 0,
    streams: [{ screenId: 7, open: true, error: 'screen_removed' }] }), 0);
  assert.deepEqual(sent, [3, 3, 1]);
  const desktop=read('entry/src/main/ets/pages/RemoteDesktop.ets');
  const actions=[], timers=[], remembered=[];
  let tracks=0, saved=3;
  const live={selected:'a'.repeat(64),generation:7,busy:true,firstFrame:false,requestVideoTrack:async()=>{tracks++;}};
  const ui=runInNewContext(stripTypeScriptTypes(`new class {
    ${desktop.slice(desktop.indexOf('private async applyPrivacy('),desktop.indexOf('private privacyStatus('))}
    ${desktop.slice(desktop.indexOf('private quality('),desktop.indexOf('\n  }',desktop.indexOf('private customBitrate('))+4)}
  }()`),{session:live,center:{apply:async event=>{actions.push(event);return true;}},setTimeout:fn=>timers.push(fn)});
  Object.assign(ui,{visible:true,controlEnabled:true,privacyRequestId:0,securityReady:()=>true,centerView:{privacyCurrent:1,privacySupport:2},
    preferences:{saveVideoQuality:async()=>{},loadDevicePrivacy:()=>saved,saveDevicePrivacy:async(k,v)=>remembered.push(v)}});
  const restore=async()=>{ui.restoreRememberedPrivacy();await new Promise(resolve=>setImmediate(resolve));};
  await restore();live.firstFrame=true;ui.centerView.privacySupport=1;await restore();
  assert.equal(actions.length,0);
  ui.centerView.privacySupport=2;await restore();await restore();
  assert.equal(actions.length,1);assert.equal(actions[0].value,3);assert.equal(tracks,1);
  ui.centerView.privacyCurrent=3;timers.shift()();assert.equal(tracks,2);
  live.generation++;ui.centerView.privacyCurrent=1;await restore();assert.equal(tracks,3);
  live.generation++;ui.centerView.privacyCurrent=3;timers.shift()();assert.equal(tracks,3);
  saved=2;ui.centerView.privacyCurrent=1;await restore();assert.equal(actions.at(-1).value,2);
  assert.deepEqual(remembered,[]);await ui.applyPrivacy(1,live.selected,live.generation,true);assert.deepEqual(remembered,[0]);
  ui.customBitrate(37);ui.customBitrate(501);assert.equal(actions.at(-1).customBps,37000000);
  live.generation++;saved=3;ui.centerView.privacyCurrent=0;
  const count=actions.length;await restore();assert.equal(actions.length,count);
  ui.privacyReadAt-=3100;await restore();assert.equal(actions.length,count+1);
  ui.centerView.privacyCurrent=1;ui.privacyRetryAt=Date.now()-1;await restore();assert.equal(actions.length,count+2);
  ui.privacyRetryAt=Date.now()-1;await restore();await restore();assert.equal(actions.length,count+2);
  live.generation++;await restore();await ui.applyPrivacy(1,live.selected,live.generation,true);await restore();
  assert.equal(actions.at(-1).value,1);assert.equal(ui.privacyRecall,'已清除记忆');
  const panel=read('entry/src/main/ets/pages/RemoteOperationsPanel.ets');
  assert.match(panel,/if\(this.route==='bitrate'\)\{\s*BitrateSlider\(/);
  const display=panel.slice(panel.indexOf("if(this.route==='display'){"),panel.indexOf("if(this.route==='security'){"));
  assert.doesNotMatch(display,/BitrateSlider\(/);
  const controls=read('entry/src/main/ets/pages/RemoteDisplayControls.ets');
  assert.match(display,/RemoteDisplayControls\([\s\S]+onCustom: \(\) => this.open\('bitrate'\)/);
  assert.equal(controls.match(/this.qualityChoice\(/g).length,4);
  assert.ok(controls.indexOf(".id('openCustomBitrate')")>controls.lastIndexOf('this.qualityChoice('));
  for(const [preset,rate] of [[2,2],[3,8],[4,20],[5,0]]){
    ui.customBitrate(37);assert.equal(ui.qa,6);assert.equal(ui.bitrateMbps,37);
    ui.quality(preset,'test');assert.equal(ui.qa,preset);assert.equal(ui.bitrateMbps,rate);
    assert.equal(actions.at(-1).customBps,undefined);
  }
  console.log('PASS delayed privacy report, bounded retry, manual override and display slider placement');
  console.log('PASS reconnect screen-off, retry isolation, wallpaper, explicit clear and Mbps conversion');
  console.log('PASS disconnect, explicit off, failed send, ambiguous inventory, detached screen, one-shot switch and return');
})().catch(error => { console.error(error); process.exitCode = 1; });

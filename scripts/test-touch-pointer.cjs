const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const read = name => fs.readFileSync(path.join(pages, name), 'utf8');
const desktop = read('RemoteDesktop.ets');
function method(start, end) {
  const from = desktop.indexOf('  private ' + start + '(');
  const to = desktop.indexOf('  private ' + end + '(', from + 1);
  assert.ok(from >= 0 && to > from);
  return desktop.slice(from, to);
}

const models = ['MobileTouch.ts', 'MobileInput.ts', 'VirtualMouse.ts', 'RemoteInteractionModel.ts', 'TrackpadGestures.ts']
  .map(name => read(name).replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')).join('\n');
const trackpadWiring = desktop.slice(desktop.indexOf('  private trackpad:'), desktop.indexOf('  private offViewerDisplay:'));
const code = stripTypeScriptTypes(models + `
  class DesktopPage {
    ${trackpadWiring}
    ${method('setTouchMode', 'chooseInputMode')}
    ${method('physicalMouse', 'physicalAxis')}
    ${method('trackpadObservation', 'touchAction')}
    ${method('touchAction', 'cameraTouch')}
    ${method('handleTouch', 'showTouchCursor')}
    ${method('showTouchCursor', 'handleVirtualCanvas')}
  }
  ({ DesktopPage, MobileInput, TouchMode, TouchEventKind, VirtualMouse, usesLocalPointer });
`, { mode: 'transform' });
const sourceType = { Mouse: 1 };
const mouseAction = { Move: 1, Press: 2, Release: 3 };
const touchType = { Down: 1, Move: 2, Up: 3, Cancel: 4 };
const session = { windowsTarget: true };
const {
  DesktopPage, MobileInput, TouchMode, TouchEventKind, VirtualMouse, usesLocalPointer,
} = vm.runInNewContext(code, { SourceType: sourceType, MouseAction: mouseAction, TouchType: touchType,
  MouseButton: { Left: 1, Right: 2, Middle: 3 }, pcHost: { supported: false }, session, logTrackpadObservation() {}, logTrackpadShortcut() {},
  setTimeout: () => 1, clearTimeout() {} });
const point = (id, x, y) => ({ id, x, y });

function fixture() {
  const page = new DesktopPage();
  const events = [];
  const sink = batch => { events.push(...batch.map(e => ({ ...e }))); return true; };
  const mobile = new MobileInput(sink);
  Object.assign(page, { mobile, zoom: 1, virtualMouse: new VirtualMouse(),
    pressedTouchButtons: new Map(),
    dispatchOwned: (_owner, batch) => sink(batch),
    fitWidth: () => 1000, fitHeight: () => 500, inputAvailable: () => true,
    virtualContacts: { ready: () => true },
    motionOwner: { permits: () => true }, hardwareGates() {}, pointer: { mouse() {} } });
  page.touch.setGeometry({ viewportW: 1000, viewportH: 500, frameW: 1000, frameH: 500 });
  page.setTouchMode(TouchMode.Trackpad);
  let active = [];
  const send = (kind, points, time) => {
    const changed = kind === TouchEventKind.Down ? points.filter(p => !active.some(a => a.id === p.id)) : points;
    active = kind === TouchEventKind.Up ? [] : points;
    page.trackpad.handle(kind, active, changed, time);
  };
  return { page, events, mobile, send };
}

test('trackpad renders the coordinates it sends and virtual mouse keeps the same position', () => {
  const { page, events, mobile, send } = fixture();
  send(TouchEventKind.Down, [point(1, 300, 190)], 100);
  send(TouchEventKind.Move, [point(1, 400, 215)], 140);
  send(TouchEventKind.Up, [point(1, 400, 215)], 160);
  mobile.flush();
  assert.deepEqual(events, [{ action: 'mouse_move_absolute', abs_x: 0.6, abs_y: 0.55 }]);
  assert.equal(page.touchCursorActive, true);
  assert.deepEqual([page.cursorX, page.cursorY], [0.6, 0.55]);

  page.setTouchMode(TouchMode.VirtualMouse);
  assert.deepEqual([page.cursorX, page.cursorY], [0.6, 0.55]);
  page.virtualMouse.down(2, 400, 215, 200);
  assert.ok(page.virtualMouse.move(2, 500, 190, 1000, 500, 1));
  page.virtualAnchor();
  mobile.flush();
  assert.deepEqual(events.at(-1), { action: 'mouse_move_absolute', abs_x: 0.7, abs_y: 0.5 });
  assert.deepEqual([page.cursorX, page.cursorY], [0.7, 0.5]);
});

test('trackpad tap anchors the click and a long hold drags with the same pointer', () => {
  const { events, send } = fixture();
  const start = [point(1, 250, 125)];
  const end = [point(1, 300, 150)];
  send(TouchEventKind.Down, start, 100);
  send(TouchEventKind.Up, start, 150);
  send(TouchEventKind.Down, start, 300);
  send(TouchEventKind.Move, end, 900);
  send(TouchEventKind.Up, end, 920);
  assert.deepEqual(events, [
    { action: 'mouse_move_absolute', abs_x: 0.5, abs_y: 0.5 },
    { action: 'mouse_press', button: 1 },
    { action: 'mouse_release', button: 1 },
    { action: 'mouse_move_absolute', abs_x: 0.5, abs_y: 0.5 },
    { action: 'mouse_press', button: 1 },
    { action: 'mouse_move_absolute', abs_x: 0.55, abs_y: 0.55 },
    { action: 'mouse_release', button: 1 },
  ]);
});

test('trackpad anchors two-finger scroll once and keeps right click at the shared pointer', () => {
  const { events, mobile, send } = fixture();
  const first = [point(1, 300, 200)];
  const pair = [first[0], point(2, 375, 200)];
  const scrolled = [point(1, 300, 240), point(2, 375, 240)];
  send(TouchEventKind.Down, first, 100);
  send(TouchEventKind.Down, pair, 120);
  send(TouchEventKind.Move, [point(1, 300, 220), point(2, 375, 220)], 140);
  send(TouchEventKind.Move, scrolled, 160);
  send(TouchEventKind.Up, scrolled, 180);
  mobile.flush();
  send(TouchEventKind.Down, first, 300);
  send(TouchEventKind.Down, pair, 320);
  send(TouchEventKind.Up, pair, 350);
  assert.deepEqual(events, [
    { action: 'mouse_move_absolute', abs_x: 0.5, abs_y: 0.5 },
    { action: 'mouse_scroll', delta_x: 0, delta_y: 120 },
    { action: 'mouse_move_absolute', abs_x: 0.5, abs_y: 0.5 },
    { action: 'mouse_press', button: 2 },
    { action: 'mouse_release', button: 2 },
  ]);
});

test('the page excludes overlay contacts before reconciling touches that lifted', () => {
  const { page, events } = fixture();
  const overlay = new Set([2]);
  Object.assign(page, {
    focusCanvas() {}, cameraTouch: () => false, cameraTouches: new Set([4]),
    virtualRuntime: {
      owns: id => overlay.has(id),
      observeContacts: ids => { if (!ids.includes(2)) overlay.delete(2); },
    },
    virtualMouseControls: { ownsPanelContact: id => id === 3 },
    virtualContacts: { reconcile() {}, ready: () => true },
    tablet: { reconcileBlocked() {} },
    motionOwner: { permits: () => true, release() {} },
  });
  const held = [point(1, 300, 200), point(2, 380, 200), point(3, 410, 200), point(4, 450, 200)];
  for (const type of [touchType.Down, touchType.Up]) {
    page.handleTouch({ type, touches: held, changedTouches: held, stopPropagation() {} });
  }
  assert.deepEqual(events.map(e => [e.action, e.button]), [
    ['mouse_move_absolute', undefined], ['mouse_press', 1], ['mouse_release', 1],
  ]);
});

function swipe(f, count, dx, dy, beforeLift = () => {}) {
  const start = Array.from({ length: count }, (_, id) => point(id, 200 + 35 * id, 200));
  const end = start.map(p => point(p.id, p.x + dx, p.y + dy));
  f.send(TouchEventKind.Down, start, 100);
  f.send(TouchEventKind.Move, end, 190);
  beforeLift(f);
  f.send(TouchEventKind.Up, end, 250);
  f.send(TouchEventKind.Up, end, 270);
}

test('the viewer sends one balanced Windows chord per completed trackpad direction', () => {
  for (const [count, dx, dy, modifiers, key] of [
    [3, 0, -100, [91], 9], [3, 0, 100, [91], 68],
    [3, -100, 0, [164, 160], 9], [3, 100, 0, [164], 9],
    [4, -100, 0, [91, 162], 37], [4, 100, 0, [91, 162], 39],
  ]) {
    const f = fixture();
    swipe(f, count, dx, dy, () => assert.deepEqual(f.events, []));
    const presses = [...modifiers, key];
    assert.deepEqual(f.events, [
      ...presses.map(key => ({ action: 'kbd_press', key })),
      ...presses.slice().reverse().map(key => ({ action: 'kbd_release', key })),
    ]);
  }
});

test('Windows chords respect the live target, overlay, input, and contact gates at lift', () => {
  try {
    for (const closeGate of [
      () => { session.windowsTarget = false; },
      page => { page.toolsOpen = true; },
      page => { page.inputAvailable = () => false; },
      page => { page.virtualContacts.ready = () => false; },
    ]) {
      session.windowsTarget = true;
      const f = fixture();
      swipe(f, 3, 0, -100, () => closeGate(f.page));
      assert.deepEqual(f.events, []);
    }
  } finally {
    session.windowsTarget = true;
  }

  const canceled = fixture();
  swipe(canceled, 3, 0, -100, f => f.send(TouchEventKind.Cancel, [], 220));
  assert.deepEqual(canceled.events, []);

  const scrolled = fixture();
  scrolled.send(TouchEventKind.Down, [point(1, 200, 200), point(2, 240, 200)], 100);
  scrolled.send(TouchEventKind.Move, [point(1, 200, 220), point(2, 240, 220)], 130);
  scrolled.page.trackpad.wheel.flush();
  const trio = [point(1, 200, 220), point(2, 240, 220), point(3, 280, 220)];
  const end = trio.map(p => point(p.id, p.x, p.y + 100));
  scrolled.send(TouchEventKind.Down, trio, 150);
  scrolled.send(TouchEventKind.Move, end, 240);
  scrolled.send(TouchEventKind.Up, end, 280);
  assert.deepEqual(scrolled.events.map(event => event.action), ['mouse_move_absolute', 'mouse_scroll']);
});

test('hardware mouse suppresses the software pointer and passes its position back to touch', () => {
  const { page } = fixture();
  page.physicalMouse({ source: sourceType.Mouse, action: mouseAction.Move, x: 200, y: 300, stopPropagation() {} });
  assert.equal(page.touchCursorActive, false);
  page.showTouchCursor();
  assert.equal(page.touchCursorActive, true);
  assert.deepEqual([page.cursorX, page.cursorY], [0.2, 0.6]);
  assert.deepEqual([TouchMode.Trackpad, TouchMode.VirtualMouse, TouchMode.Direct, TouchMode.Tablet].map(usesLocalPointer),
    [true, true, false, false]);
});

test('the viewer renders the shared local pointer in the two pointer modes', () => {
  assert.match(desktop, /if\(usesLocalPointer\(this.mode\)&&this.touchCursorActive[\s\S]*?Path\(\)[\s\S]*?id\('localPointer'\)/);
  assert.match(desktop, /viewPort\(\{x:0,y:0,width:16,height:25\}\)[\s\S]*?width\(this\.mobileFallbackView\.widthVp\)/);
});

test('keyboard keeps the pointer active and maps clicks back to the unshifted frame', () => {
  const { page } = fixture();
  const calls = [];
  Object.assign(page, {
    keyboard:true, panY:0, videoTransform:()=>({scale:1,x:0,y:-250}),
    pointer:{ mouse(...args){ calls.push(args); } },
    focusCanvas:vm.runInNewContext(stripTypeScriptTypes('class Page { '+method('focusCanvas','initialFocusReady')+' } Page.prototype.focusCanvas')),
  });
  assert.equal(page.pointerControlsVisible(), true);
  const press = () => page.physicalMouse({source:sourceType.Mouse,action:mouseAction.Press,
    button:1,x:400,y:100,stopPropagation(){}});
  press();
  assert.deepEqual(calls[0], ['down',1,0.4,0.7,true]);
  assert.equal(page.keyboard,true);
  page.toolsOpen=true;
  assert.equal(page.pointerControlsVisible(),false);
  page.toolsOpen=false;
  page.keyboard=false;
  page.focusCanvas=()=>{};
  press();
  assert.deepEqual(calls[1], ['down',1,0.4,0.2,true]);
});

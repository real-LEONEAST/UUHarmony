const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const modules = ['MobileInput.ts', 'MobileTouch.ts', 'TrackpadGestures.ts', 'TrackpadDiagnostics.ets'];
const source = modules.map(name => fs.readFileSync(path.join(pages, name), 'utf8')
  .replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')).join('\n');
const code = stripTypeScriptTypes(`${source}
  ({ MobileInput, TrackpadGestures, TrackpadWheel, TrackpadEnd, TouchMode, TouchEventKind, logTrackpadObservation });
`, { mode: 'transform' });

const logs = [];
const timers = new Map();
let nextTimer = 0;
const { MobileInput, TrackpadGestures, TrackpadWheel, TrackpadEnd, TouchMode, TouchEventKind, logTrackpadObservation } =
  vm.runInNewContext(code, {
    hilog: { info: (...args) => logs.push(args) },
    setTimeout: callback => { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout: id => timers.delete(id),
  });
const { Down, Move, Up, Cancel } = TouchEventKind;

function runWheelTimers() {
  for (const [id, callback] of [...timers]) {
    if (timers.delete(id)) callback();
  }
}

function fixture(onAction = () => {}, wheel) {
  const actions = [];
  const views = [];
  const observations = [];
  const trackpad = new TrackpadGestures(action => {
    actions.push(action);
    onAction(action, trackpad);
  }, view => views.push(view), observation => observations.push(observation), wheel);
  trackpad.touch.setMode(TouchMode.Trackpad);
  trackpad.touch.setGeometry({ viewportW: 500, viewportH: 500, frameW: 500, frameH: 500 });
  let now = 100;
  const handle = (kind, active, changed = [], elapsed = 20, enabled = true) =>
    trackpad.handle(kind, active, changed, now += elapsed, enabled);
  return {
    trackpad, actions, views, observations, handle,
    down: (active, changed = active) => handle(Down, active, changed),
    move: (active, elapsed = 20) => handle(Move, active, [], elapsed),
    up: (ended, remaining = [], elapsed = 20) => handle(Up, remaining, ended, elapsed),
    end: () => observations.filter(observation => observation.end !== undefined),
    output: () => actions.map(action => [action.kind, action.button]),
  };
}

function wireFixture(onAnchor = () => {}) {
  const packets = [];
  const send = events => { packets.push(...events.map(event => ({ ...event }))); return true; };
  const mobile = new MobileInput(send);
  const wheel = new TrackpadWheel(() => {
    mobile.absolute(0.5, 0.5);
    onAnchor();
    return mobile.flush();
  }, send);
  return {
    ...fixture(undefined, wheel), packets,
    wheelY: () => packets.filter(event => event.action === 'mouse_scroll').map(event => event.delta_y),
  };
}

const contacts = n => Array.from({ length: n }, (_, id) => ({ id: id + 40, x: 140 + 24 * id, y: 125 }));
const offset = (points, dx, dy) => points.map(point => ({ ...point, x: point.x + dx, y: point.y + dy }));

test('one finger moves the pointer with the selected speed and issues no click', () => {
  const f = fixture();
  const start = contacts(1);
  const end = offset(start, 20, -12);
  f.trackpad.touch.setSpeed(2);
  f.down(start);
  f.move(end);
  f.up(end);
  assert.deepEqual(f.output(), [['moveRelative', 'left']]);
  assert.deepEqual([f.actions[0].dx, f.actions[0].dy], [40, -24]);
  assert.deepEqual(f.end().map(o => [o.peakContacts, o.action]), [[1, 'none']]);
});

test('tap clicks left and a stationary long hold clicks right on release', () => {
  const f = fixture();
  const finger = contacts(1);
  f.down(finger);
  f.up(finger);
  f.down(finger);
  f.trackpad.touch.tick(740);
  assert.deepEqual(f.output(), [['press', 'left'], ['release', 'left']]);
  f.up(finger, [], 600);
  assert.deepEqual(f.output(), [['press', 'left'], ['release', 'left'], ['press', 'right'], ['release', 'right']]);
  assert.deepEqual(f.end().map(o => o.action), ['left_click', 'right_click']);
});

test('one-finger long press drags with a single press and release', () => {
  const f = fixture();
  const start = contacts(1);
  const end = offset(start, 30, 0);
  f.down(start);
  f.move(end, 600);
  f.move(offset(end, 10, 0));
  f.up(offset(end, 10, 0));
  assert.deepEqual(f.output(), [['press', 'left'], ['moveRelative', 'left'], ['moveRelative', 'left'], ['release', 'left']]);
  assert.deepEqual(f.end().map(o => o.action), ['left_drag']);
});

test('a reset during the drag press delivers release and drops the remaining movement', () => {
  const f = fixture((action, trackpad) => {
    if (action.kind === 'press') trackpad.cancel();
  });
  const start = contacts(1);
  const end = offset(start, 30, 0);
  f.down(start);
  f.move(end, 600);
  f.up(end);
  assert.deepEqual(f.output(), [['press', 'left'], ['release', 'left']]);
  assert.deepEqual(f.end().map(o => [o.end, o.action]), [['reset', 'left_drag']]);
});

test('a staggered two-finger tap produces just one right click on the last lift', () => {
  const f = fixture();
  const [first, second] = contacts(2);
  f.down([first]);
  f.down([second, first], [second]);
  f.up([first], [second]);
  assert.deepEqual(f.actions, []);
  f.up([second]);
  f.up([second]);
  assert.deepEqual(f.output(), [['press', 'right'], ['release', 'right']]);
  assert.deepEqual(f.observations.map(o => [o.contacts, o.peakContacts, o.end]),
    [[1, 1, undefined], [2, 2, undefined], [1, 2, undefined], [0, 2, 'up']]);
});

test('two-finger scrolling starts at the original slop and forwards each signed move before lift', () => {
  const f = fixture();
  const pair = contacts(2);
  f.down(pair);
  f.move(offset(pair, 0, 7));
  assert.deepEqual(f.actions, []);
  f.move(offset(pair, 0, 8));
  assert.equal(f.actions.length, 1);
  f.move(offset(pair, 0, 14).reverse());
  f.move(pair);
  f.move(pair);
  const expected = [['scroll', 0, 8, true], ['scroll', 0, 6, false], ['scroll', 0, -14, false]];
  assert.deepEqual(f.actions.map(a => [a.kind, a.dx, a.dy, a.scrollStarted]), expected);
  assert.deepEqual(f.end(), []);
  f.up([pair[0]], [pair[1]]);
  f.move(offset([pair[1]], 0, 40));
  f.up([pair[1]]);
  assert.deepEqual(f.actions.map(a => [a.kind, a.dx, a.dy, a.scrollStarted]), expected);
  assert.deepEqual(f.end().map(o => o.action), ['scroll']);
});

test('the wheel queue batches one direction and preserves reversal order before either finger lifts', () => {
  const f = wireFixture();
  const pair = contacts(2);
  f.down(pair);
  f.move(offset(pair, 0, 40), 1);
  f.move(offset(pair, 0, 80), 1);
  assert.deepEqual(f.packets, [{ action: 'mouse_move_absolute', abs_x: 0.5, abs_y: 0.5 }]);
  f.move(pair, 1);
  assert.deepEqual(f.wheelY(), [240]);
  runWheelTimers();
  assert.deepEqual(f.wheelY(), [240, -240]);
  assert.deepEqual(f.end(), []);
  f.up(pair);
  runWheelTimers();
  assert.deepEqual(f.wheelY(), [240, -240]);
  assert.equal(f.packets.filter(event => event.action === 'mouse_move_absolute').length, 1);
});

test('a normal final lift flushes only the wheel already confirmed by a move', () => {
  const f = wireFixture();
  const pair = contacts(2);
  const moved = offset(pair, 0, 40);
  f.down(pair);
  f.move(moved);
  runWheelTimers();
  assert.deepEqual(f.wheelY(), [120]);
  const end = offset(pair, 0, 80);
  f.move(end);
  f.up(end);
  assert.deepEqual(f.wheelY(), [120, 120]);
  runWheelTimers();
  assert.deepEqual(f.wheelY(), [120, 120]);
});

const directions = [
  [3, 0, -100, 'task_view'], [3, 0, 100, 'show_desktop'],
  [3, -100, 0, 'window_left'], [3, 100, 0, 'window_right'],
  [4, -100, 0, 'desktop_left'], [4, 100, 0, 'desktop_right'],
];

for (const [fingers, dx, dy, candidate] of directions) {
  test(`${fingers} fingers report ${candidate} once without sending input`, () => {
    const f = fixture();
    const group = contacts(fingers);
    for (let n = 1; n <= fingers; n++) f.down(group.slice(0, n), [group[n - 1]]);
    const end = offset(group, dx, dy).reverse();
    f.move(end);
    f.move(end);
    f.up([end[0]], end.slice(1));
    assert.deepEqual(f.end(), []);
    f.up(end.slice(1));
    f.up(end.slice(1));
    assert.deepEqual(f.actions, []);
    assert.deepEqual(f.end().map(o => [o.contacts, o.peakContacts, o.action, o.candidate]),
      [[0, fingers, 'none', candidate]]);
  });
}

test('promotion with two fingers below scroll slop discards lower input and reports only the higher swipe', () => {
  for (const [size, candidate] of [[3, 'window_left'], [4, 'desktop_left']]) {
    const f = wireFixture();
    const group = contacts(size);
    const pair = group.slice(0, 2);
    const more = group.slice(2);
    const moved = offset(pair, 0, 7);
    f.down(pair);
    f.move(moved);
    const promoted = moved.concat(more);
    f.down(promoted, more);
    const end = offset(promoted, -110, 0);
    f.move(end);
    f.up(end.slice(2), end.slice(0, 2));
    f.move(offset(end.slice(0, 2), 0, 90));
    f.up(end.slice(0, 2));
    runWheelTimers();
    assert.deepEqual(f.packets, []);
    assert.deepEqual(f.actions, []);
    assert.deepEqual(f.end().map(o => [o.peakContacts, o.action, o.candidate]), [[size, 'none', candidate]]);
  }
});

test('a new contact after confirmed scrolling drops pending and later wheel without any higher candidate', () => {
  for (const size of [3, 4]) {
    const f = wireFixture();
    const group = contacts(size);
    const pair = group.slice(0, 2);
    const more = group.slice(2);
    f.down(pair);
    f.move(offset(pair, 0, 40));
    runWheelTimers();
    assert.deepEqual(f.wheelY(), [120]);
    const moved = offset(pair, 0, 80);
    f.move(moved);
    const promoted = moved.concat(more);
    f.down(promoted, more);
    runWheelTimers();
    const end = offset(promoted, -110, 0);
    f.move(end);
    f.up(end.slice(2), end.slice(0, 2));
    f.move(offset(end.slice(0, 2), 0, 90));
    f.up(end.slice(0, 2));
    runWheelTimers();
    assert.deepEqual(f.wheelY(), [120]);
    assert.deepEqual(f.actions, []);
    assert.deepEqual(f.end().map(o => [o.peakContacts, o.action, o.candidate]), [[size, 'scroll', 'none']]);
  }
});

test('adding contacts to a running drag releases left and suppresses further gestures until lift', () => {
  const f = fixture();
  const start = contacts(1);
  const moved = offset(start, 30, 0);
  const more = contacts(3).slice(1);
  f.down(start);
  f.move(moved, 600);
  f.down(moved.concat(more), more);
  const end = offset(moved.concat(more), 0, -100);
  f.move(end);
  f.up(end);
  assert.deepEqual(f.output(), [['press', 'left'], ['moveRelative', 'left'], ['release', 'left']]);
  assert.deepEqual(f.end().map(o => [o.peakContacts, o.action, o.candidate]), [[3, 'left_drag', 'none']]);
});

test('fourth contact restarts the swipe and five contacts cannot produce a lower or higher action', () => {
  for (const size of [4, 5]) {
    const f = fixture();
    const group = contacts(size);
    const three = group.slice(0, 3);
    const rest = group.slice(3);
    f.down(three);
    const shifted = offset(three, -150, 0);
    f.move(shifted);
    f.down(shifted.concat(rest), rest);
    f.up(shifted.concat(rest));
    assert.deepEqual(f.actions, []);
    assert.deepEqual(f.end().map(o => [o.peakContacts, o.candidate]), [[size, 'none']]);
  }
});

test('unsupported or incoherent swipes stay unclassified', () => {
  for (const [size, move] of [
    [4, points => offset(points, 0, -120)], [3, points => offset(points, 110, 105)],
    [3, points => offset(points, 20, 0)],
    [3, points => [...offset(points.slice(0, 2), 180, 0), ...offset(points.slice(2), -50, 0)]],
  ]) {
    const f = fixture();
    const group = contacts(size);
    const end = move(group);
    f.down(group);
    f.move(end);
    f.up(end);
    assert.deepEqual(f.actions, []);
    assert.deepEqual(f.end().map(o => o.candidate), ['none']);
  }
});

test('replacement during a staggered lift suppresses a two-finger click', () => {
  const f = fixture();
  const [first, second, replacement] = contacts(3);
  f.down([first, second]);
  f.up([second], [first]);
  f.down([first, replacement], [replacement]);
  f.up([first, replacement]);
  assert.deepEqual(f.actions, []);
  assert.deepEqual(f.end().map(o => [o.action, o.candidate]), [['none', 'none']]);
});

test('platform cancel drops an unconfirmed pair or a swipe with one contact already lifted', () => {
  for (const size of [2, 3]) {
    const f = fixture();
    const group = contacts(size);
    const end = offset(group, 0, size === 2 ? -7 : -100);
    f.down(group);
    f.move(end);
    f.up([end[0]], end.slice(1));
    f.handle(Cancel, []);
    f.up(end.slice(1));
    assert.deepEqual(f.actions, []);
    assert.deepEqual(f.end().map(o => [o.end, o.contacts, o.peakContacts, o.action, o.candidate]),
      [['platform_cancel', size - 1, size, 'none', 'none']]);
  }
});

test('platform cancel releases a held drag and only a fresh Down can resume', () => {
  const f = fixture();
  const start = contacts(1);
  const end = offset(start, 35, 0);
  f.down(start);
  f.move(end, 600);
  f.handle(Cancel, []);
  f.move(end);
  f.up(end);
  f.down(start);
  f.up(start);
  assert.deepEqual(f.output(), [['press', 'left'], ['moveRelative', 'left'], ['release', 'left'], ['press', 'left'], ['release', 'left']]);
  assert.deepEqual(f.end().map(o => [o.end, o.action]), [['platform_cancel', 'left_drag'], ['up', 'left_click']]);
});

test('platform cancel prevents one- and two-finger taps even when Up follows', () => {
  const f = fixture();
  for (const size of [1, 2]) {
    const points = contacts(size);
    f.down(points);
    f.handle(Cancel, []);
    f.up(points);
  }
  assert.deepEqual(f.actions, []);
  assert.deepEqual(f.end().map(o => [o.end, o.peakContacts, o.action]),
    [['platform_cancel', 1, 'none'], ['platform_cancel', 2, 'none']]);
});

test('closing the input gate drops the wheel, and a menu reset drops taps across resume', () => {
  const f = fixture();
  const [first, second, third] = contacts(3);
  const pair = [first, second];
  f.down(pair);
  f.move(offset(pair, 0, 7));
  f.handle(Move, pair, [], 20, false);
  f.down([first, second, third], [third]);
  f.up([first, second, third]);
  f.down([first]);
  f.trackpad.cancel(TrackpadEnd.InputGate);
  f.up([first]);
  assert.deepEqual(f.actions, []);
  assert.deepEqual(f.end().map(o => [o.end, o.action]), [['input_gate', 'none'], ['input_gate', 'none']]);
});

test('system cancel, menu reset, and view-only drop pending wheel and resume only on a fresh Down', () => {
  for (const [stop, reason] of [
    [f => f.handle(Cancel, []), 'platform_cancel'],
    [f => f.trackpad.cancel(), 'reset'],
    [(f, pair) => f.handle(Move, pair, [], 1, false), 'input_gate'],
  ]) {
    const f = wireFixture();
    const pair = contacts(2);
    f.down(pair);
    f.move(offset(pair, 0, 40));
    runWheelTimers();
    const moved = offset(pair, 0, 80);
    f.move(moved);
    stop(f, moved);
    runWheelTimers();
    f.move(moved);
    f.up(moved);
    assert.deepEqual(f.wheelY(), [120]);
    assert.deepEqual(f.actions, []);
    assert.deepEqual(f.end().map(o => [o.end, o.action, o.candidate]), [[reason, 'scroll', 'none']]);
    f.down(pair);
    f.move(offset(pair, 0, -40));
    runWheelTimers();
    f.up(offset(pair, 0, -40));
    assert.deepEqual(f.wheelY(), [120, -120]);
  }
});

test('a gate reset during the first scroll anchor leaves no wheel queued', () => {
  const f = wireFixture(() => f.trackpad.cancel(TrackpadEnd.InputGate));
  const pair = contacts(2);
  f.down(pair);
  f.move(offset(pair, 0, 40));
  runWheelTimers();
  f.up(offset(pair, 0, 40));
  assert.deepEqual(f.wheelY(), []);
  assert.deepEqual(f.end().map(o => [o.end, o.action]), [['input_gate', 'scroll']]);
});

test('local view-only pinch still zooms without entering the remote gesture recognizer', () => {
  const f = fixture();
  const pair = contacts(2);
  f.trackpad.touch.setViewOnly(true);
  f.trackpad.touch.handle(Down, pair, pair, 100);
  const pinch = [pair[0], ...offset([pair[1]], 60, 0)];
  f.trackpad.touch.handle(Move, pinch, pinch, 140);
  f.trackpad.touch.handle(Up, pinch, [], 180);
  assert.ok(f.views.some(view => view.zoom > 1));
  assert.deepEqual(f.actions, []);
  assert.deepEqual(f.observations, []);
  f.trackpad.touch.setViewOnly(false);
  f.down([pair[0]]);
  f.up([pair[0]]);
  assert.deepEqual(f.output(), [['press', 'left'], ['release', 'left']]);
});

test('direct mode still forwards its original actions through the shared adapter', () => {
  const f = fixture();
  const single = contacts(1);
  f.trackpad.touch.setMode(TouchMode.Direct);
  f.trackpad.touch.handle(Down, single, single, 100);
  f.trackpad.touch.handle(Up, single, [], 160);
  assert.deepEqual(f.output(), [['moveAbsolute', 'left'], ['press', 'left'], ['release', 'left']]);
  assert.deepEqual(f.observations, []);
});

test('a missing contact transition is recorded and cannot turn into a lower click or scroll', () => {
  const f = fixture();
  const three = contacts(3);
  const pair = three.slice(0, 2);
  f.down(pair);
  f.move(offset(pair, 0, 7));
  f.move(three);
  f.move(pair);
  f.up(pair);
  assert.deepEqual(f.actions, []);
  assert.deepEqual(f.end().map(o => [o.contacts, o.peakContacts, o.end, o.action]), [[3, 3, 'contact_sequence', 'none']]);
});

test('a stream starting with Move logs the observed contacts once and emits no input', () => {
  const f = fixture();
  const three = contacts(3);
  f.move(three);
  f.move(three);
  f.up(three);
  assert.deepEqual(f.actions, []);
  assert.deepEqual(f.end().map(o => [o.contacts, o.peakContacts, o.end]), [[3, 3, 'contact_sequence']]);
});

test('the log contains only a local gesture ordinal, counts and fixed labels', () => {
  const f = fixture();
  const group = contacts(3);
  f.down(group);
  f.up(offset(group, 0, -100));
  logs.length = 0;
  for (const event of f.observations) logTrackpadObservation(event);
  assert.equal(logs.length, 2);
  const format = 'gesture=%{public}d contacts=%{public}d peak=%{public}d event=%{public}s action=%{public}s candidate=%{public}s';
  assert.deepEqual(logs, [
    [0x0303, 'UUTrackpad', format, 1, 3, 3, 'contacts', 'none', 'none'],
    [0x0303, 'UUTrackpad', format, 1, 0, 3, 'up', 'none', 'task_view'],
  ]);
});

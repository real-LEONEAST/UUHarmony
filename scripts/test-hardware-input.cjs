const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const source = name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', name), 'utf8');
const arkCode = name => source(name)
  .replace(/^import .*\r?\n/gm, '')
  .replace(/^export /gm, '');

const code = stripTypeScriptTypes(arkCode('MobileInput.ts') + '\n' + arkCode('HardwareInputModel.ts') + `
  ({ harmonyKeyToVk, isModifierVk, isAtomicEditKey, isRepeatableNavigationKey, HardwareInput });
`);

function load() {
  let now = 1000;
  const context = {
    Date: class extends Date { static now() { return now; } },
    Math, Number, Map, JSON, console,
  };
  const api = vm.runInNewContext(code, context);
  return { api, advance: ms => { now += ms; } };
}

const BACKSPACE = 2055;
const TAB = 2049;
const DELETE = 2071;
const KEY_A = 2017;
const CTRL_LEFT = 2072;
const ALT_LEFT = 2045;
const DPAD_RIGHT = 2015;
const same = (actual, expected) => assert.equal(JSON.stringify(actual), JSON.stringify(expected));

function recorder(accept = true) {
  const batches = [];
  const sink = events => {
    batches.push(events.map(event => ({ action: event.action, key: event.key })));
    return accept;
  };
  return { batches, sink };
}

function hardware(api, sink) {
  const input = new api.HardwareInput(sink);
  input.setGate(true, true, true);
  return input;
}

test('unmodified Backspace sends one atomic press+release batch and Up sends nothing extra', () => {
  const { api } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(api.harmonyKeyToVk(BACKSPACE), 8);
  assert.equal(input.key(BACKSPACE, true), true);
  same(batches, [[{ action: 'kbd_press', key: 8 }, { action: 'kbd_release', key: 8 }]]);
  assert.equal(input.key(BACKSPACE, false), true);
  assert.equal(batches.length, 1);
  assert.equal(input.pressedCount(), 0);
});

test('unmodified Delete sends one atomic press+release batch and Up sends nothing extra', () => {
  const { api } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(api.harmonyKeyToVk(DELETE), 46);
  assert.equal(input.key(DELETE, true), true);
  same(batches, [[{ action: 'kbd_press', key: 46 }, { action: 'kbd_release', key: 46 }]]);
  assert.equal(input.key(DELETE, false), true);
  assert.equal(batches.length, 1);
});

test('held Backspace auto-repeat throttles at 140ms and skips congested ticks', () => {
  const { api, advance } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(input.key(BACKSPACE, true), true);
  advance(100);
  assert.equal(input.key(BACKSPACE, true), true);
  assert.equal(batches.length, 1, 'repeat inside 140ms is throttled');
  advance(40);
  assert.equal(input.key(BACKSPACE, true), true);
  assert.equal(batches.length, 2, 'repeat at 140ms is emitted');
  advance(200);
  let congested = true;
  input.setCongestionCheck(() => congested);
  assert.equal(input.key(BACKSPACE, true), true);
  assert.equal(batches.length, 2, 'congested repeat tick is skipped');
  congested = false;
  advance(200);
  assert.equal(input.key(BACKSPACE, true), true);
  assert.equal(batches.length, 3, 'repeat resumes once congestion clears');
});

test('held direction key replays OS repeat and releases only on Up', () => {
  const { api, advance } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(api.isRepeatableNavigationKey(39), true);
  assert.equal(input.key(DPAD_RIGHT, true), true);
  advance(140);
  assert.equal(input.key(DPAD_RIGHT, true), true);
  same(batches, [[{ action: 'kbd_press', key: 39 }], [{ action: 'kbd_press', key: 39 }, { action: 'kbd_release', key: 39 }]]);
  assert.equal(input.key(DPAD_RIGHT, false), true);
  same(batches.at(-1), [{ action: 'kbd_release', key: 39 }]);
  assert.equal(input.pressedCount(), 0);
});

test('cancel releases non-atomic keys but never re-releases an atomic edit key', () => {
  const { api } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(input.key(BACKSPACE, true), true);
  assert.equal(input.key(KEY_A, true), true);
  assert.equal(input.cancel(), true);
  const released = batches.at(-1).filter(event => event.action === 'kbd_release').map(event => event.key);
  assert.equal(released.includes(8), false, 'atomic Backspace must not send kbd_release');
  assert.equal(released.includes(65), true, 'held A still gets its release');
  assert.equal(input.pressedCount(), 0);
});

test('Ctrl+Backspace keeps separate raw press and release events', () => {
  const { api } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(input.key(CTRL_LEFT, true), true);
  assert.equal(input.key(BACKSPACE, true), true);
  same(batches, [[{ action: 'kbd_press', key: 162 }], [{ action: 'kbd_press', key: 8 }]]);
  assert.equal(input.key(BACKSPACE, false), true);
  same(batches.at(-1), [{ action: 'kbd_release', key: 8 }]);
  assert.equal(input.key(CTRL_LEFT, false), true);
  same(batches.at(-1), [{ action: 'kbd_release', key: 162 }]);
});

test('holding Backspace then pressing Ctrl suppresses subsequent unmodified repeats', () => {
  const { api, advance } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(input.key(BACKSPACE, true), true);
  assert.equal(batches.length, 1);
  assert.equal(input.key(CTRL_LEFT, true), true);
  const afterCtrl = batches.length;
  advance(500);
  assert.equal(input.key(BACKSPACE, true), true);
  assert.equal(batches.length, afterCtrl, 'a held modifier suppresses atomic auto-repeat');
});

test('ordinary key A keeps separate raw press and release events', () => {
  const { api } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(input.key(KEY_A, true), true);
  same(batches, [[{ action: 'kbd_press', key: 65 }]]);
  assert.equal(input.key(KEY_A, false), true);
  same(batches.at(-1), [{ action: 'kbd_release', key: 65 }]);
  assert.equal(batches.length, 2);
});

test('unmodified Tab sends one atomic press+release batch and Up/cancel send nothing extra', () => {
  const { api } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(api.harmonyKeyToVk(TAB), 9);
  assert.equal(input.key(TAB, true), true);
  same(batches, [[{ action: 'kbd_press', key: 9 }, { action: 'kbd_release', key: 9 }]]);
  assert.equal(input.cancel(), true);
  assert.equal(batches.length, 1);
  assert.equal(input.key(TAB, true), true);
  assert.equal(input.key(TAB, false), true);
  assert.equal(batches.length, 2);
  assert.equal(input.pressedCount(), 0);
});

test('Alt+Tab keeps separate raw press and release events', () => {
  const { api } = load();
  const { batches, sink } = recorder();
  const input = hardware(api, sink);
  assert.equal(input.key(ALT_LEFT, true), true);
  assert.equal(input.key(TAB, true), true);
  same(batches, [[{ action: 'kbd_press', key: 164 }], [{ action: 'kbd_press', key: 9 }]]);
  assert.equal(input.key(TAB, false), true);
  same(batches.at(-1), [{ action: 'kbd_release', key: 9 }]);
  assert.equal(input.key(ALT_LEFT, false), true);
  same(batches.at(-1), [{ action: 'kbd_release', key: 164 }]);
});

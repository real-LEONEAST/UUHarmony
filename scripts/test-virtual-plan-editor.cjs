const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const { loadPlanModules, loadRuntime } = require('./test-virtual-plan-corpus.cjs');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const readPage = (name) => fs.readFileSync(path.join(pages, name), 'utf8');
const strip = (code) => code.replace(/^import .*$/gm, '').replace(/^export /gm, '');

function loadEditorAndLabels() {
  const model = strip(readPage('VirtualKeyModel.ts'));
  const validation = strip(readPage('VirtualPlanValidation.ts'));
  const editor = strip(readPage('VirtualPlanEditor.ts'));
  const labels = strip(readPage('VirtualKeyLabels.ts'));
  const code = stripTypeScriptTypes(
    `${model}\n${validation}\n${editor}\n${labels}\n` +
    `({ VirtualPlanEditor, formatVirtualBinding, parseVirtualBinding, defaultVirtualExtra });`
  );
  return vm.runInNewContext(code, { Math, Number, Array, String, Object, JSON, Set, Map, Date, console });
}

test('VirtualPlanEditor.applyControl commits atomically and undoes/redoes in one step', () => {
  const { adaptUuPlan } = loadPlanModules();
  const { VirtualPlanEditor } = loadEditorAndLabels();
  const raw = JSON.stringify({
    config_info: { name: '编辑器原子性' },
    virtual_keys: [
      { id: 'dir', type: 'letter_wheel', label: '', icon: { position: { layout: 'global', rel_x: 20, rel_y: 50 }, radius: 40, alpha: 0.8 }, extra: { deadzone_percent: 0.1 } },
      { id: 'wheel', type: 'directional_mouse_scroll', label: '', icon: { position: { layout: 'global', rel_x: 80, rel_y: 50 }, radius: 30, alpha: 1 }, extra: { sensitivity: 50, direction: 'up' } },
      { id: 'key', type: 'single_key', label: 'A', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 24, alpha: 1 }, extra: { deadzone_percent: 0.12 } },
    ],
  });
  const adapted = adaptUuPlan(raw, 'official');
  assert.equal(adapted.ok, true, adapted.error);
  const editor = new VirtualPlanEditor(adapted.plan);

  assert.equal(editor.applyControl('dir', 0.25, 0.55, 44, 0.7, true, '轮盘', [], false, true, 0.12, 50), true);
  let snap = editor.snapshot();
  const dirAfter = snap.controls.find((c) => c.id === 'dir');
  assert.equal(dirAfter.direction.deadzone, 0.12);
  assert.equal(dirAfter.extra.deadzonePercent, 0.12);
  assert.equal(dirAfter.draggable, true);
  assert.equal(dirAfter.name, '轮盘');

  // Single undo restores every field from the atomic applyControl call.
  assert.equal(editor.undo(), true);
  snap = editor.snapshot();
  const dirRestored = snap.controls.find((c) => c.id === 'dir');
  assert.equal(dirRestored.direction.deadzone, 0.1);
  assert.equal(dirRestored.extra.deadzonePercent, 0.1);
  assert.equal(dirRestored.draggable, false);
  assert.equal(dirRestored.name, '');
  assert.equal(editor.undo(), false, 'only one undo entry was created');

  assert.equal(editor.redo(), true);
  assert.equal(editor.snapshot().controls.find((c) => c.id === 'dir').direction.deadzone, 0.12);

  // Wheel sensitivity updates both wheel.sensitivity and extra.sensitivity.
  assert.equal(editor.applyControl('wheel', 0.8, 0.5, 32, 0.9, true, '滚轮', [], false, false, 0.05, 80), true);
  const wheelAfter = editor.snapshot().controls.find((c) => c.id === 'wheel');
  assert.equal(wheelAfter.wheel.sensitivity, 80);
  assert.equal(wheelAfter.extra.sensitivity, 80);
  assert.equal(wheelAfter.extra.deadzonePercent, 0.1, 'non-direction control keeps deadzonePercent unchanged');

  // Non-direction key control does not overwrite deadzonePercent.
  assert.equal(editor.applyControl('key', 0.5, 0.5, 26, 1, true, '改名', ['k:66'], true, false, 0.01, 20), true);
  const keyAfter = editor.snapshot().controls.find((c) => c.id === 'key');
  assert.equal(keyAfter.extra.deadzonePercent, 0.12);
  assert.equal(keyAfter.extra.sensitivity, 50);
  assert.equal(keyAfter.extra.pressAndLock, true);
  assert.deepEqual([...keyAfter.actions], ['k:66']);
});

test('VirtualKeyRuntime treats 0.01 deadzone as 1% instead of 100%', () => {
  const { VirtualKeyRuntime, InputOwnershipArbiter } = loadRuntime();
  const { defaultVirtualExtra } = loadEditorAndLabels();
  const events = [];
  const arbiter = new InputOwnershipArbiter((batch) => {
    for (const item of batch) { events.push([item.token, item.down]); }
    return true;
  }, () => assert.fail('dispatch failed'));
  const rt = new VirtualKeyRuntime(arbiter, () => {}, () => true, () => true);
  const dir = {
    id: 'd', kind: 'direction', sourceType: 'letter_wheel', label: '', name: 'd',
    x: 0.5, y: 0.5, radius: 40, opacity: 1, visible: true, draggable: false, ownerId: '', order: 0,
    actions: [], enabled: true, issues: [], extra: { ...defaultVirtualExtra(), deadzonePercent: 0.01 }, macro: [],
    direction: { mode: 'eight_way', up: 'k:87', down: 'k:83', left: 'k:65', right: 'k:68', axisUp: '', axisDown: '', axisLeft: '', axisRight: '', deadzone: 0.01 },
  };
  assert.equal(rt.down(1, dir), true);
  assert.equal(rt.move(1, dir, 0.005, 0), true);
  assert.equal(events.length, 0);
  assert.equal(rt.move(1, dir, 0.05, 0), true);
  assert.deepEqual(events, [['k:68', true]]);
  rt.up(1);
  assert.deepEqual(events.at(-1), ['k:68', false]);
});

test('VirtualKeyLabels round-trips supported keys, combos, side buttons, numpad and gamepads', () => {
  const { formatVirtualBinding, parseVirtualBinding } = loadEditorAndLabels();
  const cases = [
    ['k:20'],
    ['k:144'],
    ['k:145'],
    ['k:45'],
    ['k:36'],
    ['k:35'],
    ['k:44'],
    ['k:93'],
    ['k:219'],
    ['k:221'],
    ['k:220'],
    ['k:191'],
    ['k:189'],
    ['k:187'],
    ['k:192'],
    ['k:188'],
    ['k:190'],
    ['k:186'],
    ['k:222'],
    ['k:106'],
    ['k:107'],
    ['k:109'],
    ['k:110'],
    ['k:111'],
    ['m:1'],
    ['m:2'],
    ['m:4'],
    ['m:8'],
    ['m:16'],
    ['k:162', 'k:160', 'k:221'],
    ['g:4096'],
    ['g:1024'],
    ['gt:1'],
    ['gt:2'],
    ['g:1'],
  ];
  for (let n = 0; n <= 9; n++) { cases.push(['k:' + (96 + n)]); }
  for (const tokens of cases) {
    const formatted = formatVirtualBinding(tokens);
    assert.ok(formatted.length > 0 && !formatted.includes('未知'), `unlabelled token: ${tokens}`);
    assert.deepEqual([...parseVirtualBinding(formatted)], tokens, `round-trip failed for ${formatted}`);
  }
  assert.deepEqual([...parseVirtualBinding('快速缩放')], [], 'function labels must not parse as key bindings');
  assert.deepEqual([...parseVirtualBinding('左键转右键')], []);
  assert.deepEqual([...parseVirtualBinding('呼出键盘')], []);
});

test('combo with press_and_lock survives adapt, round-trip, validation and runtime toggle', () => {
  const { adaptUuPlan, publicVirtualPlan, validateVirtualPlan } = loadPlanModules();
  const { VirtualKeyRuntime, InputOwnershipArbiter } = loadRuntime();
  const raw = JSON.stringify({
    config_info: { name: '组合锁定' },
    virtual_keys: [{
      id: 'c1', type: 'combination_key', label: 'CTRL_LEFT+A', display_name: '全选',
      icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 1 },
      extra: { press_and_lock: true },
    }],
  });
  const adapted = adaptUuPlan(raw, 'official');
  assert.equal(adapted.ok, true, adapted.error);
  const combo = adapted.plan.controls[0];
  assert.equal(combo.kind, 'combo');
  assert.equal(combo.enabled, true, combo.issues.join(','));
  assert.deepEqual([...combo.actions], ['k:162', 'k:65']);
  const stored = publicVirtualPlan(adapted.plan);
  assert.ok(stored && validateVirtualPlan(stored));

  const locals = [];
  const arbiter = new InputOwnershipArbiter(() => true, () => assert.fail('dispatch failed'));
  const rt = new VirtualKeyRuntime(arbiter, (kind, id) => locals.push([kind, id]), () => true, () => true);
  assert.equal(rt.down(1, stored.controls[0]), true);
  rt.up(1);
  assert.equal(arbiter.held('k:162'), 1);
  assert.equal(arbiter.held('k:65'), 1);
  assert.deepEqual(locals, [['lock', 'c1']]);
  assert.equal(rt.down(2, stored.controls[0]), true);
  rt.up(2);
  assert.equal(arbiter.held('k:162'), 0);
  assert.equal(arbiter.held('k:65'), 0);
  assert.deepEqual(locals.at(-1), ['unlock', 'c1']);
});

test('source contracts for deadzone conversion, right-mouse release, lock visuals and macro stop button', () => {
  const planPage = readPage('VirtualPlanPage.ets');
  assert.match(planPage, /private deadzoneToPercent\(/);
  assert.match(planPage, /private percentToDeadzone\(/);
  assert.match(planPage, /this\.editor\.applyControl\(/);
  assert.match(planPage, /deadzone:0\.1\b/);
  assert.match(planPage, /extra\.deadzonePercent=kind==='direction'\?0\.1:/);

  const remote = readPage('RemoteDesktop.ets');
  assert.match(remote, /pressedTouchButtons:Map<string,number>/);
  assert.match(remote, /this\.pressedTouchButtons\.clear\(\)/);
  assert.match(remote, /this\.pressedTouchButtons\.set\(a\.button,mapped\)/);
  assert.match(remote, /this\.pressedTouchButtons\.get\(a\.button\)/);
  const macroIdx = remote.indexOf(".id('virtualMacroStop')");
  assert.ok(macroIdx > 0);
  assert.match(remote.slice(macroIdx, macroIdx + 320), /\.position\(/);

  const control = readPage('VirtualKeyControl.ets');
  assert.match(control, /if\(this\.held\|\|this\.locked\)\{return UiColor\.primary;\}/);
  assert.match(control, /this\.held\|\|this\.locked\|\|this\.highlight/);
  assert.match(control, /else if\(this\.locked\)\{\s*Text\('已锁'\)/);
});

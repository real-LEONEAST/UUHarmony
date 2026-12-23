const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const readPage = (name) => fs.readFileSync(path.join(pages, name), 'utf8');
const strip = (code) => code.replace(/^import .*$/gm, '').replace(/^export /gm, '');

function loadPlanModules() {
  const model = strip(readPage('VirtualKeyModel.ts'));
  const adapter = strip(readPage('UuPlanAdapter.ts'));
  const validation = strip(readPage('VirtualPlanValidation.ts'));
  const publicPlan = strip(readPage('PublicVirtualPlan.ts'));
  const upgrade = strip(readPage('VirtualPlanUpgrade.ts'));
  const code = stripTypeScriptTypes(
    `${model}\n${adapter}\n${validation}\n${publicPlan}\n${upgrade}\n` +
    `({ adaptUuPlan, validateVirtualPlan, publicVirtualPlan, upgradeKnownVirtualPlan, planHasUserChanges, isVirtualActionToken });`
  );
  return vm.runInNewContext(code, { Math, Number, Array, String, Object, JSON, Set, Map, console });
}

function loadRuntime() {
  const model = strip(readPage('VirtualKeyModel.ts'));
  const arbiter = strip(readPage('InputOwnershipArbiter.ts'));
  const runtime = strip(readPage('VirtualKeyRuntime.ts'));
  const code = stripTypeScriptTypes(
    `${model}\n${arbiter}\n${runtime}\n({ VirtualKeyRuntime, InputOwnershipArbiter });`
  );
  return vm.runInNewContext(code, {
    Math, Number, Array, String, Object, JSON, Set, Map, console,
    setTimeout, clearTimeout, setInterval, clearInterval,
  });
}

const CONTROL_BASE = {
  type: 'single_key',
  label: 'W',
  display_name: 'W',
  icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 1 },
};
const control = (overrides = {}) => ({ ...CONTROL_BASE, ...overrides });
const plan = (controls, extra = {}) => JSON.stringify({
  config_info: { name: '官方方案', source: 'official' },
  virtual_keys: controls,
  ...extra,
});

function executable(c) {
  if (c.kind === 'key' || c.kind === 'mouse' || c.kind === 'combo' || c.kind === 'gamepad' || c.kind === 'function') { return c.actions.length > 0; }
  if (c.kind === 'direction') { return !!c.direction; }
  if (c.kind === 'wheel') { return !!c.wheel; }
  if (c.kind === 'macro') { return c.macro.length > 0; }
  return true;
}

function adaptStats(api, raw) {
  const result = api.adaptUuPlan(raw, 'official');
  if (!result.ok) { return { ok: false, error: result.error, controls: 0, disabled: 0, empty: 0, issues: {} }; }
  const p = result.plan;
  let disabled = 0, empty = 0;
  const issues = {};
  for (const c of p.controls) {
    if (!c.enabled) { disabled++; }
    if (c.enabled && !executable(c)) { empty++; }
    for (const issue of c.issues) { issues[issue] = (issues[issue] || 0) + 1; }
  }
  const enabledExecutable = p.controls.filter((c) => c.enabled && executable(c)).length;
  return {
    ok: true, plan: p, controls: p.controls.length, disabled, empty,
    enabledExecutable, canActivate: p.canActivate, planIssues: p.issues.slice(), issues,
  };
}

function walkFiles(root) {
  const out = [];
  const stack = [root];
  while (stack.length) {
    const dir = stack.pop();
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) { stack.push(full); }
      else if (entry.isFile() && /\.json$/i.test(entry.name)) { out.push(full); }
    }
  }
  out.sort();
  return out;
}

function summarizeCorpus(api, root) {
  const files = walkFiles(root);
  const summary = {
    files: files.length, parsed: 0, failed: 0, fullBlocked: 0, partial: 0, noBlock: 0,
    controls: 0, disabled: 0, emptyActions: 0, roundTripFailures: 0,
    validationFailures: 0, errors: {}, issues: {}, sourceTypes: {}, gamepadPlans: 0, macroPeak: 0,
  };
  for (const file of files) {
    let raw;
    try { raw = fs.readFileSync(file, 'utf8'); } catch (_) { summary.failed++; summary.errors.read = (summary.errors.read || 0) + 1; continue; }
    let stats;
    try { stats = adaptStats(api, raw); } catch (error) {
      summary.failed++; const key = 'exception:' + String(error && error.message || error); summary.errors[key] = (summary.errors[key] || 0) + 1; continue;
    }
    if (!stats.ok) { summary.failed++; summary.errors[stats.error] = (summary.errors[stats.error] || 0) + 1; continue; }
    summary.parsed++;
    summary.controls += stats.controls;
    summary.disabled += stats.disabled;
    summary.emptyActions += stats.empty;
    for (const [key, value] of Object.entries(stats.issues)) { summary.issues[key] = (summary.issues[key] || 0) + value; }
    for (const c of stats.plan.controls) {
      summary.sourceTypes[c.sourceType] = (summary.sourceTypes[c.sourceType] || 0) + 1;
      if (c.kind === 'gamepad') { summary.gamepadPlans++; break; }
    }
    summary.macroPeak = Math.max(summary.macroPeak, ...stats.plan.controls.map((c) => c.macro.length));
    if (stats.disabled === 0) { summary.noBlock++; }
    else if (stats.enabledExecutable === 0) { summary.fullBlocked++; }
    else { summary.partial++; }
    const round = api.publicVirtualPlan(stats.plan);
    if (!round) { summary.roundTripFailures++; }
    else if (!api.validateVirtualPlan(round)) { summary.validationFailures++; }
  }
  return summary;
}

function selfTest() {
  const api = loadPlanModules();
  const { adaptUuPlan, publicVirtualPlan, validateVirtualPlan, upgradeKnownVirtualPlan, planHasUserChanges } = api;
  const adapt = (controls, extra) => adaptUuPlan(plan(controls, extra), 'official');

  const gamepad = adapt([
    control({ type: 'single_key', label: 'gamepad_a', id: 'a' }),
    control({ type: 'single_key', label: 'gamepad_lt', id: 'lt' }),
    control({ type: 'single_key', label: 'gamepad_rs', id: 'rs' }),
  ]);
  assert.equal(gamepad.ok, true, gamepad.error);
  assert.equal(gamepad.plan.controls.map((c) => c.actions[0]).join(','), 'g:4096,gt:1,g:128');
  assert.equal(gamepad.plan.controls.map((c) => c.kind).join(','), 'gamepad,gamepad,gamepad');

  const keys = adapt([control({ type: 'single_key', label: 'CAPS_LOCK', id: 'caps' }), control({ type: 'single_key', label: 'NUMPAD_5', id: 'n5' })]);
  assert.equal(keys.ok, true, keys.error);
  assert.equal(keys.plan.controls.map((c) => c.actions[0]).join(','), 'k:20,k:101');

  const direction = adapt([control({ type: 'letter_wheel', label: '', id: 'wheel', extra: { deadzone_percent: 0.1 } })]);
  assert.equal(direction.ok, true, direction.error);
  assert.equal(direction.plan.controls[0].direction.deadzone, 0.1);
  assert.equal(direction.plan.controls[0].direction.up + ',' + direction.plan.controls[0].direction.left, 'k:87,k:65');

  const stick = adapt([control({ type: 'direction_swipehold', label: 'gamepad_joystick_left', id: 'stick' })]);
  assert.equal(stick.plan.controls[0].direction.up, 'ga:ls:y:-1');

  const wheel = adapt([control({ type: 'directional_mouse_scroll', label: '', id: 'w', extra: { sensitivity: 50, direction: 'down' } })]);
  assert.equal(wheel.plan.controls[0].wheel.sensitivity, 50);
  assert.equal(wheel.plan.controls[0].wheel.direction, 'down');

  const macroRaw = {
    type: 'macro_key', label: '', id: 'm',
    macro_sequence: [
      { action: 'delay', delay: 300 },
      { action: 'click', virtual_key: { type: 'single_key', label: 'ENTER' } },
      { action: 'press', virtual_key: { type: 'single_key', label: 'W' } },
      { action: 'release', virtual_key: { type: 'single_key', label: 'W' } },
    ],
  };
  const macro = adapt([control(macroRaw)]);
  assert.equal(macro.ok, true, macro.error);
  assert.equal(macro.plan.controls[0].enabled, true, macro.plan.controls[0].issues.join(','));
  assert.equal(macro.plan.controls[0].macro.map((s) => s.action).join(','), 'delay,click,press,release');
  assert.equal(macro.plan.controls[0].macro[1].token, 'k:13');

  const badMacro = adapt([control({ type: 'macro_key', id: 'bad', macro_sequence: [{ action: 'click', virtual_key: { label: 'NOT_A_KEY' } }] })]);
  assert.equal(badMacro.plan.controls[0].enabled, false);
  assert.ok(badMacro.plan.controls[0].issues.includes('macro_unknown_key'));

  const unknown = adapt([control({ type: 'single_key', label: 'NOT_A_KEY', id: 'u' })]);
  assert.equal(unknown.plan.controls[0].enabled, false);
  assert.ok(unknown.plan.controls[0].issues.includes('unknown_key'));
  assert.ok(publicVirtualPlan(unknown.plan), 'disabled unknown key still round trips');

  const untyped = adapt([control({ type: 'mystery', label: '', id: 'mystery' })]);
  assert.equal(untyped.ok, true, untyped.error);
  assert.equal(untyped.plan.controls[0].enabled, false);
  assert.ok(publicVirtualPlan(untyped.plan), 'unknown type stays visible with explanation');

  for (const result of [gamepad, keys, direction, stick, wheel, macro]) {
    const round = publicVirtualPlan(result.plan);
    assert.ok(round && validateVirtualPlan(round), 'round trip keeps all fields');
  }
  const roundMacro = publicVirtualPlan(macro.plan);
  assert.equal(roundMacro.controls[0].macro.length, 4);

  const raw = plan([control({ id: 'a', label: 'W' })]);
  const first = adaptUuPlan(raw, 'official');
  const edited = JSON.parse(JSON.stringify(first.plan));
  edited.controls[0].x = 0.9;
  assert.equal(planHasUserChanges(edited, raw), true);
  assert.deepEqual(upgradeKnownVirtualPlan(edited, raw, '0'.repeat(64), true).controls[0].x, 0.9);
  const original = JSON.parse(JSON.stringify(first.plan));
  assert.equal(planHasUserChanges(original, raw), false);
  assert.equal(upgradeKnownVirtualPlan(original, raw, '1'.repeat(64), false).controls.length, 1);

  const camera = adapt([control({ id: 'a' })], {
    game_view_control: {
      is_open: true, auto_hide_open: true, game_touch_forbidden: true,
      config: { zone: 'right_half', sensitivity_x: 8, sensitivity_y: 6 },
      in_scene: { drag: { enable: true, type: 'right', mouse_move: 'absolute', move_to_click: true } },
    },
  });
  assert.equal(camera.plan.camera.zone, 'right_half');
  assert.equal(camera.plan.camera.dragType, 'right');
  assert.equal(camera.plan.camera.autoHide, true);
  assert.equal(camera.plan.camera.gameTouchForbidden, true);
  assert.ok(validateVirtualPlan(publicVirtualPlan(camera.plan)));

  const legacyPlan = {
    formatVersion: 1, name: '旧方案', source: 'official', coordinateSpace: 'global', issues: [], canActivate: true,
    controls: [{
      id: 'old', kind: 'direction', label: '', name: '', x: 0.2, y: 0.2, radius: 20, opacity: 1,
      visible: true, draggable: false, ownerId: '', order: 0,
      actions: ['k:87', 'k:65', 'k:83', 'k:68'], enabled: false, issues: ['deadzone_unverified'],
    }],
  };
  const migrated = publicVirtualPlan(legacyPlan);
  assert.ok(migrated && validateVirtualPlan(migrated), 'legacy plan migrates');
  assert.equal(migrated.controls[0].direction.left, 'k:65');
  assert.equal(migrated.controls[0].sourceType, 'letter_wheel');
  assert.equal(migrated.controls[0].extra.deadzonePercent, 0.1);

  return { ok: true };
}

async function runtimeTests() {
  const { VirtualKeyRuntime, InputOwnershipArbiter } = loadRuntime();
  const sent = [];
  const arbiter = new InputOwnershipArbiter((changes) => { sent.push(...changes); return true; }, () => {});
  const host = {
    buttons: [], axes: [], functions: [], macros: [],
    gamepadButton(token, down) { this.buttons.push(token + (down ? '+' : '-')); return true; },
    gamepadAxis(token, down) { this.axes.push(token + (down ? '+' : '-')); return true; },
    functionAction(action) { this.functions.push(action); },
    macroEvent(kind, id, progress) { this.macros.push(`${kind}:${id}:${progress}`); },
  };
  const wheels = [];
  const runtime = new VirtualKeyRuntime(arbiter, () => {}, (d) => { wheels.push(d); return true; }, () => true, () => {}, host);
  const base = { id: 'c', kind: 'key', sourceType: 'single_key', label: 'W', name: 'W', x: 0, y: 0, radius: 20, opacity: 1, visible: true, draggable: false, ownerId: '', order: 0, actions: ['k:87'], enabled: true, issues: [], extra: { pressCanBeDragged: false, pressAndLock: false, autoHide: false, deadzonePercent: 0.1, sensitivity: 50, zoomFactor: 1.5, direction: '', mouseMove: '', dragType: 'mouse', moveToClick: false }, macro: [] };

  assert.equal(runtime.down(1, { ...base }), true);
  assert.equal(arbiter.held('k:87'), 1);
  runtime.up(1);
  assert.equal(arbiter.held('k:87'), 0);
  sent.length = 0;
  assert.equal(runtime.down(1, { ...base }), true);
  assert.equal(runtime.down(2, { ...base }), true);
  assert.equal(arbiter.held('k:87'), 2, 'two owners share one wire press');
  assert.equal(sent.filter((c) => c.token === 'k:87' && c.down).length, 1, 'overlap sends one press');
  runtime.up(1);
  assert.equal(arbiter.held('k:87'), 1, 'release from one contact keeps other');
  runtime.up(2);
  assert.equal(arbiter.held('k:87'), 0);

  const lock = { ...base, id: 'lock', extra: { ...base.extra, pressAndLock: true } };
  assert.equal(runtime.down(3, lock), true);
  assert.equal(arbiter.held('k:87'), 1);
  runtime.up(3);
  assert.equal(arbiter.held('k:87'), 1, 'lock survives finger up');
  runtime.down(4, lock);
  assert.equal(arbiter.held('k:87'), 0);

  const gamepad = { ...base, id: 'g', kind: 'gamepad', actions: ['g:4096'] };
  assert.equal(runtime.down(5, gamepad), true);
  assert.deepEqual(host.buttons, ['g:4096+']);
  runtime.up(5);
  assert.deepEqual(host.buttons, ['g:4096+', 'g:4096-']);

  const dir = {
    ...base, id: 'dir', kind: 'direction', actions: [],
    direction: { mode: 'eight_way', up: 'k:87', down: 'k:83', left: 'k:65', right: 'k:68', axisUp: '', axisDown: '', axisLeft: '', axisRight: '', deadzone: 10 },
  };
  runtime.down(6, dir);
  runtime.move(6, dir, -0.8, -0.8);
  assert.equal(arbiter.held('k:87'), 1);
  assert.equal(arbiter.held('k:65'), 1);
  runtime.move(6, dir, 0, 0);
  assert.equal(arbiter.held('k:87'), 0);
  assert.equal(arbiter.held('k:65'), 0);
  assert.equal(runtime.move(6, dir, 0.05, 0.05), true, 'inside deadzone is no-op');
  runtime.up(6);

  const stick = {
    ...base, id: 'stick', kind: 'direction', actions: [],
    direction: { mode: 'eight_way', up: 'ga:ls:y:-1', down: 'ga:ls:y:1', left: 'ga:ls:x:-1', right: 'ga:ls:x:1', axisUp: 'ls', axisDown: 'ls', axisLeft: 'ls', axisRight: 'ls', deadzone: 0 },
  };
  runtime.down(7, stick);
  runtime.move(7, stick, 0, -1);
  assert.deepEqual(host.axes, ['ga:ls:y:-1+']);
  runtime.move(7, stick, 0, 0);
  assert.deepEqual(host.axes, ['ga:ls:y:-1+', 'ga:ls:y:-1-']);
  runtime.up(7);

  const oneway = { ...base, id: 'one', kind: 'wheel', actions: [], wheel: { vertical: false, continuous: false, sensitivity: 50, direction: 'up' } };
  runtime.down(9, oneway);
  assert.deepEqual(wheels, [165]);
  runtime.up(9);

  const func = { ...base, id: 'f', kind: 'function', actions: ['f:keyboard_switch'], extra: { ...base.extra, pressAndLock: false } };
  runtime.down(10, func);
  assert.equal(host.functions.join(','), 'keyboard_switch');
  runtime.up(10);

  const macro = {
    ...base, id: 'macro', kind: 'macro', actions: [], macro: [
      { action: 'press', delayMs: 0, token: 'k:87', keyLabel: 'W', keyName: 'W', keyType: 'single_key' },
      { action: 'delay', delayMs: 20, token: '', keyLabel: '', keyName: '', keyType: '' },
      { action: 'release', delayMs: 0, token: 'k:87', keyLabel: 'W', keyName: 'W', keyType: 'single_key' },
    ],
    extra: { ...base.extra, pressAndLock: false },
  };
  runtime.down(11, macro);
  await new Promise((resolve) => setTimeout(resolve, 5));
  assert.equal(arbiter.held('k:87'), 1);
  runtime.up(11);
  await new Promise((resolve) => setTimeout(resolve, 40));
  assert.equal(arbiter.held('k:87'), 0, 'macro released its held key');
  runtime.suspend();
  assert.equal(runtime.down(12, { ...base }), false, 'suspend blocks new input');
  return { ok: true };
}

if (require.main === module && !(process.env.NODE_TEST_CONTEXT && process.argv.length === 2)) {
  const args = process.argv.slice(2);
  if (args.includes('--self-test')) {
    selfTest();
    runtimeTests().then(() => console.log('self-test: PASS'));
  } else {
    const root = args.find((value) => !value.startsWith('--'));
    if (!root) {
      console.error('usage: node scripts/test-virtual-plan-corpus.cjs <corpus-dir> [--json out.json] [--expect-baseline]');
      process.exit(2);
    }
    const api = loadPlanModules();
    const summary = summarizeCorpus(api, root);
    console.log(JSON.stringify(summary, null, 2));
    const jsonIndex = args.indexOf('--json');
    if (jsonIndex >= 0 && args[jsonIndex + 1]) { fs.writeFileSync(args[jsonIndex + 1], JSON.stringify(summary, null, 2)); }
    if (args.includes('--expect-baseline')) {
      assert.equal(summary.parsed, 508, 'parsed count');
      assert.equal(summary.fullBlocked, 254, 'fully blocked plans');
      assert.equal(summary.partial, 204, 'partially disabled plans');
      assert.equal(summary.noBlock, 50, 'unblocked plans');
      assert.equal(summary.controls, 12981, 'control count');
      assert.equal(summary.disabled, 2986, 'disabled control count');
      console.log('baseline: MATCH');
    }
    if (args.includes('--strict')) {
      assert.equal(summary.files, 508);
      assert.equal(summary.controls, 12981);
      for (const key of ['failed','fullBlocked','partial','disabled','emptyActions','roundTripFailures','validationFailures']) assert.equal(summary[key], 0, key);
    }
    process.exit(summary.failed ? 1 : 0);
  }
}

module.exports = { loadPlanModules, loadRuntime, summarizeCorpus, selfTest, runtimeTests, adaptStats, executable };

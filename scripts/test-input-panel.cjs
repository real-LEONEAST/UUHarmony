const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const read = name => fs.readFileSync(path.join(pages, name), 'utf8');
const source = read('RemoteOperationsPanel.ets');

function between(start, end) {
  const begin = source.indexOf(start);
  const finish = source.indexOf(end, begin + start.length);
  assert.ok(begin >= 0 && finish > begin, `Panel source anchors: ${start} / ${end}`);
  return source.slice(begin, finish);
}

const models = ['MobileTouch.ts', 'RemoteInteractionModel.ts', 'RemoteInputPanelModel.ts']
  .map(name => read(name).replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')).join('\n');
const actions = between('  private inputControlsAllowed()', '  private wallpaperTitle(');
const code = stripTypeScriptTypes(`${models}\nclass Panel { ${actions} }\n` +
  '({ Panel, InputModeGroup, TouchMode, effectiveInputMode, showPanelCameraToggle, tabletModeHint });',
  { mode: 'transform' });
const { Panel, InputModeGroup, TouchMode, effectiveInputMode, showPanelCameraToggle, tabletModeHint } =
  vm.runInNewContext(code);

function fixture(state = {}) {
  const events = [];
  const panel = Object.assign(new Panel(), {
    mode: TouchMode.Trackpad, watch: false, viewOnly: false, ready: true, inputReady: true,
    landscape: true, touchSupport: 2, multiMode: false, virtualKeysOn: false, virtualPlanUsable: true,
    cameraAvailable: false,
    onMode: mode => events.push(['mode', mode]), onWatch: () => events.push(['watch']),
    onResume: () => events.push(['resume']), onVirtualKeys: () => events.push(['mapping']),
    onCameraMode: () => events.push(['camera']), ...state,
  });
  return { panel, events };
}

test('display groups follow effective input when opened and keep a local override through rotation', () => {
  for (const [mode, group] of [
    [TouchMode.Trackpad, InputModeGroup.Mouse], [TouchMode.VirtualMouse, InputModeGroup.Mouse],
    [TouchMode.Direct, InputModeGroup.Touch], [TouchMode.Tablet, InputModeGroup.Touch],
  ]) {
    assert.equal(fixture({ mode }).panel.inputGroup(), group);
  }
  const { panel, events } = fixture();
  panel.browseInputGroup(InputModeGroup.Touch);
  panel.landscape = false;
  assert.equal(panel.inputGroup(), InputModeGroup.Touch);
  panel.landscape = true;
  assert.equal(panel.inputGroup(), InputModeGroup.Touch);
  assert.equal(panel.mode, TouchMode.Trackpad);
  assert.equal(fixture({ mode: panel.mode }).panel.inputGroup(), InputModeGroup.Mouse);
  assert.deepEqual(events, []);
});

test('only concrete mode choices request a mode change', () => {
  const { panel, events } = fixture();
  for (const group of [InputModeGroup.Touch, InputModeGroup.Mouse, InputModeGroup.Touch]) {
    panel.browseInputGroup(group);
  }
  assert.deepEqual(events, []);
  panel.selectInputMode(TouchMode.Direct);
  panel.browseInputGroup(InputModeGroup.Mouse);
  panel.selectInputMode(TouchMode.VirtualMouse);
  assert.deepEqual(events, [['mode', TouchMode.Direct], ['mode', TouchMode.VirtualMouse]]);
  assert.equal(panel.mode, TouchMode.Trackpad);
});

test('tablet capability and window mode gate tablet selection and explain the reason', () => {
  const { panel, events } = fixture();
  const disabled = [[0, false, /正在确认/], [1, false, /不支持/], [3, false, /未收到/], [2, true, /独立窗口/]];
  for (const [support, multiMode, hint] of disabled) {
    panel.touchSupport = support;
    panel.multiMode = multiMode;
    assert.match(tabletModeHint(support, multiMode), hint);
    assert.equal(panel.modeAvailable(TouchMode.Direct), true);
    assert.equal(panel.modeAvailable(TouchMode.Tablet), false);
    panel.selectInputMode(TouchMode.Tablet);
  }
  assert.deepEqual(events, []);
  panel.multiMode = false;
  assert.equal(tabletModeHint(2, false), '');
  panel.selectInputMode(TouchMode.Tablet);
  assert.deepEqual(events, [['mode', TouchMode.Tablet]]);
});

test('restored tablet preference updates the effective selection without a new callback', () => {
  const saved = TouchMode.Tablet;
  const { panel, events } = fixture({ mode: effectiveInputMode(saved, 0), touchSupport: 0 });
  assert.equal(panel.mode, TouchMode.Direct);
  panel.browseInputGroup(InputModeGroup.Mouse);
  panel.touchSupport = 2;
  assert.equal(effectiveInputMode(saved, panel.touchSupport, true), TouchMode.Direct);
  panel.mode = effectiveInputMode(saved, panel.touchSupport);
  assert.equal(panel.mode, TouchMode.Tablet);
  assert.equal(panel.inputGroup(), InputModeGroup.Mouse);
  assert.deepEqual(events, []);
});

test('watch and local zoom block concrete actions until explicit resume and a parent update', () => {
  for (const state of [{ watch: true }, { viewOnly: true }]) {
    const { panel, events } = fixture({ ...state, virtualKeysOn: true, cameraAvailable: true });
    panel.browseInputGroup(InputModeGroup.Touch);
    panel.selectInputMode(TouchMode.Direct);
    panel.selectInputMode(TouchMode.Tablet);
    panel.toggleMapping();
    panel.toggleCamera();
    panel.requestWatchAction(false);
    assert.deepEqual(events, []);
    panel.requestWatchAction(true);
    panel.selectInputMode(TouchMode.Tablet);
    assert.deepEqual(events, [['resume']]);
    panel.watch = false;
    panel.viewOnly = false;
    panel.selectInputMode(TouchMode.Tablet);
    panel.requestWatchAction(true);
    panel.requestWatchAction(false);
    assert.deepEqual(events, [['resume'], ['mode', TouchMode.Tablet], ['watch']]);
  }
});

test('unready viewer guards input actions and still allows local browsing', () => {
  const { panel, events } = fixture({ inputReady: false });
  panel.browseInputGroup(InputModeGroup.Touch);
  panel.selectInputMode(TouchMode.Direct);
  panel.toggleMapping();
  assert.equal(panel.inputGroup(), InputModeGroup.Touch);
  panel.watch = true;
  panel.ready = false;
  panel.requestWatchAction(true);
  assert.deepEqual(events, []);
});

test('mapping activation checks orientation, plan and mode, and the switches never select a mode', () => {
  const { panel, events } = fixture({ mode: TouchMode.VirtualMouse });
  assert.match(panel.mappingHint(), /触控板或屏幕触控/);
  panel.toggleMapping();
  panel.mode = TouchMode.Tablet;
  panel.toggleMapping();
  panel.mode = TouchMode.Direct;
  panel.virtualPlanUsable = false;
  panel.toggleMapping();
  assert.match(panel.mappingHint(), /切换方案/);
  panel.virtualPlanUsable = true;
  panel.landscape = false;
  panel.toggleMapping();
  assert.match(panel.mappingHint(), /横屏/);
  assert.deepEqual(events, []);

  panel.landscape = true;
  panel.toggleMapping();
  panel.virtualKeysOn = true;
  assert.equal(showPanelCameraToggle(panel.virtualKeysOn, panel.cameraAvailable), false);
  panel.toggleCamera();
  panel.cameraAvailable = true;
  assert.equal(showPanelCameraToggle(panel.virtualKeysOn, panel.cameraAvailable), true);
  panel.toggleCamera();
  panel.landscape = false;
  panel.toggleMapping();
  assert.equal(panel.mode, TouchMode.Direct);
  assert.deepEqual(events, [['mapping'], ['camera'], ['mapping']]);
});

test('operations entry connects both groups, mode actions and the mapping child page', () => {
  const home = between('  home()', '  pointerParameters()');
  assert.match(source, /if\s*\(this.route\s*===\s*'ops'\)\s*\{\s*this.home\(\)/);
  assert.match(home, /this.watchControl\(false\)/);
  assert.match(home, /this.modeRows\(\)/);
  assert.match(home, /this.keyMappingEntry\(\)/);
  const rows = between('  modeRows()', '  modeChoice(');
  assert.equal(rows.match(/Row\(\{ space: 8 \}\)/g)?.length, 2);
  assert.match(rows, /onSelect: \(\) => this.browseInputGroup\(InputModeGroup.Mouse\)/);
  assert.match(rows, /onSelect: \(\) => this.browseInputGroup\(InputModeGroup.Touch\)/);
  const groups = rows.match(/if \(this.inputGroup\(\) === InputModeGroup.Mouse\) \{([^}]+)\} else \{([^}]+)\}/);
  assert.ok(groups);
  assert.match(groups[1], /modeChoice\(TouchMode.Trackpad,[\s\S]+modeChoice\(TouchMode.VirtualMouse,/);
  assert.match(groups[2], /modeChoice\(TouchMode.Direct,[\s\S]+modeChoice\(TouchMode.Tablet,/);
  assert.match(between('  modeChoice(', '  keyMappingEntry()'), /onSelect: \(\) => this.selectInputMode\(mode\)/);
  const choices = between('struct InputPanelChoice', 'struct InputPanelSwitch');
  assert.match(choices, /layoutWeight\(1\)[\s\S]+accessibilitySelected\(this.selected\)/);
  assert.doesNotMatch(choices, /✓/);
  assert.match(source, /accessibilityRole\(AccessibilityRoleType.SWITCH\).accessibilityChecked\(this.checked\)/);
  assert.match(source, /id\('openKeyMapping'\)[\s\S]+this.open\('key_mapping'\)/);
  const child = between('  keyMapping()', '  home()');
  for (const id of ['virtualCurrentPlan', 'virtualKeysToggle', 'virtualKeysManage', 'virtualKeysEdit',
    'operationsEditLandscapeHint', 'virtualCameraToggle']) {
    assert.ok(child.includes(`'${id}'`));
  }
});

test('mobile has one keyboard action on either rail layout and PC keeps the panel action', () => {
  assert.equal((source.match(/this.onKeyboard\(\)/g) ?? []).length, 1);
  const home = between('  home()', '  pointerParameters()');
  assert.match(home, /if\(this.desktopControls\)\{\s*Button\('屏幕键盘'[^\n]+id\('openSoftKeyboard'\)/);
  const rail = read('RemoteToolsRail.ets');
  assert.match(rail, /this.horizontal\?FlexDirection.Row:FlexDirection.Column/);
  assert.match(rail, /'键盘','railKeyboard',this.onKeyboard/);
});

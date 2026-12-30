'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const { stripTypeScriptTypes } = require('node:module');
const vm = require('node:vm');

const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main', file), 'utf8');
const page = name => read('ets/pages/' + name + '.ets');
const foundation = page('UiFoundation');
const dialogs = page('UiThemeDialog');
const palette = foundation.slice(0, foundation.indexOf('@Component'));
const run = (source, context = {}) => vm.runInNewContext(
  stripTypeScriptTypes(source.replace(/^export /gm, ''), { mode: 'transform' }),
  { $r: name => name.split('.').pop(), ...context });
const { UiColor, uiPalette } = run(palette + '\n({ UiColor, uiPalette })');
const colors = theme => Object.fromEntries(JSON.parse(read('resources/' + theme + '/element/color.json'))
  .color.map(({ name, value }) => [name, value.toLowerCase()]));

// Pair parentheses and builder bodies before reading modifiers. A child's styles, a
// callback or a sibling on the same line must never count towards its parent's chain.
function componentChains(source) {
  const clean = source.replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\/|'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|`(?:\\.|[^`\\])*`/g,
    text => ' '.repeat(text.length));
  const stack = [], close = new Map(), results = [];
  for (const m of clean.matchAll(/[(){}]/g)) {
    if (m[0] === '(' || m[0] === '{') stack.push(m.index);
    else close.set(stack.pop(), m.index);
  }
  const modifier = /\s*\.(\w+)\s*\(/y;
  for (const m of clean.matchAll(/\b([A-Z]\w*)\s*\(/g)) {
    let end = close.get(m.index + m[0].length - 1);
    if (end == null) continue;
    const body = clean.slice(end + 1).match(/^\s*\{/);
    if (body) end = close.get(end + body[0].length);
    const attributes = [];
    modifier.lastIndex = end + 1;
    let attr;
    while ((attr = modifier.exec(clean))) {
      const last = close.get(modifier.lastIndex - 1);
      if (last == null) break;
      attributes.push({ name: attr[1], value: source.slice(modifier.lastIndex, last).trim() });
      end = last;
      modifier.lastIndex = end + 1;
    }
    results.push({ name: m[1], start: m.index, end, attributes });
  }
  return results;
}

const ets = path.join(__dirname, '../entry/src/main/ets');
const views = fs.readdirSync(ets, { recursive: true }).filter(file => file.endsWith('.ets')).map(file => {
  const source = read('ets/' + file);
  return { file, source, components: componentChains(source) };
});
const at = (view, component) => view.file + ':' + view.source.slice(0, component.start).split('\n').length;
const attribute = (component, name) => component.attributes.find(a => a.name === name)?.value;

test('header buttons center decorative glyphs, preserving actions and accessible names', () => {
  const header = foundation.slice(foundation.indexOf('struct UiPageHeader'), foundation.indexOf('struct UiToggleRow'));
  for (const [action, icon] of [['back', 'chevron_left'], ['close', 'xmark']]) {
    const button = header.slice(header.indexOf("SymbolGlyph($r('sys.symbol." + icon + "'))")).split('onClick(')[0];
    assert.ok(button.startsWith('SymbolGlyph('), icon);
    assert.ok(button.includes('.id(this.' + action + 'Id).width(44).height(44).padding(0)'));
    assert.ok(button.includes('.accessibilityText(this.' + action + 'Text)'));
    assert.match(button, /accessibilityLevel\('no'\)/);
  }
  assert.equal((header.match(/Stack\(\{ alignContent: Alignment.Center \}\) \{\s*SymbolGlyph/g) || []).length, 2);
  for (const name of ['AppSettings', 'VirtualPlanPage', 'Devices', 'TerminalHub',
    'SharedFileTransfer', 'PortMapping', 'AppPicker', 'TransferHistory', 'RemoteOperationsPanel',
    'AdvancedPanel', 'RemoteDesktop', 'Terminal', 'RemoteTerminalPanel']) {
    assert.match(page(name), /UiPageHeader\(\{/, name);
    assert.doesNotMatch(page(name), /Button\(['"](?:‹|×|返回)['"]/, name);
  }
  assert.match(page('VirtualPlanPage'), /backId:'virtualPlanBack',\s*onBack:.*!this.onBackPress\(\)/);
  assert.match(page('SharedFileTransfer'), /backId:'filesBack',onBack:\(\)=>this.back\(\)/);
  assert.match(page('TransferHistory'), /backEnabled: !this.busy/);
  assert.match(page('Devices'), /backId:'closeDeviceDetails',closeId:'closeDeviceDetails'/);
});

test('sharing and desktop controls keep the system prompts and window actions', () => {
  const share = page('PcShare');
  assert.ok(share.includes('共享时请按系统提示选择屏幕并授权录屏。'));
  assert.match(share, /inputPermissionLabel\(this\.share\.inputState\).*id\('pcInputState'\)/);
  assert.match(share, /'等待系统授权':'允许键鼠控制'.*pcHost\.requestInput\(\).*id\('pcGrantInput'\)/);
  const desktop = page('RemoteDesktop');
  assert.match(desktop, /onToggleFullscreen:\(\)=>\{windowPolicy\.exitRemoteImmersive\(\);this\.dismissRemoteMenu\(\)/);
  assert.match(desktop, /id\('pcFullscreen'\).*onClick\(\(\)=>windowPolicy\.toggleRemoteImmersive\(\)\)/);
  assert.match(page('RemoteOperationsPanel'), /this\.desktopControls && this\.remoteFullscreen[\s\S]*id\('exitPcFullscreen'\)[\s\S]*this\.onToggleFullscreen\(\)/);
});

test('device detail status always precedes the rightmost close action in the shared header', () => {
  const header = foundation.slice(foundation.indexOf('struct UiPageHeader'), foundation.indexOf('struct UiToggleRow'));
  const details = page('Devices').split('  details(card:DeviceCard){')[1].split('  @Builder')[0];
  assert.match(details, /UiPageHeader\(\{title:card\.name,[\s\S]*showBack:!this\.split\(\),showClose:this\.split\(\)/);
  assert.match(details, /statusLabel:this\.selected\(\)\?\.statusLabel\|\|card\.statusLabel,statusTone:this\.stale\?'unknown'/);
  assert.match(details, /closeText:'关闭详情'[\s\S]*onClose:\(\)=>this\.closeDetails\(\)/);
  assert.doesNotMatch(details, /UiStatusBadge\(/);
  assert.match(header, /Row\(\{ space: UiSpace.gapSm \}\)[\s\S]*Text\(this\.title\)[\s\S]*UiStatusBadge\(\{ label: this\.statusLabel, tone: this\.statusTone \}\)\s*}\s*if \(this\.showClose\)/);
  assert.match(header, /sys\.symbol\.xmark[\s\S]*this\.onClose\(\)\)\s*}\s*}\.width\('100%'\)\.alignItems\(VerticalAlign\.Center\)/);
});

const framedChrome = ['Index', 'Devices', 'PcShare', 'Assistance', 'AppSettings', 'VirtualPlanPage',
  'Terminal', 'TerminalHub', 'PortMapping', 'TransferHistory', 'FileTransfer', 'AppPicker'];
const otherWindows = ['RemoteDesktop', 'DetachedView', 'PcFileWindow', 'PcKeyboardWindow', 'PcPrivacyMask'];

test('login keeps the method selector above a single inset card and usable throughout QR polling', () => {
  const source = page('Index');
  const body = source.slice(source.indexOf('  private pageBody() {'), source.indexOf('  smsForm(){'));
  const controls = componentChains(body);
  const selector = controls.find(c => c.name === 'UiSegmentControl');
  const scroll = controls.find(c => c.name === 'Scroll');
  assert.ok(selector.start < body.indexOf('this.qrForm()') && selector.start < body.indexOf('this.smsForm()'));
  const methods = body.slice(selector.start, selector.end + 1);
  assert.match(methods, /labels:\['验证码登录','扫码登录'\]/);
  assert.match(methods, /selectedKey:this\.qrSelected\?'qr':'sms'/);
  assert.match(methods, /available:this\.qrSelected\|\|/);
  assert.doesNotMatch(methods, /pending|checking|loading/);
  assert.match(methods, /this\.switchToQr\(\).*this\.switchToSms\(\)/);
  assert.equal(attribute(scroll, 'scrollBar'), 'BarState.Off');
  assert.equal(attribute(scroll, 'padding'), '{top:this.safeTop,bottom:this.safeBottom}');
  const cards = controls.filter(c => attribute(c, 'backgroundColor') === 'UiColor.surface');
  assert.equal(cards.length, 1);
  assert.equal(attribute(cards[0], 'borderRadius'), 'UiSpace.radius');
  const sms = source.slice(source.indexOf('  smsForm(){'),source.indexOf('  qrForm(){'));
  assert.match(sms, /UiActionButton\([^\n]+smsSubmitCode/);
  assert.ok(sms.indexOf("id('smsSubmitCode')") < sms.indexOf('登录由 UU 账号服务完成'));
  assert.doesNotMatch(sms, /QRCode\(|minHeight:310|loginHelp/);
});

test('every route has an explicit window policy, including settings subpages and embedded file panels', () => {
  const manifest = JSON.parse(read('resources/base/profile/main_pages.json')).src;
  assert.deepEqual(manifest.slice().sort(), [...framedChrome, ...otherWindows].map(n => 'pages/' + n).sort());
  for (const name of framedChrome) {
    const entry = page(name).split('@Entry')[1];
    assert.match(entry, /build\(\) \{\s*Column\(\) \{\s*MainWindowTitle\(\{ chrome: this\.chrome \}\)/, name);
    assert.match(entry, /MainWindowTitle\([\s\S]*?\.width\('100%'\)\.layoutWeight\(1\)/, name);
    assert.match(entry, /onPageShow\(\):\s*void\s*\{\s*this\.chrome\.show\(\)/, name);
    assert.match(entry, /onPageHide\(\):\s*void\s*\{\s*this\.chrome\.hide\(\)/, name);
  }
  const frame = page('MainWindowChrome');
  assert.match(frame, /this\.chrome\.attach\([\s\S]*aboutToDisappear\(\): void \{ this\.chrome\.detach\(\)/);
  assert.match(frame, /if \(this\.active\) \{\s*WindowDragStrip\(\{ rightInset: this\.rightInset, stripHeight: this\.stripHeight \}\)[\s\S]*\.height\(this\.active \? this\.stripHeight : 0\)/);
  assert.match(page('AppSettings'), /MainWindowTitle\([\s\S]*this\.pageBody\(\)[\s\S]*this\.page==='home'[\s\S]*this\.page==='update'/);
  for (const name of otherWindows) assert.doesNotMatch(page(name), /MainWindowTitle\(|beginHomeChrome\(/, name);
  for (const name of ['DetachedView', 'RemoteDesktop']) assert.match(page(name), /beginScopedRemoteTitle\(/, name);
  for (const name of ['PcFile', 'PcKeyboard']) assert.match(read('ets/pc/' + name + 'Windows.ets'), /createSubWindowWithOptions\([\s\S]*decorEnabled: true/);
  assert.match(read('ets/pc/PcPrivacy.ets'), /mask\.setWindowDecorVisible\(false\)/);
  assert.doesNotMatch(page('SharedFileTransfer') + page('TransferHistory').split('@Entry')[0], /MainWindowTitle\(|applyRemote\(/);
});

test('ordinary route backgrounds extend under both system bars with inset content and themed foreground', () => {
  for (const name of framedChrome) {
    const source = page(name).replace(/\s/g, '');
    assert.ok(source.includes('.ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM],[LayoutSafeAreaEdge.TOP,LayoutSafeAreaEdge.BOTTOM])'), name);
    assert.ok(source.includes('.expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM])'), name);
    assert.ok(source.includes('.backgroundColor(UiColor.' + (name === 'Terminal' ? 'terminalBackground' : 'background') + ').ignoreLayoutSafeArea'), name);
  }
  for (const name of framedChrome) {
    const ui = name === 'FileTransfer' ? page('SharedFileTransfer') : page(name);
    for (const side of ['Top', 'Bottom']) {
      assert.ok(ui.includes("@StorageLink('uuSafe" + side + "')"), name);
      assert.ok(ui.includes('this.safe' + side), name);
    }
  }
  assert.match(page('FileTransfer'), /MainWindowTitle\([\s\S]*SharedFileTransfer\(/);
  assert.match(page('Terminal'), /padding\(\{bottom:this\.safeBottom\}\)\.backgroundColor\(UiColor\.terminalBackground\)/);
  const policy = page('WindowPolicy');
  assert.match(policy, /setWindowLayoutFullScreen\(true\)/);
  assert.match(policy, /statusBarColor:'#00000000',navigationBarColor:'#00000000',statusBarContentColor:foreground,navigationBarContentColor:foreground/);
  assert.match(policy, /current\.setWindowBackgroundColor\(background\)/);
  assert.match(policy, /private async ensureLayoutFullScreen[\s\S]*?setWindowLayoutFullScreen\(true\)/);
  assert.match(policy, /refreshSystemBars\(\)[\s\S]*?ensureLayoutFullScreen\(current\)/);
  assert.match(policy, /current\.on\('windowTitleButtonRectChange',this\.homeListener\)/);
  assert.match(policy, /this\.main\?\.on\('avoidAreaChange',this\.avoidChanged\)/);
  assert.match(read('ets/entryability/EntryAbility.ets'), /onConfigurationUpdate\([^)]*\):void \{windowPolicy\.refreshSystemBars\(\)/);
  assert.match(read('ets/entryability/EntryAbility.ets'), /loadContent\('pages\/Index',\s*\(err: BusinessError\) => \{[\s\S]*?windowPolicy\.refreshSystemBars\(\)/);
  assert.match(read('ets/viewability/DetachedViewAbility.ets'), /loadContent\('pages\/DetachedView',\s*storage\)\.then\(\(\) => \{ this\.policy\.refreshSystemBars\(\); \}\)/);
});

function windowFixture(type) {
  const events = {}, timers = new Map(), decor = [], painted = [], background = [], fullscreen = [], storage = {};
  const areas = {system: [72, 0], cutout: [84, 0], indicator: [0, 48]};
  let sequence = 0, visible = true;
  const actions = [];
  let status = 0;
  const main = {
    getWindowStatus: () => status,
    async maximize(mode) { status = mode === 'fullscreen' ? 1 : 2; actions.push(mode); },
    async recover() { status = 0; actions.push('recover'); },
    async startMoving() { actions.push('move'); },
    getWindowDecorVisible: () => visible,
    setWindowDecorVisible(value) { visible = value; decor.push(value); },
    getWindowDecorHeight: () => 40, getDecorButtonStyle: () => ({}),
    setWindowDecorHeight() {}, setDecorButtonStyle() {}, setWindowTitleMoveEnabled() {},
    getTitleButtonRect: () => ({width: 138, right: 8, top: 4, height: 32}),
    on(name, fn) { events[name] = fn; }, off(name) { delete events[name]; },
    getUIContext: () => ({px2vp: v => v / 2}), getWindowProperties: () => ({windowRect: {width: 1920, height: 1080}}),
    getWindowAvoidArea(kind) {
      const [top, bottom] = areas[kind] || [0, 0];
      return {topRect: {height: top}, bottomRect: {height: bottom}, leftRect: {width: 0}, rightRect: {width: 0}};
    },
    async setPreferredOrientation() {}, async setWindowLayoutFullScreen(value) { fullscreen.push(value); },
    async setWindowSystemBarEnable() {},
    setWindowBackgroundColor(value) { background.push(value); }, async setWindowSystemBarProperties(value) { painted.push(value); }
  };
  const module = read('ets/pages/WindowModeModel.ts') + '\n' + page('WindowPolicy') + '\n' + page('MainWindowChrome').split('@Component')[0];
  const api = run(module.replace(/^import\s+\{[^}]+\}\s+from [^;]+;/gm, '') + '\n({windowPolicy, MainWindowChrome})', {
    deviceInfo: {deviceType: type}, remoteLayout: () => ({}), hilog: {warn() {}, info() {}},
    window: {WindowStatusType: {UNDEFINED: 0, FULL_SCREEN: 1, MAXIMIZE: 2, FLOATING: 4},
      MaximizePresentation: {EXIT_IMMERSIVE: 'maximize', ENTER_IMMERSIVE: 'fullscreen'}, Orientation: {UNSPECIFIED: 0, AUTO_ROTATION_RESTRICTED: 1},
      AvoidAreaType: {TYPE_CUTOUT: 'cutout', TYPE_SYSTEM: 'system', TYPE_NAVIGATION_INDICATOR: 'indicator'}},
    ConfigurationConstant: {ColorMode: {}}, $r: name => ({id: name.split('.').pop()}),
    AppStorage: {setOrCreate(key, value) { storage[key] = value; }},
    setTimeout(fn) { timers.set(++sequence, fn); return sequence; }, clearTimeout(id) { timers.delete(id); }
  });
  const theme = colors('base');
  api.windowPolicy.attach({getMainWindowSync: () => main},
    {resourceManager: {getColorSync: id => parseInt('ff' + theme[id].slice(1), 16)}});
  return { ...api, storage, events, decor, painted, background, fullscreen, theme, areas, actions, main, timers,
    setStatus(next) { status = next; events.windowStatusChange(next); },
    drain() {
      for (const [id, fn] of [...timers]) { if (timers.delete(id)) fn(); }
    }
  };
}

test('blank PC title strip drags and toggles normal maximize without using remote fullscreen', async () => {
  const { windowPolicy: policy, MainWindowChrome, actions } = windowFixture('pc');
  const chrome = new MainWindowChrome();
  chrome.attach(() => {});
  policy.startWindowMove();
  policy.toggleWindowSize();
  policy.toggleWindowSize();
  assert.deepEqual(actions, ['move', 'maximize', 'recover']);
  const strip = page('WindowDragStrip');
  assert.match(strip, /TouchType\.Down[\s\S]*windowPolicy\.startWindowMove\(\)/);
  assert.match(strip, /TapGesture\(\{ count: 2 \}\)[\s\S]*windowPolicy\.toggleWindowSize\(\)/);
  assert.match(strip, /right: this\.rightInset > 0 \? this\.rightInset : 168/);
  chrome.detach();
  await policy.serial;
});

test('system maximize and title double click leave the remote header visible, only the full screen action hides it', async () => {
  const {windowPolicy: policy, actions, setStatus} = windowFixture('2in1');
  policy.beginRemoteTitle(() => {});
  setStatus(1); // System maximize may first request FULL_SCREEN.
  setStatus(1);
  assert.deepEqual(actions, ['maximize']);
  assert.equal(policy.snapshot().fullscreen, false);
  setStatus(2);
  policy.toggleRemoteWindowSize();
  setStatus(4);
  policy.toggleRemoteWindowSize();
  setStatus(2);
  assert.equal(policy.snapshot().fullscreen, false);
  assert.deepEqual(actions, ['maximize', 'recover', 'maximize']);
  policy.toggleRemoteImmersive();
  setStatus(1);
  assert.equal(policy.snapshot().fullscreen, true);
  assert.equal(actions.at(-1), 'fullscreen');
  policy.exitRemoteImmersive();
  assert.equal(actions.at(-1), 'recover');
  assert.equal(policy.snapshot().fullscreen, false);
  setStatus(4);
  policy.toggleRemoteImmersive();
  setStatus(1);
  setStatus(2);
  assert.equal(policy.snapshot().fullscreen, false);
  policy.toggleRemoteImmersive();
  setStatus(1);
  await policy.applyRemote(false);
  assert.equal(policy.snapshot().fullscreen, false);
  assert.equal(actions.at(-1), 'recover');
  policy.detach();
});

test('a phone entering fullscreen is never converted to a maximized PC window', () => {
  const {windowPolicy: policy, actions, setStatus} = windowFixture('phone');
  setStatus(1);
  assert.deepEqual(actions, []);
  assert.equal(policy.snapshot().fullscreen, false);
  policy.detach();
});

test('a missing or invalid title button rect keeps the merged title and bounds retries until a valid measurement', () => {
  for (const getRect of [() => { throw new Error('not ready'); },
    () => ({width: 0, right: 0, top: 0, height: 0}), () => ({width: 980, right: 5, top: 4, height: 32})]) {
    const {windowPolicy: policy, main, events, decor, timers, drain} = windowFixture('pc');
    main.getTitleButtonRect = getRect;
    const updates = [];
    policy.beginRemoteTitle((active, right) => updates.push([active, right]));
    assert.deepEqual(updates.at(-1), [true, 168]);
    assert.equal(timers.size, 2);
    drain();
    assert.equal(timers.size, 0);
    assert.ok(decor.length > 0 && decor.every(shown => !shown));
    const notify = events.windowTitleButtonRectChange;
    notify({width: 190, right: 8, top: 4, height: 32});
    assert.deepEqual(updates.at(-1), [true, 206]);
    notify({width: NaN, right: 0, top: 0, height: 32});
    assert.deepEqual(updates.at(-1), [true, 206]);
    notify({width: 120, right: 8, top: 4, height: 32});
    assert.deepEqual(updates.at(-1), [true, 136]);
    policy.endRemoteTitle();
    notify({width: 150, right: 8, top: 0, height: 32});
    drain();
    assert.deepEqual(updates.at(-1), [false, 0]);
    assert.equal(decor.at(-1), true);
    policy.detach();
  }
});

test('a rejected or throwing full screen request restores the remote header', async () => {
  for (const fail of [() => { throw new Error('unavailable'); }, async () => { throw new Error('rejected'); }]) {
    const {windowPolicy: policy, main} = windowFixture('pc');
    policy.beginRemoteTitle(() => {});
    main.maximize = fail;
    policy.toggleRemoteImmersive();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(policy.snapshot().fullscreen, false);
    main.getWindowStatus = () => { throw new Error('unavailable'); };
    assert.doesNotThrow(() => policy.toggleRemoteWindowSize());
    policy.detach();
  }
});

test('PC route handoff keeps decor hidden, ignores old owners and restores it on final detach', async () => {
  const {windowPolicy: policy, MainWindowChrome, events, areas, decor, drain} = windowFixture('2in1');
  areas.cutout = [0, 0];
  const a = new MainWindowChrome(), b = new MainWindowChrome();
  let strip;
  const update = (...args) => { strip = args; };
  a.attach(update);
  a.show();
  assert.deepEqual(strip, [true, 154, 36]);
  assert.equal(policy.insets().top, 8);
  events.windowTitleButtonRectChange({width: 190, right: 8, top: 4, height: 42});
  assert.deepEqual(strip, [true, 206, 40]);
  assert.equal(policy.insets().top, 6);
  b.attach(update);
  a.hide();
  assert.ok(policy.homeChromeActive);
  b.hide();
  a.show();
  drain();
  assert.equal(decor.includes(true), false);
  policy.beginRemoteTitle(() => {});
  a.hide();
  assert.ok(policy.titleActive && !policy.homeChromeActive);
  policy.endRemoteTitle();
  b.show();
  drain();
  assert.equal(decor.includes(true), false);
  b.detach();
  drain();
  assert.equal(decor.at(-1), true);
  assert.equal(events.windowTitleButtonRectChange, undefined);
  await policy.serial;
});

test('editing a plan from the remote desktop shows ordinary bars without losing the remote orientation', async () => {
  assert.match(page('VirtualPlanPage'), /origin==='remote'.*this\.chrome\.keepRemoteOrientation=true/);
  const {windowPolicy: policy, MainWindowChrome} = windowFixture('phone');
  policy.setRemoteOrientation(2);
  await policy.applyRemote(true);
  const editor = new MainWindowChrome();
  editor.keepRemoteOrientation = true;
  editor.attach(() => {});
  await policy.serial;
  assert.equal(policy.wantedRemote, false);
  editor.detach();
  await policy.applyRemote(true);
  assert.equal(policy.getRemoteOrientation(), 2);
  await policy.applyRemote(false);
  assert.equal(policy.getRemoteOrientation(), 0);
});

test('phone and tablet update both insets and system-bar colors without a PC strip', async () => {
  for (const type of ['phone', 'tablet']) {
    const {windowPolicy: policy, MainWindowChrome, events, storage, areas, theme, painted, background, fullscreen, decor} = windowFixture(type);
    new MainWindowChrome().attach(active => assert.equal(active, false));
    await policy.serial;
    assert.equal(storage.uuSafeTop, 50);
    assert.equal(storage.uuSafeBottom, 32);
    assert.equal(fullscreen.at(-1), true);
    areas.cutout = [0, 0];
    areas.indicator = [0, 64];
    events.avoidAreaChange();
    assert.equal(storage.uuSafeTop, 44);
    assert.equal(storage.uuSafeBottom, 40);
    for (const mode of ['base', 'dark']) {
      Object.assign(theme, colors(mode));
      await policy.refreshSystemBars();
      const bars = painted.at(-1);
      for (const bar of ['statusBar', 'navigationBar']) {
        assert.equal(bars[bar + 'Color'], '#00000000');
        assert.equal(bars[bar + 'ContentColor'], '#ff' + theme.ui_text.slice(1));
      }
      assert.equal(background.at(-1), '#ff' + theme.ui_background.slice(1));
      assert.equal(fullscreen.at(-1), true);
    }
    assert.deepEqual(decor, []);
  }
});

test('page scroll containers hide overlay bars without disabling scrolling', () => {
  const counts = { Scroll: 0, List: 0, UiPageHeader: 0 };
  for (const view of views) {
    const containers = view.components.filter(c => ['Scroll', 'List', 'Grid', 'WaterFlow'].includes(c.name));
    for (const c of containers) {
      if (c.name in counts) counts[c.name]++;
      assert.equal(attribute(c, 'scrollBar'), 'BarState.Off', at(view, c));
    }
    for (const header of view.components.filter(c => c.name === 'UiPageHeader')) {
      counts.UiPageHeader++;
      assert.ok(!containers.some(c => c.start < header.start && c.end > header.start), at(view, header));
    }
    assert.doesNotMatch(view.source,
      /BarState\.(?:Auto|On)|\.enableScrollInteraction\(false\)|\.scrollable\(ScrollDirection\.None\)/, view.file);
  }
  assert.deepEqual(counts, { Scroll: 33, List: 4, UiPageHeader: 15 });
  const dock = page('RemoteKeyboardDock');
  const keyboard = dock.slice(dock.indexOf('  fullKeyboard(){'), dock.indexOf('  build(){', dock.indexOf('  fullKeyboard(){')));
  assert.match(keyboard, /\.scrollable\(ScrollDirection\.Horizontal\)\.scrollBar\(BarState\.Off\)\s*}\.width[\s\S]*?\.scrollBar\(BarState\.Off\)/);
});

test('fixed headers precede the scroll body, including the height-limited remote drawer', () => {
  for (const name of ['RemoteOperationsPanel', 'AppSettings', 'TransferHistory',
    'AppPicker', 'AdvancedPanel', 'Terminal']) {
    const view = page(name);
    const header = view.indexOf('UiPageHeader(');
    const body = view.search(/\b(?:Scroll|List)\s*\(/);
    assert.ok(header >= 0 && header < body, name);
  }
  const operations = page('RemoteOperationsPanel');
  assert.match(operations, /Scroll\(this\.contentScroller\)[\s\S]*?id\('operationsContent'\)[\s\S]*?this\.pcBodyMaxHeight\(\)[\s\S]*?\.scrollBar\(BarState\.Off\)/);
  assert.match(operations, /id\('remoteToolsPanel'\).*\.padding\(this\.compact\?10:\(this\.desktopControls\?16:20\)\)/);
});

test('multiline input and terminal overlays stay clear of the last column', () => {
  for (const name of ['RemoteKeyboardDock', 'RemoteTerminalPanel']) {
    assert.match(page(name), /TextArea\([^\n]*\)[\s\S]*?\.barState\(BarState\.Off\)/);
  }
  assert.match(page('RemoteTerminalPanel'), /\.verticalScrollBarAccess\(false\)\.horizontalScrollBarAccess\(false\)/);
  const css = read('resources/rawfile/terminal/terminal.css');
  assert.match(css, /#reader\{[^}]*overflow:auto/);
  assert.match(css, /\.xterm-scrollable-element\s*>\s*\.scrollbar\{display:none/);
});

test('remote surfaces use their own palette and all semantic colors resolve in both themes', () => {
  assert.equal(uiPalette().background, UiColor.background);
  assert.equal(uiPalette(true).background, UiColor.remotePanel);
  assert.equal(uiPalette(true).surface, UiColor.remoteGroup);
  assert.equal(uiPalette(true).text, uiPalette().text);
  for (const theme of ['base', 'dark']) {
    const values = colors(theme);
    for (const name of Object.values(UiColor)) assert.ok(values[name], theme + ' ' + name);
    assert.match(values[UiColor.remotePanel], /^#[a-f0-9]{8}$/);
    assert.notEqual(values[UiColor.remotePanel].slice(1, 3), 'ff');
  }
  for (const name of ['Terminal', 'RemoteTerminalPanel', 'VirtualKeyControl', 'VirtualPlanPage',
    'VirtualMousePanel', 'PcPrivacyMask', 'RemoteRailButton', 'TransferHistory', 'Devices']) {
    assert.doesNotMatch(page(name), /#[a-f0-9]{6,8}\b|\bColor\.(White|Black)\b/i, name);
  }
});

test('ordinary and Codex xterm sessions follow theme changes in place and on reopen', () => {
  const css = read('resources/rawfile/terminal/terminal.css');
  const modes = [...css.matchAll(/--terminal-background:(#[a-f0-9]+);--terminal-text:(#[a-f0-9]+)/gi)];
  assert.match(css, /@media\s*\(prefers-color-scheme:\s*dark\)/);
  assert.match(css, /\.xterm-viewport\{background-color:var\(--terminal-background\)/);
  assert.match(page('RemoteTerminalPanel'), /\.darkMode\(this.webMode\(\)\)/);
  assert.equal(modes.length, 2);
  const media = { matches: false, addEventListener(type, fn) { assert.equal(type, 'change'); this.change = fn; } };
  const window = { matchMedia: () => media };
  const element = { addEventListener() {} };
  let active;
  class Terminal {
    constructor(options) { this.options = options; active = this; }
    textarea = { setAttribute() {} };
    parser = { registerOscHandler() {} };
    loadAddon() {}
    open() {}
    onData() {}
    dispose() {}
  }
  vm.runInNewContext(read('resources/rawfile/terminal/terminal.js'), {
    window, document: { getElementById: () => element }, Terminal,
    getComputedStyle: () => ({
      getPropertyValue: name => modes[Number(media.matches)][name === '--terminal-background' ? 1 : 2]
    }),
    FitAddon: { FitAddon: class {} }, SerializeAddon: { SerializeAddon: class {} },
    ResizeObserver: class { observe() {} }
  });
  function check(theme) {
    const values = colors(theme);
    const current = active.options.theme;
    assert.equal(current.background, values[UiColor.terminalBackground]);
    assert.equal(current.foreground, values[UiColor.terminalText]);
    assert.notEqual(current.cursor, current.background);
  }
  check('base');
  const original = active;
  media.matches = true;
  media.change();
  assert.equal(active, original);
  check('dark');
  assert.notEqual(colors('dark')[UiColor.terminalBackground], '#ffffff');
  window.uuTerminal.open('', 80, 24, 'codex');
  check('dark');
  media.matches = false;
  media.change();
  check('base');
});

test('native and custom dialogs share tones, preserve cancellation and guard duplicate actions', async () => {
  const functions = dialogs.slice(dialogs.indexOf('export interface'), dialogs.indexOf('@CustomDialog'));
  const choose = dialogs.slice(dialogs.indexOf('  private handled'), dialogs.indexOf('  build()'));
  const { showUiThemeDialog, Dialog } = run(palette + '\n' + functions + '\nclass Dialog {\n' + choose +
    '\n}\n({ showUiThemeDialog, Dialog })', { BlurStyle: { NONE: 0 } });
  const events = [];
  const cancel = () => events.push('cancel');
  const buttons = ['cancel', 'primary', 'danger'].map(tone => ({
    value: tone, tone, action: async () => { await Promise.resolve(); events.push(tone); }
  }));
  let shown;
  showUiThemeDialog({ showAlertDialog: options => { shown = options; } }, { cancel, buttons });
  assert.equal(shown.cancel, cancel);
  assert.equal(shown.buttons[0].defaultFocus, true);
  assert.equal(shown.buttons[1].backgroundColor, UiColor.primary);
  assert.equal(shown.buttons[2].fontColor, UiColor.error);
  assert.equal(shown.buttons[2].backgroundColor, UiColor.errorSoft);
  assert.equal(shown.buttons[2].defaultFocus, false);
  await shown.buttons[1].action();
  const modal = new Dialog();
  modal.controller = { close() { events.push('close'); } };
  modal.choose({ ...buttons[2], enabled: false });
  modal.choose(buttons[2]);
  modal.choose(buttons[2]);
  await Promise.resolve();
  assert.deepEqual(events, ['primary', 'close', 'danger']);
  assert.match(dialogs, /cornerRadius: UiSpace.sheetRadius/);
  assert.match(dialogs, /borderRadius\(UiSpace.sheetRadius\)/);
  for (const name of ['Assistance', 'PortMapping', 'VirtualPlanPage', 'Devices', 'Terminal']) {
    assert.match(page(name), /showUiThemeDialog\(this.getUIContext\(\)/, name);
    assert.doesNotMatch(page(name), /AlertDialog\.show\(|\.showAlertDialog\(/, name);
  }
});

test('history distinguishes records-only and local file deletion and rejects a stale confirmation', async () => {
  const history = page('TransferHistory');
  const methods = history.slice(history.indexOf('  private resetClear'), history.indexOf('  build()'));
  const events = [];
  const panel = run('new class {\n' + methods + '\n}()', {
    hasReceivedFile: row => row.local,
    removeTransferRecord: async (_, row, remove) => { events.push([row.id, remove]); return true; }
  });
  Object.assign(panel, { context: {}, owner: 'first', dialog: { open() {}, close() {} }, refresh: async () => {} });
  panel.ask([{ id: 1, local: false }]);
  const stale = panel.dialogOptions.buttons;
  assert.equal(stale[2].enabled, false);
  panel.dismissClear();
  panel.owner = 'second';
  panel.ask([{ id: 2, local: true }]);
  const current = panel.dialogOptions.buttons;
  stale[1].action();
  assert.equal(current[2].enabled, true);
  current[1].action();
  await new Promise(resolve => setImmediate(resolve));
  panel.ask([{ id: 3, local: true }]);
  panel.dialogOptions.buttons[2].action();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(events, [[2, false], [3, true]]);
  assert.match(history, /builder: UiThemeDialog/);
  assert.doesNotMatch(history, /confirmClear\(|#66000000/);
});

test('plan actions keep an 8vp gap between buttons and wrapped lines', () => {
  const plan = page('VirtualPlanPage');
  const groups = componentChains(plan).filter(c => c.name === 'Flex')
    .map(c => plan.slice(c.start, c.end + 1));
  const more = groups.find(group => group.includes("'virtualCopy-'"));
  assert.ok(more, 'expanded local plan menu');
  for (const action of ['Copy', 'Update', 'Inspect', 'Export', 'Delete', 'MoreClose']) {
    assert.ok(more.includes("'virtual" + action + "-'"), action);
  }
  for (const marker of ["'virtualCopy-'", "'virtualUse-'", "'virtualDownload-'", "'virtualDraftSave'", 'this.paletteItem(']) {
    assert.match(groups.find(group => group.includes(marker)) || '', /^Flex\(PLAN_ACTIONS\)/, marker);
  }
  const options = plan.slice(plan.indexOf('const PLAN_ACTIONS:'), plan.indexOf('@Entry'));
  assert.match(options, /wrap:\s*FlexWrap\.Wrap\b/);
  assert.match(options, /justifyContent:\s*FlexAlign\.Start\b/);
  assert.match(options, /space:\s*\{\s*main:\s*LengthMetrics\.vp\(UiSpace\.gapSm\),\s*cross:\s*LengthMetrics\.vp\(UiSpace\.gapSm\)\s*\}/);
  assert.doesNotMatch(plan.slice(plan.indexOf('private paletteItem('), plan.indexOf('private addPalette(')), /\.margin\(/);
});

test('destructive actions have a dedicated tone in the page and confirmation', () => {
  const secondary = foundation.slice(foundation.indexOf('struct UiSecondaryButton'), foundation.indexOf('struct UiPageHeader'));
  assert.match(secondary, /@Prop danger: boolean = false/);
  assert.match(secondary, /this\.danger \? UiColor.errorSoft/);
  assert.match(page('Devices'), /id\('removeDevice'\)\.fontColor\(UiColor.error\)\.backgroundColor\(UiColor.errorSoft\)/);
  assert.match(page('Devices'), /Button\('退出'\).*UiColor.errorSoft.*UiColor.error\)/);
  assert.match(page('PortMapping'), /Button\('删除'\).*UiColor.error\).*UiColor.errorSoft/);
  const plan = page('VirtualPlanPage');
  assert.match(plan, /danger\?UiColor.error:/);
  assert.match(plan, /danger\?UiColor.errorSoft:/);
  assert.equal((plan.match(/miniButton\('删除(?:控件)?'.*,true\)$/gm) || []).length, 2);
  for (const name of ['Devices', 'PortMapping', 'VirtualPlanPage']) {
    assert.match(page(name), /tone:'danger',value:'删除/, name);
  }
});

test('only the outer drawer clips corners and video and pointer colors remain invariant', () => {
  const desktop = page('RemoteDesktop');
  const sheet = desktop.slice(desktop.indexOf("id('remoteMenuSheet')"), desktop.indexOf('.hitTestBehavior(HitTestMode.Default)', desktop.indexOf("id('remoteMenuSheet')")));
  assert.match(sheet, /\.clip\(true\)\.borderRadius\(UiSpace.sheetRadius\)/);
  const panel = page('RemoteOperationsPanel').split("id('remoteToolsPanel')")[1];
  assert.match(panel, /\.backgroundColor\(uiPalette\(true\).background\)/);
  assert.doesNotMatch(panel, /\.borderRadius\(/);
  assert.equal((desktop.match(/backgroundColor\('#03070D'\)/g) || []).length, 3);
  assert.match(desktop, /fill\('#FFFFFF'\)\.stroke\('#111111'\)/);
});

test('each component owns a single value for every visual modifier', () => {
  function check(view) {
    for (const c of view.components) {
      const seen = new Set();
      for (const { name, value } of c.attributes) {
        if (!['fontColor', 'backgroundColor', 'borderRadius', 'padding', 'margin', 'fontSize',
          'width', 'height', 'border', 'scrollBar', 'accessibilityText'].includes(name)) continue;
        // border({ radius }) and borderRadius(...) write the same property.
        const keys = name === 'border' && /\bradius\s*:/.test(value) ? [name, 'borderRadius'] : [name];
        for (const key of keys) {
          if (seen.has(key)) assert.fail(at(view, c) + ' repeated ' + key);
          seen.add(key);
        }
      }
    }
  }
  for (const view of views) check(view);
  const sample = "Button() { Text('x').fontColor(a) }.fontColor(b).onClick(() => f()).fontColor(c)";
  assert.throws(() => check({ file: 'fixture', source: sample, components: componentChains(sample) }), /repeated fontColor/);
});

test('page scaffold preserves safe insets, top alignment and explicit width exceptions', () => {
  const start = foundation.indexOf('export class UiPageScaffold');
  const layout = foundation.slice(start, foundation.indexOf('@Component', start));
  const scaffold = run(palette + '\n' + layout + '\nUiPageScaffold', { Alignment: { Top: 'top' } });
  assert.deepEqual({ ...scaffold.padding(30, 20) }, { top: 42, bottom: 32, left: 18, right: 18 });
  assert.deepEqual({ ...scaffold.padding(30, 20, 10, 4, 2) }, { top: 34, bottom: 22, left: 10, right: 10 });
  assert.equal(scaffold.content().maxWidth, 720);
  assert.equal(scaffold.content(1360).maxWidth, 1360);
  assert.equal(scaffold.scrollAlign, 'top');
  for (const name of ['AppSettings', 'PortMapping', 'TerminalHub', 'VirtualPlanPage']) {
    assert.match(page(name), /\.padding\(UiPageScaffold\.padding\(this\.safeTop,\s*this\.safeBottom/, name);
  }
  assert.match(page('Assistance'), /:UiPageScaffold\.padding\(this\.safeTop,this\.safeBottom/);
  assert.match(read('ets/pc/AppNavigation.ets'), /UiPageScaffold\.padding\(safeTop, safeBottom, UiSpace\.page, UiSpace\.gap, 0\)/);
  for (const name of ['AppSettings', 'PortMapping', 'PcShare']) {
    assert.match(page(name), /\.align\(UiPageScaffold\.scrollAlign\)\.scrollBar\(BarState\.Off\)/, name);
  }
  for (const [name, width] of [['PcShare', 1360], ['Assistance', 760], ['PortMapping', 680]]) {
    assert.ok(page(name).includes('UiPageScaffold.content(' + width + ')'), name);
  }
  assert.match(page('AppSettings'), /UiPageScaffold\.content\(.*'about'.*'update'\?600:undefined\)/);
  assert.match(page('PcShare'), /windowWidth>=1240/);
  assert.doesNotMatch(page('Devices') + page('RemoteDesktop'), /UiPageScaffold\.content\(/);
});

test('all four PC tabs anchor the same full-height sidebar below the same drag strip', () => {
  const nav = read('ets/pc/AppNavigation.ets');
  const layout = foundation.slice(foundation.indexOf('export class UiPageScaffold')).split('@Component')[0];
  const pc = run(palette + layout + nav.slice(nav.indexOf('export class PcNavigationLayout')).split('@Component')[0] +
    '\nPcNavigationLayout', { Alignment: { Top: 'top' } });
  assert.deepEqual([pc.wideAt, pc.width, pc.gap], [840, 156, 24]);
  const frames = [
    ['Devices', "this.accountOpen?'account':'devices'"],
    ['PcShare', "'share'"],
    ['Assistance', "'assistance'"]
  ];
  for (const [name, selected] of frames) {
    const body = page(name).split('  build() {')[1];
    assert.match(body, /^\s*Column\(\) \{\s*MainWindowTitle\(\{ chrome: this\.chrome \}\)/, name);
    assert.ok(body.includes('if(pcHost.supported&&this.windowWidth>=PcNavigationLayout.wideAt){AppNavigation({selected:' + selected + ',wide:true,'), name);
    assert.ok(body.includes('if(pcHost.supported&&this.windowWidth<PcNavigationLayout.wideAt){AppNavigation({selected:' + selected + ',onSelect:'), name);
    const components = componentChains(body);
    const sidebar = components.filter(c => c.name === 'AppNavigation');
    assert.equal(sidebar.length, 2, name);
    const rows = components.filter(c => c.name === 'Row' && c.start < sidebar[0].start && c.end > sidebar[1].end);
    assert.equal(rows.length, 1, name);
    const row = rows[0];
    assert.equal(attribute(row, 'width'), "'100%'", name);
    assert.equal(attribute(row, 'layoutWeight'), '1', name);
    assert.equal(attribute(row, 'alignItems'), 'VerticalAlign.Top', name);
    assert.equal(attribute(components[0], 'width'), "'100%'", name);
    assert.equal(attribute(components[0], 'height'), "'100%'", name);
    assert.equal(attribute(components[0], 'padding'), undefined, name);
    for (const target of [components[0], row, ...sidebar]) {
      for (const attr of ['constraintSize', 'margin', 'position', 'offset', 'translate', 'justifyContent']) {
        assert.equal(attribute(target, attr), undefined, name + '.' + attr);
      }
    }
    const space = body.slice(row.start).match(/^Row\(\{space:(.*?)\}\)/)[1];
    const frame = { PcNavigationLayout: pc, pcHost: { supported: true }, safeTop: 8, safeBottom: 12 };
    assert.equal(run(space, frame), pc.gap);
    assert.deepEqual({ ...run('(' + attribute(row, 'padding') + ')', frame) },
      { left: 24, right: 24, top: 20, bottom: 12 }, name);
    const content = components.find(c => c.name === 'Column' && c.start > sidebar[0].end && c.end > sidebar[1].end);
    assert.equal(attribute(content, 'layoutWeight'), '1', name);
    assert.equal(attribute(content, 'height'), "'100%'", name);
  }
  const wide = nav.split('if(this.wide){')[1].split('}else{')[0];
  assert.match(wide, /Column\(\{space:16\}\)\s*\{\s*Text\('UUHarmony'\)[\s\S]*?\.width\('100%'\)\.padding\(\{bottom:4\}\)/);
  assert.deepEqual([...wide.matchAll(/this\.item\('([^']+)'/g)].map(m => m[1]), ['devices','share','assistance','account']);
  assert.match(wide, /\.width\(PcNavigationLayout\.width\)\.height\('100%'\)\.alignItems\(HorizontalAlign.Start\)\.padding\(\{right:16\}\)/);
  const item = componentChains(nav).find(c => c.name === 'Button');
  assert.equal(attribute(item, 'padding'), '14');
  assert.equal(attribute(item, 'width'), "'100%'");
  assert.equal(attribute(item, 'constraintSize'), '{minHeight:48}');
  const labels = componentChains(nav).filter(c => c.name === 'Text');
  assert.deepEqual(labels.map(c => attribute(c, 'maxLines')), ['1','1']);
  assert.deepEqual(labels.map(c => attribute(c, 'maxFontSize')), ['UiFont.action','UiFont.titleSm']);
  // HarmonyOS Sans SC Bold at 22 fp needs 130.57 vp. The longest item has five 16 fp glyphs.
  assert.ok(pc.width - 16 >= 131);
  assert.ok(pc.width - 16 - 2 * Number(attribute(item, 'padding')) >= 5 * 16);
});

test('detail action headers have identical metrics and empty pinned apps add no space', () => {
  const space = run(palette + '\nUiSpace');
  for (const [compact, height, inset] of [[false,56,16],[true,44,10]]) {
    assert.equal(space.deviceActionHeight(compact), height);
    assert.deepEqual({ ...space.deviceActionPadding(compact) }, {left: inset, right: inset});
  }
  const devices = page('Devices');
  const details = devices.split('  details(card:DeviceCard){')[1].split('  @Builder')[0];
  const action = devices.split('  actionRow(')[1].split('  @Builder')[0];
  const pinned = page('PinnedApplications').split('  build(){')[1];
  for (const source of [action, pinned]) {
    const row = componentChains(source).find(c => c.name === 'Row');
    assert.equal(attribute(row, 'alignItems'), 'VerticalAlign.Center');
    assert.equal(attribute(row, 'constraintSize').replace('compact()', 'compact'), '{minHeight:UiSpace.deviceActionHeight(this.compact)}');
    assert.equal(attribute(row, 'padding').replace('compact()', 'compact'), 'UiSpace.deviceActionPadding(this.compact)');
  }
  assert.equal(attribute(componentChains(pinned)[0], 'padding'), undefined);
  assert.match(pinned, /if\(this\.apps\.length>0\)\{\s*Flex\([\s\S]*this\.launch\(app.id,app.name\)/);
  assert.match(details, /PinnedApplications\(\{.*compact:this\.compact\(\)/);
  for (const title of ['文件传输', '观看模式', '终端', '端口映射', '更多']) {
    assert.ok(details.includes("'" + title + "','',"), title);
  }
  assert.doesNotMatch(devices + page('DeviceWallpapers'), /非实时桌面|普通终端、Codex|默认插画|查看详情，或连接后使用远程工具/);
  assert.match(details, /进入桌面[\s\S]*sys.symbol.arrow_up_right[\s\S]*linearGradient\(.*UiColor.mediaScrim.*\s*\}.width\('100%'\).borderRadius\(UiSpace.radius\).clip\(true\)/);
  const hero = details.slice(details.indexOf('Stack({alignContent:Alignment.BottomStart})'), details.indexOf('this.actionRow('));
  assert.doesNotMatch(hero, /DEVICE_COVER_RATIO|maxWidth/);
  assert.match(hero, /if\(this\.compact\(\)\)\{Image\(.*?\.width\('100%'\)\.height\(compactDeviceCoverHeight\(this\.windowHeight,this\.safeTop,this\.safeBottom\)\)\.objectFit\(ImageFit\.Cover\)\}else\{Image\(.*?\.width\('100%'\)\.aspectRatio\(1\.7\)\.objectFit\(ImageFit\.Cover\)/);
  assert.match(hero, /id\('connectDevice_'\+card\.key\)[\s\S]*\.width\('100%'\)\.height\('auto'\)\.padding\(0\)/);
  assert.match(page('DeviceWallpapers'), /上次设备壁纸.*设备壁纸加载中/);
  assert.match(devices, /此设备未报告可用的远程开机能力/);
});

test('control status and both actions share one centered row, without changing confirmation gates', () => {
  const strip = page('Devices').split('private detailControlStatus(key:string){')[1].split('private controllable(')[0];
  const rows = componentChains(strip).filter(c => c.name === 'Row');
  assert.equal(rows.length, 2);
  assert.ok(rows[0].start < strip.indexOf('Column({space:2})') && rows[0].end > rows[1].end);
  assert.ok(strip.indexOf('deviceControlStatus') < rows[1].start);
  for (const row of rows) {
    assert.ok(strip.slice(row.start).startsWith('Row({space:8})'));
    assert.equal(attribute(row, 'alignItems'), 'VerticalAlign.Center');
  }
  assert.match(strip, /Text\('被控中 控制端'\).*UiFont.caption.*UiColor.secondary/);
  assert.match(strip, /Text\(this.selected\(\)\?\.controllerNames.*UiColor.text\)\s*\.maxLines\(1\).textOverflow\(\{overflow:TextOverflow.Ellipsis\}\)/);
  assert.match(strip, /id\('deviceControlStatus'\).layoutWeight\(1\).alignItems\(HorizontalAlign.Start\)/);
  assert.match(strip, /if\(this.takeoverTarget\(key\)\|\|this.controlDisconnectTarget\(key\)\)\{\s*Row/);
  const actions = strip.slice(rows[1].start, rows[1].end);
  const buttons = componentChains(actions).filter(c => c.name === 'Button');
  assert.equal(buttons.length, 2);
  assert.deepEqual(buttons.map(b => [attribute(b, 'id'), attribute(b, 'fontColor'), attribute(b, 'backgroundColor')]), [
    ["'takeoverDeviceControl'", 'UiColor.primary', 'UiColor.primarySoft'],
    ["'disconnectDeviceControl'", 'UiColor.error', 'UiColor.errorSoft']
  ]);
  const { UiFont, UiSpace } = run(palette + '\n({UiFont, UiSpace})');
  assert.deepEqual([UiFont.caption, UiSpace.gapSm], [13, 8]);
  for (const button of buttons) {
    assert.equal(attribute(button, 'height'), '44');
    assert.equal(attribute(button, 'padding'), '{left:UiSpace.gapSm,right:UiSpace.gapSm}');
    assert.equal(attribute(button, 'fontSize'), 'UiFont.caption');
    for (const style of ['borderRadius','borderWidth','border','stateStyles','scale','constraintSize']) {
      assert.equal(attribute(button, style), undefined, style);
    }
  }
  assert.match(actions, /takeoverDeviceControl[\s\S]*this.requestTakeover\(card\)/);
  assert.match(actions, /disconnectDeviceControl[\s\S]*UiColor.error\).backgroundColor\(UiColor.errorSoft\)[\s\S]*!session.isClosing[\s\S]*this.requestControlDisconnect\(key\)/);
});

function contrastRatio(foreground, background) {
  function luminance(hex) {
    assert.match(hex, /^#[0-9a-f]{6}$/);
    const [r, g, b] = hex.slice(1).match(/../g).map(pair => {
      const v = parseInt(pair, 16) / 255;
      return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }
  const ink = luminance(foreground), fill = luminance(background);
  return (Math.max(ink, fill) + 0.05) / (Math.min(ink, fill) + 0.05);
}

test('takeover and disconnect labels keep at least 4.5:1 contrast on their soft backgrounds', () => {
  for (const theme of ['base', 'dark']) {
    const values = colors(theme);
    for (const key of ['primary', 'error']) {
      const ratio = contrastRatio(values[UiColor[key]], values[UiColor[key + 'Soft']]);
      assert.ok(ratio >= 4.5, theme + ' ' + key + ' ' + ratio);
    }
  }
});

test('settings and operations remove static duplicates while preserving warnings, live state and file data', () => {
  const settings = page('AppSettings'), ops = page('RemoteOperationsPanel'), form = page('Assistance');
  assert.doesNotMatch(settings, /管理虚拟按键布局|遇阻时复制最小连接记录用于反馈|与鸿蒙系统的浅色、深色模式同步|白色标题栏和菜单|深色标题栏和菜单|优先兼容性|选择检查来源后点/);
  assert.match(settings, /不支持时自动回退 H\.264[\s\S]*填错会导致连接被拒绝[\s\S]*直连失败会自动回退到镜像/);
  assert.doesNotMatch(ops, /等比缩放及实际画面|指针速度与虚拟按键|浏览、上传与下载|手动发送或接收文字|锁屏与电源|已添加的电脑应用|支持点击、拖动和滚动/);
  assert.match(ops, /this\.thumbnailHint[\s\S]*需要在电脑端解锁[\s\S]*将中断会话/);
  assert.doesNotMatch(form, /输入对方提供的设备 ID 和临时验证码/);
  assert.match(form, /验证码仅用于本次连接，不会保存。请只协助你认识且已同意的人。/);
  const files = page('SharedFileTransfer');
  assert.match(files, /已选择：.*this.choiceName.*发送到：.*this.choiceDirectory/);
  assert.equal((files.match(/\.height\(114\)/g) || []).length, 2);
});

test('menu typography and shape tokens cover standard sizes and only the group clips about rows', () => {
  const { UiSpace, UiFont } = run(palette + '\n({UiSpace, UiFont})');
  for (const name of ['radius', 'chipRadius', 'controlRadius', 'buttonRadius', 'sheetRadius', 'keyRadius', 'page', 'gap']) {
    assert.ok(UiSpace[name] > 0, name);
  }
  for (const name of ['title', 'titleSm', 'section', 'heading', 'body', 'item', 'bodySm', 'caption', 'captionSm', 'label']) {
    assert.ok(UiFont[name] > 0, name);
  }
  for (const name of ['RemoteKeyboardDock', 'Devices', 'AppSettings', 'VirtualPlanPage', 'AdvancedPanel',
    'RemoteOperationsPanel', 'PortMapping', 'TransferHistory', 'Assistance', 'PcShare',
    'RemoteTerminalPanel', 'SharedFileTransfer', 'RemoteDesktop', 'TerminalHub', 'PcTransferSettings', 'UiFoundation']) {
    const source = page(name);
    assert.match(source, /UiSpace\./, name);
    assert.match(source, /UiFont\./, name);
    // The directional preview draws its own 8–9 fp overlays. The dock uses a 5 vp page indicator.
    assert.doesNotMatch(source, /\.fontSize\(\s*\d{2,}\s*\)|\.borderRadius\(\s*(?:[6-9]|\d{2,})\s*\)/, name);
  }
  const settings = page('AppSettings');
  const about = settings.slice(settings.indexOf('  aboutRow('), settings.indexOf('  build()'));
  assert.doesNotMatch(about, /\.border(?:Radius)?\(/);
  assert.match(about, /\.backgroundColor\(Color\.Transparent\)/);
  assert.equal(settings.match(/\.borderRadius\(UiSpace\.radius\)\.clip\(true\)/g)?.length, 2);
  assert.match(settings, /Divider\(\)\.color\(UiColor\.divider\)\.margin\(/);
});

test('About and Check for updates both offer an accessible Qingqi store link', () => {
  const settings = page('AppSettings');
  const row = settings.slice(settings.indexOf('  aboutRow('), settings.indexOf('  build()'));
  assert.match(row, /\.accessibilityText\(title\)\.onClick\(action\)/);
  const links = settings.slice(settings.indexOf("Text('项目链接')")).split(/\r?\n/).map(line => line.trim());
  const store = links.findIndex(line => line.includes("'aboutQingqiStore'"));
  assert.match(links[store - 2], /'aboutStore'.*this\.openExternalUrl\(STORE_DETAIL_URL\)/);
  assert.equal(links[store - 1], 'Divider().color(UiColor.divider).margin({left:UiSpace.panel,right:UiSpace.panel})');
  assert.equal(links[store], "this.aboutRow('轻启商店',$r('sys.symbol.arrow_up_right'),'aboutQingqiStore',()=>{this.openQingqiStore();})");

  const update = settings.split("}else if(this.page==='update'){")[1].split('\n        }else{')[0];
  const controls = componentChains(update);
  const check = controls.find(c => attribute(c, 'id') === "'settingsCheckUpdate'");
  const button = controls.find(c => attribute(c, 'id') === "'settingsOpenQingqiStore'");
  assert.ok(button && update.startsWith("Button('在轻启商店查看更新')", button.start));
  assert.equal(attribute(button, 'accessibilityText'), "'在轻启商店查看更新'");
  assert.equal(attribute(button, 'onClick'), '()=>{this.openQingqiStore();}');
  // The store must also be reachable before checking GitHub and when both channels fail.
  const between = update.slice(check.end + 1, button.start);
  assert.equal(between.split('{').length, between.split('}').length);
  assert.ok(update.includes("this.channelChip('GitHub 直连',0);this.channelChip('GitHub 镜像',1)"));
  assert.match(update, /'settingsOpenStore'.*this\.openExternalUrl\(STORE_DETAIL_URL\)/);
});

test('Qingqi opens app 511 first, falls back to its web page and only reports a double failure', async () => {
  const settings = page('AppSettings');
  const method = settings.slice(settings.indexOf('  private async openQingqiStore('), settings.indexOf('  private async runCheckUpdate('));
  const controller = run('new class {\n' + method + '\n}()');
  const app = 'qingqi-installer://app/511?preview=0', web = 'https://quietstart.store/app/511';
  const options = { appLinkingOnly: false, hideFailureTipDialog: true };
  const messages = [];
  const prompt = { showToast: ({ message }) => messages.push(message) };
  async function launch(open) {
    const calls = [];
    const host = { openLink(uri, opts) {
      calls.push([uri, { ...opts }]);
      return open(uri);
    } };
    controller.getUIContext = () => ({ getHostContext: () => host, getPromptAction: () => prompt });
    await controller.openQingqiStore();
    return calls;
  }
  assert.deepEqual(await launch(async () => {}), [[app, options]]);
  const attempts = [[app, options], [web, options]];
  assert.deepEqual(await launch(uri => uri === app ? Promise.reject({ code: 16000019 }) : Promise.resolve()), attempts);
  assert.deepEqual(await launch(uri => {
    if (uri === app) throw new Error('launch failed');
    return Promise.resolve();
  }), attempts);
  assert.deepEqual(messages, []);
  const unavailable = () => Promise.reject({ code: 16000001 });
  assert.deepEqual(await launch(unavailable), attempts);
  assert.deepEqual(messages, ['无法打开轻启商店或网页，请稍后重试']);
  prompt.showToast = () => { throw new Error('page closed'); };
  await assert.doesNotReject(launch(unavailable));
});

test('update checks still fall back between GitHub direct and mirror in either order', async () => {
  const requests = [];
  const manifest = { versionName: '1.2.3', versionCode: 123, notes: '',
    hap: 'https://github.com/real-LEONEAST/UUHarmony/releases/download/v1.2.3/app.hap' };
  const http = { RequestMethod: {}, HttpDataType: {}, createHttp: () => ({
    async request(url) {
      requests.push(url);
      return requests.length === 1 ? { responseCode: 503 } : { responseCode: 200, result: JSON.stringify(manifest) };
    },
    destroy() {}
  }) };
  const bundleManager = { BundleFlag: {}, getBundleInfoForSelf: async () => ({ versionName: '1.2.2', versionCode: 122 }) };
  const check = run(page('AppUpdateClient').replace(/^import .*$/gm, '') + '\ncheckUpdate', { http, bundleManager });
  const direct = 'https://raw.githubusercontent.com/real-LEONEAST/UUHarmony/main/version.json';
  const mirror = 'https://cdn.jsdelivr.net/gh/real-LEONEAST/UUHarmony@main/version.json';
  for (const channel of ['direct', 'mirror']) {
    requests.length = 0;
    const result = await check(channel);
    assert.deepEqual(requests, channel === 'direct' ? [direct, mirror] : [mirror, direct]);
    assert.ok(result.ok && result.hasUpdate);
    assert.equal(result.hap, manifest.hap);
    assert.equal(result.store, 'https://www.sydxky.cn/detail.php?id=1341');
  }
});

test('accessible controls describe their action while decorative glyphs stay silent', () => {
  for (const name of ['AppSettings', 'PcTransferSettings', 'PortMapping', 'Devices', 'TransferHistory',
    'TerminalHub', 'VirtualPlanPage', 'PcShare', 'Assistance', 'UiFoundation']) {
    const view = views.find(v => path.basename(v.file) === name + '.ets');
    for (const c of view.components) {
      if (['Button', 'Toggle', 'Checkbox', 'TextInput', 'Search'].includes(c.name)) {
        assert.ok(attribute(c, 'accessibilityText'), at(view, c));
      }
      if (['SymbolGlyph', 'Image'].includes(c.name)) {
        assert.ok(attribute(c, 'accessibilityText') || attribute(c, 'accessibilityLevel') === "'no'", at(view, c));
      }
    }
  }
  for (const view of views) {
    const icons = view.components.filter(c => c.name === 'Image' || c.name === 'SymbolGlyph');
    for (const icon of icons) {
      assert.ok(attribute(icon, 'accessibilityText') || attribute(icon, 'accessibilityLevel') === "'no'", at(view, icon));
    }
    for (const button of view.components.filter(c => c.name === 'Button')) {
      if (icons.some(icon => icon.start > button.start && icon.end < button.end)) {
        assert.ok(attribute(button, 'accessibilityText'), at(view, button));
      }
    }
  }
  assert.match(page('TransferHistory'), /accessibilityText\('清除传输记录，' \+ item\.name\)/);
  assert.match(page('PortMapping'), /accessibilityText\('删除映射，'\+mappingEndpoint\(rule\)\)/);
  assert.match(page('Devices'), /accessibilityText\(this\.controlDisconnecting\?'正在断开控制':'断开该设备的全部控制'\)/);
  assert.match(page('PcTransferSettings'), /accessibilityText\('选择' \+ title\)/);
  assert.match(page('TerminalHub'), /accessibilityText\('打开 Codex 终端'\)/);
});

test('system symbols replace legacy checks and arrows outside highlight-only option rows', () => {
  for (const { source, file } of views) assert.doesNotMatch(source, /[√✓✔]|app\.media\.device_chevron/, file);
  for (const name of ['Devices', 'AppSettings']) {
    assert.match(page(name), /sys\.symbol\.chevron_right/);
    assert.match(page(name), /sys\.symbol\.arrow_up_right/);
  }
  assert.match(page('VirtualPlanPage'), /sys\.symbol\.checkmark/);
  const option = foundation.slice(foundation.indexOf('struct UiOptionRow'), foundation.indexOf('struct UiSegmentControl'));
  assert.doesNotMatch(option, /\b(?:Radio|SymbolGlyph|Circle|Image)\(/);
  assert.match(option, /this.selected \? UiColor.onPrimary/);
  assert.match(option, /this.selected \? UiColor.primary : UiColor.neutralSoft/);
});

test('portrait library tabs blur only the capsule and leave hits to the 44 vp buttons', () => {
  const tabs = page('LibraryTabs');
  const { UiSpace, UiFont } = run(palette + '\n({UiSpace, UiFont})');
  const capsule = run(tabs.slice(tabs.indexOf('class Capsule'), tabs.indexOf('@Component')) + '\nCapsule');
  assert.deepEqual([capsule.height, capsule.button, capsule.inset], [52, 44, 4]);
  assert.equal(capsule.button + 2 * capsule.inset, capsule.height);
  assert.deepEqual([UiSpace.page, UiSpace.page - UiSpace.pageInset, UiSpace.gapSm, UiFont.bodySm], [24, 6, 8, 14]);
  assert.match(tabs, /layoutWeight\(1\)\s*\.height\(this.floating\?Capsule.button:52\).*fontSize\(this.floating\?UiFont.bodySm:UiFont.item\)/);
  assert.match(tabs, /UiColor.primarySoft:Color.Transparent\)\.borderRadius\(this.floating\?Capsule.button\/2:UiSpace.buttonRadius\)/);
  assert.match(tabs, /UiColor.primary:UiColor.secondary/);
  assert.match(tabs, /Row\(\{space:this.floating\?Capsule.inset:UiSpace.gapSm\}\)[\s\S]*\.padding\(this.floating\?Capsule.inset:0\)/);
  assert.deepEqual([...tabs.matchAll(/this\.tab\('([^']+)'/g)].map(m => m[1]), ['我的设备', '远程协助', '我的']);
  const components = componentChains(tabs);
  const blurred = components.filter(c => attribute(c, 'backdropBlur') !== undefined);
  assert.equal(blurred.length, 1);
  const [glass] = blurred;
  assert.equal(glass.name, 'Stack');
  assert.equal(attribute(glass, 'height'), 'Capsule.height');
  assert.equal(attribute(glass, 'borderRadius'), 'Capsule.height/2');
  assert.equal(attribute(glass, 'backgroundColor'), 'UiColor.floatingTabBg');
  assert.equal(attribute(glass, 'backdropBlur'), '24');
  assert.equal(attribute(glass, 'shadow'), '{radius:8,offsetY:2,color:UiColor.tabShadow}');
  assert.equal(attribute(glass, 'hitTestBehavior'), 'HitTestMode.None');
  const root = components.find(c => attribute(c, 'id') === "'libraryTabs'");
  assert.equal(attribute(root, 'hitTestBehavior'), 'this.floating&&!this.vertical?HitTestMode.None:HitTestMode.Default');
  const row = components.find(c => c.name === 'Row' && attribute(c, 'padding') === 'this.floating?Capsule.inset:0');
  assert.equal(attribute(row, 'hitTestBehavior'), 'this.floating?HitTestMode.None:HitTestMode.Default');
  const button = components.find(c => c.name === 'Button' && attribute(c, 'layoutWeight') === '1');
  assert.equal(attribute(button, 'hitTestBehavior'), 'HitTestMode.Default');
  assert.equal(attribute(button, 'fontColor'), 'this.selected===value?UiColor.primary:UiColor.secondary');
  assert.equal(attribute(button, 'enabled'), "value!=='assistance'||this.assistanceAvailable");
  assert.equal(attribute(button, 'onClick'), '()=>this.onSelect(value)');
  const shield = components.find(c => attribute(c, 'hitTestBehavior') === 'HitTestMode.Block');
  assert.equal(shield.name, 'Row');
  assert.equal(attribute(shield, 'height'), 'Capsule.button');
  assert.equal(attribute(shield, 'layoutWeight'), '1');
  assert.match(tabs.slice(0, shield.start), /if\(this\.floating&&value==='assistance'&&!this\.assistanceAvailable\)\{\s*(?:\/\/[^\n]*\s*)?$/);
  assert.match(tabs, /\.border\(\{width:1,color:UiColor.divider\}\)\.hitTestBehavior\(HitTestMode.None\)/);
  assert.equal(colors('base')[UiColor.tabShadow], '#14000000');
  assert.equal(colors('dark')[UiColor.tabShadow], '#33000000');
  assert.equal(tabs.match(/accessibilityText\(label\)\.accessibilitySelected\(this.selected===value\)/g)?.length, 2);
});

test('translucent tabs retain 4.5:1 label contrast without blur over the worst backdrop', () => {
  assert.equal(UiColor.floatingTabBg, 'ui_floating_tab_bg');
  for (const [theme, backdrop] of [['base', 0], ['dark', 255]]) {
    const values = colors(theme), fill = values[UiColor.floatingTabBg];
    assert.match(fill, /^#[0-9a-f]{8}$/);
    const [alpha, ...rgb] = fill.slice(1).match(/../g).map(pair => parseInt(pair, 16));
    assert.ok(alpha > 0 && alpha < 255);
    const composite = '#' + rgb.map(channel => Math.round((channel * alpha + backdrop * (255 - alpha)) / 255)
      .toString(16).padStart(2, '0')).join('');
    const ratio = contrastRatio(values[UiColor.secondary], composite);
    assert.ok(ratio >= 4.5, theme + ' ' + ratio);
    assert.ok(contrastRatio(values[UiColor.primary], values[UiColor.primarySoft]) >= 4.5, theme);
  }
});

test('only mobile portrait overlays the full-height content below the fixed page chrome', () => {
  const tabs = page('LibraryTabs'), devices = page('Devices'), assistance = page('Assistance');
  for (const [source, content, nav] of [[devices, 'this.devicePanels()', 'this.navigation()'],
    [assistance, 'this.assistanceForm()', "LibraryTabs({selected:'assistance',floating:true"]]) {
    assert.match(source, /floatingTabs\(\):boolean\{return !pcHost\.supported&&this\.windowWidth<=this\.windowHeight;/);
    const body = source.split('  build() {')[1];
    const overlay = componentChains(body).find(c => c.name === 'Stack');
    assert.match(body.slice(0, overlay.start), /if\(this\.floatingTabs\(\)\)\{\s*$/);
    assert.equal(attribute(overlay, 'layoutWeight'), '1');
    assert.equal(attribute(overlay, 'width'), "'100%'");
    const stack = body.slice(overlay.start, overlay.end + 1);
    assert.match(stack, /^Stack\(\{alignContent:Alignment\.Bottom\}\)/);
    assert.ok(stack.includes("Column(){" + content + "}.width('100%').height('100%')"));
    assert.ok(stack.indexOf(nav) > stack.indexOf(content));
    assert.ok(body.slice(overlay.end + 1).trimStart().startsWith('}else{'));
    assert.match(body.slice(0, overlay.start), /MainWindowTitle\(\{ chrome: this\.chrome \}\)/);
    assert.match(body, /Row\(\{space:pcHost\.supported\?PcNavigationLayout\.gap:\(this\.sideNavigation\(\)\?8:(24|20)\)\}\)\s*\{\s*if\(!pcHost\.supported&&this\.sideNavigation\(\)\)/);
  }
  assert.match(devices, /Row\(\)\{this\.navigation\(\)\}\.width\('100%'\)\.padding\(\{left:UiSpace\.page-UiSpace\.pageInset,right:UiSpace\.page-UiSpace\.pageInset\}\)\s*\.hitTestBehavior\(HitTestMode\.None\)/);
  assert.match(devices, /LibraryTabs\(\{vertical:this\.sideNavigation\(\),floating:this\.floatingTabs\(\)/);
  assert.match(assistance, /id\('assistanceTitle'\).*\s+if\(this\.floatingTabs\(\)\)\{\s*Stack\(/);
  assert.match(assistance, /LibraryTabs\(\{selected:'assistance',vertical:true/);
  assert.match(tabs, /if\(this\.vertical\)\{\s*Column\(\{space:6\}\)[\s\S]*?\.width\(72\)\.height\('100%'\)\s*\}else if\(!this\.floating\)/);
  assert.match(tabs, /Row\(\)\{this\.horizontalTabs\(\)\}\.width\('100%'\)\.padding\(\{top:UiSpace\.gapSm\}\)/);
});

test('each portrait scroll reserves 52 + 8 vp after its last item and pays safeBottom once', () => {
  const tabs = page('LibraryTabs');
  const scaffold = foundation.slice(foundation.indexOf('export class UiPageScaffold')).split('@Component')[0];
  const model = run(palette + scaffold + tabs.slice(tabs.indexOf('class Capsule'), tabs.indexOf('@Component')) +
    '\n({ UiSpace, UiPageScaffold, libraryScrollBottom })', { Alignment: { Top: 'top' } });
  for (const [name, sections] of [
    ['Devices', [['allDevicesPage', "title:'全部设备'", 0], ['library', "id('refreshDevices')", 0],
      ['details', 'title:card.name', 24], ['moreTools', "title:'更多'", 24], ['account', null, 12]]],
    ['Assistance', [['private assistanceForm', null, 16]]]
  ]) {
    const source = page(name), body = source.split('  build() {')[1];
    const frame = componentChains(body).find(c => c.name === 'Row');
    assert.equal(componentChains(source).filter(c => c.name === 'Scroll').length, sections.length);
    for (const [section, header, extra] of sections) {
      const builder = source.split('  ' + section + '(')[1].split('  @Builder')[0];
      const components = componentChains(builder), scroll = components.find(c => c.name === 'Scroll');
      if (header) assert.ok(builder.slice(0, scroll.start).includes(header), section);
      const content = components.find(c => c.name === 'Column' && c.start > scroll.start && c.end < scroll.end);
      assert.equal(attribute(scroll, 'padding'), undefined, section);
      for (const floating of [true, false]) {
        const context = { ...model, pcHost: { supported: false }, safeTop: 8, safeBottom: 32,
          floatingTabs: () => floating, compact: () => false };
        const outer = run('(' + attribute(frame, 'padding') + ')', context);
        const inner = run('(' + attribute(content, 'padding') + ')', context);
        assert.equal(inner.bottom, extra + (floating ? 52 + 8 : 0), section);
        if (floating) {
          assert.equal(outer.bottom + inner.bottom, 32 + 52 + 8 + extra, section);
          assert.equal(outer.left, name === 'Devices' ? 18 : 24, section);
        }
      }
    }
  }
  const policy = page('WindowPolicy');
  const insets = policy.slice(policy.indexOf('  insets():WindowInsets'), policy.indexOf('  private publishSnapshot'));
  assert.match(insets, /TYPE_NAVIGATION_INDICATOR/);
  assert.match(insets, /result.bottom=Math.max\(result.bottom,this.vp\(area.bottomRect.height\)\+8\)/);
  assert.match(policy, /setOrCreate\('uuSafeBottom',value.insets.bottom\)/);
});

test('adaptive tabs and assistance inputs keep their unique IDs across layouts', () => {
  for (const [name, expected] of [['LibraryTabs', ['libraryTabs']], ['Assistance', ['assistancePartnerId', 'assistanceCode']]]) {
    const source = page(name);
    const ids = [...source.matchAll(/\.id\(\s*(['"])([^'"]+)\1\s*\)/g)].map(m => m[2]);
    assert.equal(new Set(ids).size, ids.length, name);
    for (const id of expected) assert.ok(ids.includes(id), id);
  }
  const assistance = page('Assistance');
  assert.equal(assistance.match(/TextInput\(.*?\.height\(this\.compact\(\)\?44:undefined\)/g)?.length, 2);
  assert.match(assistance, /\.type\(InputType\.Normal\).*\.id\('assistanceCode'\)\.accessibilityText\('临时验证码'\)/);
  const terminal = page('RemoteTerminalPanel');
  assert.match(terminal, /\.id\('terminalStandaloneInput'\)/);
  assert.match(terminal, /requestFocus\('terminalStandaloneInput'\)/);
  assert.doesNotMatch(terminal, /\.key\('terminalStandaloneInput'\)/);
});

test('all devices reserve one centered row for the name, HarmonyOS symbol, label and current badge', () => {
  const row = page('Devices').split('  allDeviceRow(')[1].split('  allDeviceSection(')[0];
  const components = componentChains(row);
  const rows = components.filter(c => c.name === 'Row');
  const [outer, inline] = rows;
  assert.equal(rows.length, 2);
  assert.equal(attribute(outer, 'constraintSize'), '{minHeight:58}');
  assert.equal(attribute(inline, 'alignItems'), 'VerticalAlign.Center');
  assert.equal(attribute(inline, 'layoutWeight'), '1');
  const line = row.slice(inline.start, inline.end);
  assert.match(line, /Text\(card\.name\)[\s\S]*\.textOverflow\(\{overflow:TextOverflow\.Ellipsis\}\)\.flexShrink\(1\)[\s\S]*if\(card\.platformLabel==='HarmonyOS'\)[\s\S]*SymbolGlyph\(\$r\('sys\.symbol\.HarmonyOS'\)\)[\s\S]*Text\(card\.platformLabel\)/);
  assert.match(row.slice(inline.end, outer.end), /if\(card\.current\)[\s\S]*Text\('本机'\)[\s\S]*sys\.symbol\.chevron_right/);
  assert.doesNotMatch(row, /Column\(|\.platformLine\(/);
  for (const text of components.filter(c => c.name === 'Text')) assert.equal(attribute(text, 'maxLines'), '1');
});

test('all devices use system symbols, only confirmed tablets use pad', () => {
  const devices = page('Devices');
  assert.doesNotMatch(devices, /device_mobile|device_display/);
  assert.match(devices, /'手机\/平板','mobile'/);
  const row = devices.slice(devices.indexOf('  allDeviceRow('), devices.indexOf('  allDeviceSection('));
  const expression = row.match(/SymbolGlyph\(([\s\S]+?)\)\s*\.fontSize\('24vp'\)\.fontColor\(\[UiColor.secondary\]\)/)[1];
  const cards = run(read('ets/pages/DeviceListModel.ts') + '\ndeviceCards');
  for (const [fields, expected] of [
    [{platform:1},'computer'], [{platform:4},'computer'], [{platform:2},'phone_1'],
    [{platform:3,name:'tablet'},'phone_1'], [{platform:3,localDeviceType:'tablet'},'pad'],
    [{localMobile:true,localDeviceType:'tablet'},'pad'], [{platform:5},'questionmark_circle'],
  ]) {
    const [card] = cards([{key:'a'.repeat(64),current:false,fields}],false);
    assert.equal(run(expression, { card }), expected);
  }
});

test('leave seals input and the renderer before back, keeps the acknowledged room-clear window', () => {
  const desktop = page('RemoteDesktop'), client = page('SessionClient');
  const leave = desktop.slice(desktop.indexOf('  private leave(source:string='), desktop.indexOf('  private restoreViewModes()'));
  assert.match(leave, /this.exitPending=true;[\s\S]*session.cancel\('user_disconnect',source\)[\s\S]*windowPolicy.applyRemote\(false\);[\s\S]*getRouter\(\).back\(\)/);
  assert.doesNotMatch(leave, /await |setTimeout|\.then\(/);
  assert.equal(desktop.match(/getRouter\(\).back\(/g)?.length, 1);
  assert.match(desktop, /if\(this.exitPending\|\|!surface\)\{return;\}\s*if\(session.isClosing\)\{session.clearPrimarySurface\(surface\)/);
  assert.match(desktop, /if\(session.busy&&!session.isClosing\)\{\s*if\(session.multiMode&&detached.hasPane\(\)\)/);
  assert.match(desktop, /!this.exitPending&&session.sendInput\(events\)/);
  assert.match(desktop, /!this.exitPending&&event!==undefined&&!session.sendTablet/);
  assert.match(desktop, /generation===session.generation&&session.selected===key\)\{deviceLockRequest.finish/);
  const cancel = client.slice(client.indexOf('  cancel(reason:'));
  assert.match(cancel, /if\(this.cleanupTask\)\{return this.cleanupTask;\}[\s\S]*this.closing=true;[\s\S]*this.epoch\+\+;[\s\S]*Promise.resolve\(\).then\(\(\)=>this.performCancel/);
  assert.match(cancel, /if\(this.cleanupTask!==task\)\{return;\}[\s\S]*this.closing=false;/);
  assert.match(cancel, /this.multi\?\.seal\(\);[\s\S]*hardStopVideo\(\)/);
  assert.match(cancel, /peer_release_all[\s\S]*peer_end_media[\s\S]*session_cancel[\s\S]*leaveOwnRoom[\s\S]*if\(acknowledged&&[^}]+setTimeout\(resolve,300\);[\s\S]*if\(!acknowledged&&[\s\S]*sendRust[\s\S]*await this.closeResources\(\)/);
  assert.match(page('MultiVideoClient'), /seal\(\): void \{[\s\S]*this.revision\+\+;[\s\S]*hardStopVideoSlot\(renderer.slot, renderer.generation\)/);
  assert.match(page('MainWindowChrome'), /show\(\): void \{[\s\S]*windowPolicy\.applyRemote\(false, this\.keepRemoteOrientation\)/);
  for (const name of ['Devices','Assistance','TerminalHub']) {
    const target = page(name);
    assert.match(target, /onPageShow\(\):\s*void\s*\{\s*this\.chrome\.show\(\)/);
    assert.match(target, /正在断开连接/);
    assert.match(target, /session.monitorState/);
  }
  const devices = page('Devices');
  const switching = devices.slice(devices.indexOf('  private switchBlocked()'), devices.indexOf('  // Detail tools'));
  const session = {isClosing:true,busy:false}, activations = [];
  const controller = run('new class {\n' + switching + '\n}()', { session, pcHost:{}, pcFileWindows:{},
    client:{viewSlot:()=>({loggedIn:true}),activeSlot:()=>0,activate:slot=>activations.push(slot)} });
  Object.assign(controller, {detailSessionKey:'',resetAccountSelection(){},rebuild(){}});
  assert.equal(controller.switchAccount(1),false);
  session.isClosing=false; session.busy=true;
  assert.equal(controller.switchAccount(1),false);
  session.busy=false;
  assert.equal(controller.switchAccount(1),true);
  assert.deepEqual(activations,[1]);
});

test('terminal chrome, shapes, typography, disabled state and nested panels follow the shared theme', () => {
  const policy = page('WindowPolicy');
  assert.match(policy,/terminalSurfaceOwner!==0\?this.color\(\$r\('app.color.ui_terminal_background'\)\)/);
  assert.match(policy,/terminalSurfaceOwner!==0\?this.color\(\$r\('app.color.ui_terminal_text'\)\)/);
  assert.match(page('DetachedView'), /窗口太小.*UiColor.onMedia.*UiColor.mediaScrim/);
  for (const { file, source } of views) {
    assert.doesNotMatch(source, /\.borderRadius\(\s*(?:[6-9]|1\d|2[0-2])\s*\)|\.fontSize\(\s*\d{2,}\s*\)/, file);
    assert.doesNotMatch(source,/●|›|app\.media\.device_mobile/,file);
  }
  for (const name of ['Devices','VirtualPlanPage']) assert.match(page(name),/UiSegmentControl\(\{/);
  for (const name of ['Devices','RemoteOperationsPanel']) {
    assert.doesNotMatch(page(name),/\.opacity\([^)]*0\.(?:45|5)/);
    assert.match(page(name),/UiOpacity.disabled/);
  }
  assert.equal(run(palette+'\nUiOpacity.disabled'),0.5);
  assert.doesNotMatch(page('RemoteOperationsPanel'),/\.backgroundColor\([^\n)]*UiColor.surface/);
  assert.match(page('TransferHistory'),/\.padding\(UiSpace.panel\)/);
  assert.match(page('SharedFileTransfer'),/left:UiSpace.panel,right:UiSpace.panel,top:this.borrowed\?UiSpace.panel:this.safeTop,bottom:this.borrowed\?UiSpace.panel:this.safeBottom/);
  assert.match(page('PcFileWindow'),/sys.symbol.chevron_right/);
  assert.match(page('AppPicker'),/accessibilityText\(a.name\).accessibilitySelected/);
  assert.match(page('PcFileWindow'),/accessibilityText\(local \? '本机路径' : '远端路径'\)/);
});

test('clipboard and file transfer share semantic cards, action hierarchy and compact status',()=>{
  const clip=page('AdvancedPanel'),files=page('SharedFileTransfer');
  const pc=page('PcFileWindow');
  assert.match(pc,/UiStatusBadge\(/);
  assert.match(pc,/\.color\(UiColor\.primary\)\.backgroundColor\(UiColor\.neutralSoft\)/);
  assert.match(pc,/this\.pane\(true\); this\.pane\(false\)/);
  assert.match(pc,/\.scrollable\(ScrollDirection\.Horizontal\)/);
  for(const source of [clip,files]){
    assert.match(source,/UiStatusBadge\(/);
    assert.match(source,/\.borderRadius\(UiSpace\.radius\)/);
    assert.match(source,/\.constraintSize\(\{maxWidth:\d+\}\)/);
    assert.match(source,/\.fontSize\(UiFont\.item\)/);
    assert.doesNotMatch(source,/\.foregroundColor\(/);
  }
  for(const section of ['同步偏好','快捷操作','诊断摘要','确认接收 Windows 文件']){
    assert.ok(clip.includes(section));
  }
  assert.match(clip,/showClipDetails:boolean=false/);
  assert.match(clip,/if\(this\.showClipDetails\)[\s\S]*\.id\('clipboardDiagnostics'\)/);
  assert.match(clip,/\.id\('confirmVirtualFile'\)[\s\S]*this\.client\.confirmVirtualFile\(/);
  assert.match(clip,/if\(!this\.view\.autoClipboard\)[\s\S]*\.id\('listenClipboard'\)/);
  for(const section of ['传输中','已接收','已发送'])assert.ok(files.includes("this.queue('"+section+"'"));
  assert.match(files,/Progress\(\{value:this\.progress,total:100,type:ProgressType\.Linear\}/);
  assert.match(files,/this\.uploading\?'正在上传':'正在下载'/);
  assert.match(files,/\.id\('filesCancel'\)/);
});

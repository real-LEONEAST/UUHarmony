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
  assert.match(desktop, /onToggleFullscreen:\(\)=>\{windowPolicy\.toggleRemoteWindowSize\(\);this\.dismissRemoteMenu\(\)/);
  assert.match(desktop, /id\('pcFullscreen'\).*onClick\(\(\)=>windowPolicy\.toggleRemoteWindowSize\(\)\)/);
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
  assert.deepEqual(counts, { Scroll: 32, List: 4, UiPageHeader: 15 });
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
  for (const name of ['AppSettings', 'PortMapping', 'TerminalHub', 'Assistance', 'PcShare', 'VirtualPlanPage']) {
    assert.match(page(name), /\.padding\(UiPageScaffold\.padding\(this\.safeTop,\s*this\.safeBottom/, name);
  }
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

test('portrait library tabs keep the 52 vp capsule clear of navigation indicators', () => {
  const tabs = page('LibraryTabs'), devices = page('Devices'), assistance = page('Assistance');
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
  assert.match(tabs, /width\(72\)\.height\('100%'\)/);
  assert.match(tabs, /\.height\(Capsule.height\)\.borderRadius\(Capsule.height\/2\)\s*\.backgroundColor\(UiColor.surface\)\.shadow\(\{radius:8,offsetY:2,color:UiColor.tabShadow\}\)/);
  assert.match(tabs, /\.border\(\{width:1,color:UiColor.divider\}\)\.hitTestBehavior\(HitTestMode.None\)/);
  assert.equal(colors('base')[UiColor.tabShadow], '#14000000');
  assert.equal(colors('dark')[UiColor.tabShadow], '#33000000');
  assert.equal(tabs.match(/accessibilityText\(label\)\.accessibilitySelected\(this.selected===value\)/g)?.length, 2);
  for (const text of [devices, assistance]) {
    assert.match(text, /floatingTabs\(\):boolean\{return !pcHost.supported&&this.windowWidth<=this.windowHeight/);
    assert.match(text, /floating:this.floatingTabs\(\)/);
  }
  assert.match(devices, /left:UiSpace.page-UiSpace.pageInset,right:UiSpace.page-UiSpace.pageInset/);
  assert.match(devices, /space:this.floatingTabs\(\)\?UiSpace.gapSm:UiSpace.gap/);
  assert.match(devices, /bottom:this.floatingTabs\(\)\?this.safeBottom:/);
  assert.match(assistance, /LibraryTabs\(\{selected:'assistance',floating:this.floatingTabs\(\),onSelect:.*\s*\.width\('100%'\)\.margin\(\{top:this.floatingTabs\(\)\?UiSpace.gapSm:0\}\)/);
  assert.match(assistance, /this.compact\(\)\?UiSpace.compactPage:UiSpace.page,.*this.floatingTabs\(\)\?0:/);
  const policy = page('WindowPolicy');
  const insets = policy.slice(policy.indexOf('  insets():WindowInsets'), policy.indexOf('  private publishSnapshot'));
  assert.match(insets, /TYPE_NAVIGATION_INDICATOR/);
  assert.match(insets, /result.bottom=Math.max\(result.bottom,this.vp\(area.bottomRect.height\)\+8\)/);
  assert.match(policy, /setOrCreate\('uuSafeBottom',value.insets.bottom\)/);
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
  const leave = desktop.slice(desktop.indexOf('  private leave():void'), desktop.indexOf('  private restoreViewModes()'));
  assert.match(leave, /this.exitPending=true;[\s\S]*session.cancel\('user_disconnect'\)[\s\S]*windowPolicy.applyRemote\(false\);[\s\S]*getRouter\(\).back\(\)/);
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
  for (const name of ['Devices','Assistance','TerminalHub']) {
    const target = page(name);
    assert.match(target, /onPageShow\(\):\s*void\s*\{[\s\S]*?windowPolicy.applyRemote\(false\)/);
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

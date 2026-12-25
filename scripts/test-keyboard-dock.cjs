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

const modelCode = arkCode('KeyboardShortcutModel.ts');
const preferenceCode = arkCode('RemotePreferences.ets');
const code = stripTypeScriptTypes(modelCode + '\n' + preferenceCode + `
  ({ DEFAULT_KEYBOARD_SHORTCUTS, MODIFIER_NAMES, SHORTCUT_KEY_CHOICES, KeyboardShortcut,
     formatShortcutLabel, shortcutKeyLabelByCode, parseCustomShortcuts, serializeCustomShortcuts,
     paginateShortcuts, deleteDraftBackward, clampDockOffset, RemotePreferences });
`);

function createStore() {
  const map = new Map();
  return {
    map,
    getSync: (key, fallback) => map.has(key) ? map.get(key) : fallback,
    putSync: (key, value) => { map.set(key, value); },
    deleteSync: (key) => { map.delete(key); },
    getAllSync: () => Object.fromEntries(map),
    async flush() {},
  };
}

function load(store) {
  const context = {
    preferences: { getPreferencesSync: () => store },
    JSON, Math, Number, Array, String, Object, Promise, console,
  };
  return vm.runInNewContext(code, context);
}

const store = createStore();
const {
  DEFAULT_KEYBOARD_SHORTCUTS, MODIFIER_NAMES, SHORTCUT_KEY_CHOICES, KeyboardShortcut,
  formatShortcutLabel, shortcutKeyLabelByCode, parseCustomShortcuts, serializeCustomShortcuts,
  paginateShortcuts, deleteDraftBackward, clampDockOffset, RemotePreferences,
} = load(store);

const CJK = /[\u4e00-\u9fff]/;
// vm context objects have a different prototype chain, so compare by value.
const same = (actual, expected) => assert.equal(JSON.stringify(actual), JSON.stringify(expected));

test('default keyboard shortcuts are pure key names', () => {
  assert.ok(DEFAULT_KEYBOARD_SHORTCUTS.length >= 7);
  for (const item of DEFAULT_KEYBOARD_SHORTCUTS) {
    assert.equal(CJK.test(item.label), false, 'label must not contain Chinese: ' + item.label);
    assert.equal(CJK.test(item.id), false);
    assert.ok(item.modifiers.length > 0);
    assert.ok(Number.isFinite(item.code));
    assert.equal(item.custom, false);
  }
});

test('Alt+Space is a default shortcut and stays a pure key name', () => {
  const altSpace = DEFAULT_KEYBOARD_SHORTCUTS.find(item => item.id === 'default_alt_space');
  assert.ok(altSpace, 'missing default_alt_space');
  assert.equal(altSpace.label, 'Alt+Space');
  same(altSpace.modifiers, [164]);
  assert.equal(altSpace.code, 32);
  assert.equal(altSpace.custom, false);
});

test('shortcutKeyLabelByCode covers the computer matrix with key names only', () => {
  assert.equal(shortcutKeyLabelByCode(32), 'Space');
  assert.equal(shortcutKeyLabelByCode(13), 'Enter');
  assert.equal(shortcutKeyLabelByCode(8), 'Backspace');
  assert.equal(shortcutKeyLabelByCode(93), 'Menu');
  assert.equal(shortcutKeyLabelByCode(38), 'Up');
  assert.equal(shortcutKeyLabelByCode(189), '-');
  assert.equal(formatShortcutLabel([164], shortcutKeyLabelByCode(32)), 'Alt+Space');
  const matrixCodes = [8, 9, 13, 19, 20, 27, 32, 33, 34, 35, 36, 37, 38, 39, 40, 44, 45, 46,
    93, 96, 97, 105, 106, 107, 109, 110, 111, 112, 123, 144, 145, 186, 187, 188, 189, 190,
    191, 192, 219, 220, 221, 222];
  for (const matrixCode of matrixCodes) {
    const label = shortcutKeyLabelByCode(matrixCode);
    assert.equal(CJK.test(label), false, 'label must not contain Chinese: ' + matrixCode + ' -> ' + label);
    assert.ok(label.length > 0);
  }
});

test('modifier names and key catalog are key-name only', () => {
  assert.equal(MODIFIER_NAMES[162], 'Ctrl');
  assert.equal(MODIFIER_NAMES[160], 'Shift');
  assert.equal(MODIFIER_NAMES[164], 'Alt');
  assert.equal(MODIFIER_NAMES[91], 'Win');
  assert.ok(SHORTCUT_KEY_CHOICES.length >= 60);
  for (const choice of SHORTCUT_KEY_CHOICES) {
    assert.equal(CJK.test(choice.label), false);
    assert.ok(Number.isFinite(choice.code));
  }
});

test('formatShortcutLabel keeps Ctrl > Shift > Alt > Win order', () => {
  assert.equal(formatShortcutLabel([162], 'A'), 'Ctrl+A');
  assert.equal(formatShortcutLabel([91, 162, 160, 164], 'Esc'), 'Ctrl+Shift+Alt+Win+Esc');
  assert.equal(formatShortcutLabel([164, 160], 'Tab'), 'Shift+Alt+Tab');
  assert.equal(formatShortcutLabel([], 'F5'), 'F5');
  assert.equal(formatShortcutLabel([162, 162], 'C'), 'Ctrl+C');
});

test('custom shortcuts are unlimited and round-trip through serialization', () => {
  const items = [];
  for (let index = 0; index < 30; index += 1) {
    const code = 65 + (index % 26);
    const id = 'custom_' + code + '_' + index;
    items.push(new KeyboardShortcut(id, formatShortcutLabel([162], String.fromCharCode(code)), [162], code, true));
  }
  const json = serializeCustomShortcuts(items);
  const parsed = parseCustomShortcuts(json);
  assert.equal(parsed.length, 30);
  assert.equal(parsed[29].label, items[29].label);
  assert.equal(parsed[29].code, items[29].code);
  same(parsed[0].modifiers, [162]);
  assert.equal(parsed[0].custom, true);

  const removed = items.filter(item => item.id !== items[4].id);
  const reparsed = parseCustomShortcuts(serializeCustomShortcuts(removed));
  assert.equal(reparsed.length, 29);
  assert.equal(reparsed.some(item => item.id === items[4].id), false);
});

test('parseCustomShortcuts tolerates invalid JSON and missing fields', () => {
  same(parseCustomShortcuts(''), []);
  same(parseCustomShortcuts('not-json'), []);
  same(parseCustomShortcuts('{"a":1}'), []);
  same(parseCustomShortcuts('[{"label":"Ctrl+A"}]'), []);
  const mixed = parseCustomShortcuts(JSON.stringify([
    { label: 'Ctrl+B', modifiers: [162], code: 66 },
    { label: 'broken', modifiers: 'x', code: 67 },
    { modifiers: [162], code: 68 },
    { label: 'Alt+Tab', modifiers: [164, 'x', 164], code: 9, custom: true },
  ]));
  assert.equal(mixed.length, 2);
  assert.equal(mixed[1].label, 'Alt+Tab');
  same(mixed[1].modifiers, [164]);
});

test('deleteDraftBackward removes selections and whole emoji code points', () => {
  same(deleteDraftBackward('abc', 3, 3), { text: 'ab', cursor: 2 });
  same(deleteDraftBackward('abcd', 2, 2), { text: 'acd', cursor: 1 });
  same(deleteDraftBackward('abcd', 1, 3), { text: 'ad', cursor: 1 });
  same(deleteDraftBackward('abcd', 3, 1), { text: 'ad', cursor: 1 });
  same(deleteDraftBackward('', 0, 0), { text: '', cursor: 0 });
  same(deleteDraftBackward('abc', 0, 0), { text: 'abc', cursor: 0 });
  same(deleteDraftBackward('abc', -5, -5), { text: 'abc', cursor: 0 });
  same(deleteDraftBackward('abc', 99, 99), { text: 'ab', cursor: 2 });

  const emoji = deleteDraftBackward('😀', 2, 2);
  assert.equal(emoji.text, '');
  assert.equal(emoji.cursor, 0);
  assert.equal(/[\uD800-\uDBFF]/.test(emoji.text), false);
  assert.equal(/[\uDC00-\uDFFF]/.test(emoji.text), false);

  const mixed = deleteDraftBackward('a😀b', 3, 3);
  assert.equal(mixed.text, 'ab');
  assert.equal(mixed.cursor, 1);

  const emojiSelection = deleteDraftBackward('x😀y', 1, 3);
  assert.equal(emojiSelection.text, 'xy');
  assert.equal(emojiSelection.cursor, 1);
});

test('clampDockOffset clips every edge into the viewport', () => {
  same(clampDockOffset(-40, -20, 500, 400, 200, 100), { x: 0, y: 0 });
  same(clampDockOffset(1000, 1000, 500, 400, 200, 100), { x: 300, y: 300 });
  same(clampDockOffset(120, 80, 500, 400, 200, 100), { x: 120, y: 80 });
  same(clampDockOffset(10, 10, 150, 80, 200, 100), { x: 0, y: 0 });
  same(clampDockOffset(NaN, 60, 500, 400, 200, 100), { x: 0, y: 60 });
});

test('RemotePreferences persists custom shortcuts and dock offsets', async () => {
  const prefs = new RemotePreferences({});
  const shortcuts = serializeCustomShortcuts([
    new KeyboardShortcut('custom_ctrl_shift_esc', 'Ctrl+Shift+Esc', [162, 160], 27, true),
  ]);
  assert.equal(await prefs.saveCustomShortcuts(shortcuts), true);
  assert.equal(prefs.loadCustomShortcuts(), shortcuts);

  assert.equal(await prefs.saveKeyboardDockOffset(-12.5, 240), true);
  const offset = prefs.loadKeyboardDockOffset();
  assert.equal(offset.x, -12.5);
  assert.equal(offset.y, 240);

  assert.equal(store.map.get('customShortcuts'), shortcuts);
  assert.equal(store.map.get('keyboardDockX'), -12.5);
  assert.equal(store.map.get('keyboardDockY'), 240);

  const fresh = load(createStore());
  const missing = new fresh.RemotePreferences({});
  assert.equal(missing.loadCustomShortcuts(), '');
  same(missing.loadKeyboardDockOffset(), { x: 0, y: 0 });
});

test('RemotePreferences serializes shortcut writes through its queue', async () => {
  const prefs = new RemotePreferences({});
  const first = serializeCustomShortcuts([new KeyboardShortcut('a', 'Ctrl+A', [162], 65, true)]);
  const second = serializeCustomShortcuts([new KeyboardShortcut('b', 'Ctrl+B', [162], 66, true)]);
  const [a, b] = await Promise.all([prefs.saveCustomShortcuts(first), prefs.saveCustomShortcuts(second)]);
  assert.equal(a, true);
  assert.equal(b, true);
  assert.equal(prefs.loadCustomShortcuts(), second);
});

const pcSource = name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pc', name), 'utf8');

test('PC keyboard entry resets expansion on each open without losing the local draft', () => {
  const desktop = source('RemoteDesktop.ets');
  const method = desktop.slice(desktop.indexOf('  private openKeyboard('), desktop.indexOf('  private closeKeyboard('));
  const pcHost = { supported: true };
  const viewer = vm.runInNewContext(stripTypeScriptTypes(`new class { ${method} }`), { pcHost, TrackpadEnd: {} });
  Object.assign(viewer, { inputAvailable: () => true, safeReset() {}, syncInputGate() {}, keyboardDraft: '待发送' });
  for (const entry of ['virtual', 'batch', 'virtual', undefined]) {
    Object.assign(viewer, { keyboard: false, batchKeyboard: false, toolsOpen: true });
    viewer.openKeyboard(entry);
    assert.equal(viewer.keyboard, true);
    assert.equal(viewer.toolsOpen, false);
    assert.equal(viewer.batchKeyboard, true);
    assert.equal(viewer.keyboardCollapsed, entry !== 'virtual');
    assert.equal(viewer.keyboardDraft, '待发送');
  }
  pcHost.supported = false;
  Object.assign(viewer, { keyboardCollapsed: false, batchKeyboard: false });
  viewer.openKeyboard();
  assert.equal(viewer.batchKeyboard, false);
  assert.equal(viewer.keyboardCollapsed, false);
  assert.ok(desktop.includes('initialCollapsed:pcHost.supported&&this.keyboardCollapsed'));
  assert.ok(desktop.includes('this.keyboardCollapsed?480:this.fullPc?840:540'));
});

test('the detached keyboard window is titled and defaults compact', () => {
  const windows = pcSource('PcKeyboardWindows.ets');
  assert.ok(windows.includes("title: '整段发送输入框'"));
  assert.ok(windows.includes('COMPACT_WIDTH_VP: number = 480'));
  assert.ok(windows.includes('MIN_WIDTH_VP: number = 380'));
  assert.ok(windows.includes('resizeHeight('));
  assert.ok(windows.includes('dockBack(): void'));
  assert.ok(windows.includes('onDockBack'));
});

test('dock has one input mode button, a dock-back control and the renamed title', () => {
  const dock = source('RemoteKeyboardDock.ets');
  assert.equal((dock.match(/id\('keyboardInputMode'\)/g) || []).length, 1);
  assert.ok(dock.includes("Text('整段发送输入框')"));
  assert.ok(dock.includes("id('dockBackKeyboardWindow')"));
  assert.ok(dock.includes("accessibilityText('放回远控界面')"));
  assert.ok(dock.includes('initialCollapsed:boolean=false'));
  assert.ok(dock.includes('this.onCollapsedChange(this.collapsed)'));
  assert.ok(dock.includes('this.onDraftChange(text)'));
});

test('mobile page 0 keeps keyboard access on one row and page switches never grab the IME', () => {
  const model = source('RemotePresentationModel.ts');
  assert.ok(model.includes('MOBILE_TEXT_DOCK_HEIGHT:number=52'));
  const dock = source('RemoteKeyboardDock.ets');
  const choose = dock.slice(dock.indexOf('  private choose('), dock.indexOf('  private pressKey('));
  assert.ok(choose.includes('this.page=page'));
  assert.ok(choose.includes('this.stopIme()'));
  assert.equal(choose.includes('focusReceiver'), false);
  assert.ok(choose.includes('if(page===0){this.activate();return;}'));
  assert.ok(dock.includes(".height(this.compactTextBar()&&!this.collapsed&&!this.pcMode?MOBILE_TEXT_DOCK_HEIGHT:'auto')"));
  assert.ok(dock.includes("this.tab('快捷键',2)"));
});

test('the input field is the only weighted element in the dock top row', () => {
  const dock = source('RemoteKeyboardDock.ets');
  assert.ok(dock.includes(".id('remoteDraftText').layoutWeight(1).constraintSize({minWidth:24})"));
  assert.ok(dock.includes('.id(\'keyboardTab\'+index).width(72)'));
  assert.equal(dock.includes("this.tab('快捷键',2).layoutWeight"), false);
  assert.equal((dock.match(/this\.tab\('快捷键',2\)/g) || []).length, 1);
});

test('the shortcut bar pages with a Swiper, without scroller or arrows', () => {
  const dock = source('RemoteKeyboardDock.ets');
  assert.ok(dock.includes('private shortcutSwiper:SwiperController=new SwiperController()'));
  assert.ok(dock.includes('Swiper(this.shortcutSwiper)'));
  assert.ok(dock.includes("id('shortcutPages')"));
  assert.ok(dock.includes('this.shortcutSwiper.showNext()'));
  assert.ok(dock.includes('this.shortcutSwiper.showPrevious()'));
  assert.ok(dock.includes('this.shortcutSwiper.changeIndex('));
  assert.ok(dock.includes('.onAxisEvent('));
  assert.ok(dock.includes('getVerticalAxisValue()'));
  assert.equal(dock.includes('shortcutScroller'), false);
  assert.equal(dock.includes('scrollShortcutsLeft'), false);
  assert.equal(dock.includes('scrollShortcutsRight'), false);
  assert.equal(dock.includes('this.shortcutScroller.scrollBy('), false);
  assert.ok(dock.includes("id('addCustomShortcut')"));
});

test('live mode backspace throttles at 140ms and skips congested ticks', () => {
  const dock = source('RemoteKeyboardDock.ets');
  assert.ok(dock.includes('BACKSPACE_LIVE_REPEAT_INTERVAL:number=140'));
  assert.ok(dock.includes('BACKSPACE_LIVE_FIRST_DELAY:number=400'));
  assert.ok(dock.includes('inputCongested:()=>boolean=()=>false'));
  assert.ok(dock.includes('this.inputCongested()'));
  assert.ok(dock.includes('PanGesture({direction:PanDirection.Horizontal,distance:12})'));
  assert.ok(dock.includes('LongPressGesture({repeat:false,duration:360})'));
});

test('paginateShortcuts splits shortcuts into tidy fixed-size pages', () => {
  same(paginateShortcuts([]), []);
  const one = [new KeyboardShortcut('a', 'Ctrl+A', [162], 65, true)];
  same(paginateShortcuts(one).map(page => page.length), [1]);
  const three = [0, 1, 2].map(index => new KeyboardShortcut('k' + index, 'Ctrl+Key', [162], 65 + index, true));
  same(paginateShortcuts(three, 4).map(page => page.length), [3]);
  const seven = [0, 1, 2, 3, 4, 5, 6].map(index => new KeyboardShortcut('s' + index, 'Ctrl+Key', [162], 65 + index, true));
  same(paginateShortcuts(seven, 4).map(page => page.length), [4, 3]);
  const custom25 = [];
  for (let index = 0; index < 25; index += 1) {
    const code = 65 + (index % 26);
    custom25.push(new KeyboardShortcut('custom_' + code + '_' + index, formatShortcutLabel([162], String.fromCharCode(code)), [162], code, true));
  }
  const pages = paginateShortcuts(custom25);
  assert.equal(pages.length, 7);
  same(pages.map(page => page.length), [4, 4, 4, 4, 4, 4, 1]);
  assert.equal(pages.flat().length, 25);
  same(paginateShortcuts(three, 0).map(page => page.length), [1, 1, 1]);
});

test('the PC title bar no longer renders a clipboard PasteButton', () => {
  const desktop = source('RemoteDesktop.ets');
  assert.equal(desktop.includes('pcClipboardPush'), false);
  assert.equal(desktop.includes('pcClipboardReady'), false);
  assert.equal(desktop.includes('pushClipboardNow'), false);
  assert.equal(desktop.includes('PasteIconStyle'), false);
  assert.ok(desktop.includes("id('pcPasteProxy')"));
  assert.ok(desktop.includes('this.handleProxyPaste'));
});

test('the custom shortcut editor reuses the computer keyboard matrix', () => {
  const dock = source('RemoteKeyboardDock.ets');
  assert.equal(dock.includes('SHORTCUT_KEY_CHOICES'), false);
  assert.ok(dock.includes("id('confirmCustomShortcut')"));
  assert.ok(dock.includes("id('cancelCustomShortcut')"));
  assert.ok(dock.includes('this.editorKeyCode=key.code'));
  assert.ok(dock.includes('this.toggleEditorModifier(key.code)'));
  assert.ok(dock.includes('this.keyboardGrid(COMPUTER_ROWS)'));
  assert.ok(dock.includes('this.keyboardGrid(FUNCTION_ROWS)'));
  assert.ok(dock.includes('this.keyboardGrid(NUMBER_ROWS)'));
});

test('the clipboard panel keeps the compliant PasteButton', () => {
  const panel = source('AdvancedPanel.ets');
  const line = panel.split(/\r?\n/).find(item => item.includes('PasteButton('));
  assert.ok(line, 'missing clipboard panel PasteButton');
  assert.ok(line.includes('text:PasteDescription.PASTE'));
  assert.ok(line.includes('pushLocalClipboardNow()'));
  assert.ok(line.includes('paste_button_denied'));
});

test('compact shortcut rows fit the available width without dropping custom keys', () => {
  const { shortcutRows, shortcutWidth } = vm.runInNewContext(stripTypeScriptTypes(
    modelCode + '\n({shortcutRows, shortcutWidth})'));
  const keys = [...DEFAULT_KEYBOARD_SHORTCUTS, new KeyboardShortcut('custom', 'Ctrl+Alt+Shift+K', [162,164,160], 75, true)];
  assert.equal(shortcutRows(DEFAULT_KEYBOARD_SHORTCUTS, 480).length, 1);
  assert.equal(shortcutRows(keys, 650).length, 1);
  for (const width of [90, 280, 480, 650]) {
    const rows = shortcutRows(keys, width);
    assert.deepEqual(Array.from(rows.flat()), keys);
    for (const row of rows) {
      assert.ok(row.reduce((sum,key) => sum + shortcutWidth(key.label,width) + 4, -4) <= width);
    }
  }
});

test('keyboard avoids a recent click or aligns the bottom without modifying zoom and pan', () => {
  const { keyboardPan } = vm.runInNewContext(stripTypeScriptTypes(
    arkCode('RemotePresentationModel.ts') + '\n({keyboardPan})'));
  const view = Object.freeze({scale:1.5,x:35,y:10});
  assert.deepEqual({...keyboardPan(500,400,200,view,-1)}, {scale:1.5,x:35,y:-350});
  assert.deepEqual({...keyboardPan(500,400,200,view,0.3)}, view);
  assert.equal(keyboardPan(500,400,200,view,0.7).y, -202);
  assert.equal(keyboardPan(800,200,600,{scale:1,x:0,y:0},-1).y, 0);
});

test('full keyboard includes desktop keys, both modifiers and interchangeable side panels', () => {
  const { FULL_ROWS, CONTROL_ROWS, NUMBER_ROWS } = vm.runInNewContext(stripTypeScriptTypes(
    arkCode('RemoteKeyboardKeys.ts') + '\n({FULL_ROWS,CONTROL_ROWS,NUMBER_ROWS})'));
  assert.equal(FULL_ROWS.length,6);
  const codes=FULL_ROWS.flat().map(key=>key.code);
  for(const code of [8,9,13,20,27,32,93, ...Array.from({length:12},(_,i)=>112+i),
    ...Array.from({length:26},(_,i)=>65+i), ...Array.from({length:10},(_,i)=>48+i)]) {
    assert.ok(codes.includes(code), 'missing VK '+code);
  }
  for(const code of [160,162,164,91]) assert.equal(codes.filter(c=>c===code).length,2);
  for(const code of [37,38,39,40,45,46]) assert.ok(CONTROL_ROWS.flat().some(k=>k.code===code));
  for(let code=96;code<=105;code++) assert.ok(NUMBER_ROWS.flat().some(k=>k.code===code));
  const dock=source('RemoteKeyboardDock.ets');
  assert.ok(!dock.includes("this.tab('全键盘',3)"));
  assert.ok(!dock.includes("value:'全键盘'"));
  assert.ok(dock.includes("this.page===1&&this.fullLayout"));
  assert.ok(dock.includes("this.onFullLayout(!this.fullLayout)"));
  assert.ok(dock.includes("if(this.pcMode){this.collapseButton()}"));
  assert.ok(dock.includes("key.code.toString()+'_'+index"));
});

test('batch history is deduplicated, most recent first, bounded and never auto-sends', () => {
  const {rememberDraft}=vm.runInNewContext(stripTypeScriptTypes(modelCode+'\n({rememberDraft})'));
  let rows=[];
  for(let i=0;i<12;i++) rows=rememberDraft(rows,String(i));
  assert.deepEqual(Array.from(rememberDraft(rows,'5')),['5','11','10','9','8','7','6','4','3','2']);
  const dock=source('RemoteKeyboardDock.ets');
  const actions=dock.slice(dock.indexOf('  private historyMenu('),dock.indexOf('  private sendDraft('));
  assert.ok(actions.includes('this.setDraft(text)'));
  assert.ok(actions.includes('this.onClearHistory()'));
  assert.ok(!actions.includes('onSendDraft'));
});

test('toolbar defaults to always visible, remembers the selected delay and ignores invalid values', async () => {
  const storage=createStore();
  const api=load(storage);
  const prefs=new api.RemotePreferences({});
  assert.equal(prefs.loadRailDelay(),0);
  for(const seconds of [5,2,1,0]){
    assert.equal(await prefs.saveRailDelay(seconds),true);
    assert.equal(new api.RemotePreferences({}).loadRailDelay(),seconds);
  }
  // Legacy 10/15/30s presets converge to the new 5s maximum.
  for(const legacy of [10,15,30]){
    storage.putSync('railDelaySeconds',legacy);
    assert.equal(prefs.loadRailDelay(),5);
  }
  storage.putSync('railDelaySeconds',-1);
  assert.equal(prefs.loadRailDelay(),0);
});

test('super screen DPI memory validates the 100..500 range and defaults to none', async () => {
  const storage=createStore();
  const api=load(storage);
  const prefs=new api.RemotePreferences({});
  assert.equal(prefs.loadSuperScreenDpi(),0);
  for(const dpi of [100,150,200,500]){
    assert.equal(await prefs.saveSuperScreenDpi(dpi),true);
    assert.equal(new api.RemotePreferences({}).loadSuperScreenDpi(),dpi);
  }
  assert.equal(await prefs.saveSuperScreenDpi(99),false);
  assert.equal(await prefs.saveSuperScreenDpi(501),false);
  storage.putSync('superScreenDpi',80);
  assert.equal(prefs.loadSuperScreenDpi(),0);
});

test('keyboard layout defaults and saved choices are independent for portrait, landscape and PC',async()=>{
  const state=createStore();
  const api=load(state);
  const initial=new api.RemotePreferences({});
  const choices=prefs=>[prefs.loadFullKeyboard(false,false),prefs.loadFullKeyboard(false,true),
    prefs.loadFullKeyboard(true,false),prefs.loadFullKeyboard(true,true)];
  assert.deepEqual(choices(initial),[false,true,true,true]);
  await initial.saveFullKeyboard(false,true,false);
  assert.deepEqual(choices(new api.RemotePreferences({})),[false,false,true,true]);
  await initial.saveFullKeyboard(false,false,true);
  assert.deepEqual(choices(new api.RemotePreferences({})),[true,false,true,true]);
  await initial.saveFullKeyboard(true,true,false);
  assert.deepEqual(choices(new api.RemotePreferences({})),[true,false,false,false]);
});

test('rotating an open keyboard switches profiles without overwriting other choices',()=>{
  const desktop=source('RemoteDesktop.ets');
  const methods=desktop.slice(desktop.indexOf('  private fullKeyboardLayout('),desktop.indexOf('  private keyboardHeight('));
  const pcHost={supported:false};
  const Page=vm.runInNewContext(stripTypeScriptTypes('class Page { '+methods+' } Page'),{pcHost});
  const page=Object.assign(new Page(),{viewportW:800,viewportH:360,fullPc:true,fullLandscape:true,fullPortrait:false});
  assert.equal(page.fullKeyboardLayout(),true);
  page.viewportH=1000;
  assert.equal(page.fullKeyboardLayout(),false);
  page.setFullKeyboard(true);
  page.viewportH=360;
  page.setFullKeyboard(false);
  page.viewportH=1000;
  assert.equal(page.fullKeyboardLayout(),true);
  page.viewportH=360;
  assert.equal(page.fullKeyboardLayout(),false);
  pcHost.supported=true;
  assert.equal(page.fullKeyboardLayout(),true);
});

test('rail button remembers each orientation and rejects invalid positions',async()=>{
  const storage=createStore();
  const api=load(storage);
  const prefs=new api.RemotePreferences({});
  same(prefs.loadRailPosition(true),[]);
  assert.equal(await prefs.saveRailPosition(true,1,0.8),true);
  assert.equal(await prefs.saveRailPosition(false,0.2,0),true);
  const restored=new api.RemotePreferences({});
  same(restored.loadRailPosition(true),[1,0.8]);
  same(restored.loadRailPosition(false),[0.2,0]);
  storage.putSync('railPortraitXY',[0.5,1.2]);
  same(restored.loadRailPosition(false),[]);
});

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const read = name => fs.readFileSync(path.join(pages, name), 'utf8');
const source = read('RemoteOperationsPanel.ets');
const foundation = read('UiFoundation.ets');

function between(start, end) {
  const begin = source.indexOf(start);
  const finish = source.indexOf(end, begin + start.length);
  assert.ok(begin >= 0 && finish > begin, `Panel source anchors: ${start} / ${end}`);
  return source.slice(begin, finish);
}

const models = ['MobileTouch.ts', 'RemoteInteractionModel.ts', 'RemoteInputPanelModel.ts']
  .map(name => read(name).replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')).join('\n');
const actions = between('  private inputControlsAllowed()', '  private actionSelected(');
const code = stripTypeScriptTypes(`${models}\nclass Panel { ${actions} }\n` +
  '({ Panel, InputModeGroup, TouchMode, effectiveInputMode, showPanelCameraToggle, tabletModeHint, operationsParent });',
  { mode: 'transform' });
const { Panel, InputModeGroup, TouchMode, effectiveInputMode, showPanelCameraToggle, tabletModeHint, operationsParent } =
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
  assert.match(panel.mappingHint(), /触控板或直接触控/);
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
  assert.match(home, /this.watchButton\(true\)[\s\S]+this.watchButton\(false\)/);
  assert.match(home, /this.modeRows\(\)/);
  assert.deepEqual([...home.matchAll(/this.category\('([^']+)'/g)].map(m => m[1]), ['显示', '安全', '外设', '更多']);
  assert.doesNotMatch(home, /pointerParameters|keyMappingEntry|openPrivacy|openFiles|openShortcuts|openPortMapping/);
  assert.match(between("if(this.route==='external'){", "if(this.route==='hardware'){"), /this.keyMappingEntry\(\)/);
  assert.match(between("if(this.route==='mouse'){", "if(this.route==='more'){"), /this.pointerParameters\(\)/);
  const more = between("if(this.route==='more'){", "if(this.route==='apps'){");
  for (const id of ['openFiles', 'openPortMapping', 'openNetwork', 'openShortcuts']) {
    assert.ok(more.includes(`'${id}'`));
  }
  assert.match(between("if(this.route==='security'){", "if(this.route==='privacy'){"), /this.openPrivacy\(\)/);
  const rows = between('  modeRows()', '  modeChoice(');
  assert.equal(rows.match(/Row\(\{ space: 8 \}\)/g)?.length, 2);
  assert.match(rows, /onSelect: \(\) => this.browseInputGroup\(InputModeGroup.Mouse\)/);
  assert.match(rows, /onSelect: \(\) => this.browseInputGroup\(InputModeGroup.Touch\)/);
  const groups = rows.match(/if \(this.inputGroup\(\) === InputModeGroup.Mouse\) \{([^}]+)\} else \{([^}]+)\}/);
  assert.ok(groups);
  assert.match(groups[1], /modeChoice\(TouchMode.Trackpad,[\s\S]+modeChoice\(TouchMode.VirtualMouse,/);
  assert.match(groups[2], /modeChoice\(TouchMode.Direct,[\s\S]+modeChoice\(TouchMode.Tablet,/);
  assert.match(between('  modeChoice(', '  keyMappingEntry()'), /onSelect: \(\) => this.selectInputMode\(mode\)/);
  assert.match(source, /UiToggleRow\(\{ title: '启用按键映射'/);
  assert.match(foundation, /accessibilityRole\(AccessibilityRoleType.SWITCH\).accessibilityChecked\(this.checked\)/);
  assert.match(source, /id\('openKeyMapping'\)[\s\S]+this.open\('key_mapping'\)/);
  const child = between('  keyMapping()', '  home()');
  for (const id of ['virtualCurrentPlan', 'virtualKeysToggle', 'virtualKeysManage', 'virtualKeysEdit',
    'operationsEditLandscapeHint', 'virtualCameraToggle']) {
    assert.ok(child.includes(`'${id}'`));
  }
});

test('both mode pairs share equal-width buttons and only the lower row has native radio dots', () => {
  const rows = between('  modeRows()', '  modeChoice(');
  assert.equal(rows.match(/InputPanelChoice\(\{[^}]*segment: true/g)?.length, 2);
  assert.deepEqual([...rows.matchAll(/this\.modeChoice\(TouchMode\.(\w+), 'touchMode(\w+)'/g)].map(m => m.slice(1)),
    ['Trackpad', 'VirtualMouse', 'Direct', 'Tablet'].map(mode => [mode, mode]));
  assert.match(rows, /tabletModeHint\(this.touchSupport, this.multiMode\)\).id\('tabletModeHint'\)/);
  const mode = between('  modeChoice(', '  keyMappingEntry()');
  assert.match(mode, /InputPanelChoice\(\{ title: inputModeLabel\(mode\), controlId: key, selected: this.mode === mode/);
  assert.match(mode, /available: this.modeAvailable\(mode\), hint: hint/);
  assert.doesNotMatch(mode, /UiOptionRow|segment:\s*true/);

  const choice = between('struct InputPanelChoice', 'export struct BitrateSlider');
  assert.match(choice, /@Prop segment: boolean = false/);
  // Check the button itself. A weight on its inner Text cannot size the two siblings.
  const button = choice.slice(choice.indexOf('}.id(this.controlId)'));
  assert.match(button, /\.accessibilityText\(this.title\)\s*\.layoutWeight\(1\)/);
  assert.doesNotMatch(button, /\.width\(/);
  assert.match(button, /\.accessibilitySelected\(this.selected\)\s*\.accessibilityDescription\(this.hint\)/);
  assert.match(button, /\.enabled\(this.available\)\.opacity\(this.available \? 1 : UiOpacity\.disabled\)/);
  assert.match(button, /this.segment \? UiColor.primary : UiColor.primarySoft/);
  assert.match(choice, /this.segment \? UiColor.onPrimary : UiColor.primary/);
  assert.match(choice, /if \(!this.segment\) \{[^}]*Radio\(\{ value: this.controlId, group: 'remoteInputMode', indicatorType: RadioIndicatorType.DOT \}\)/);
  assert.match(choice, /\.checked\(this.selected\)[\s\S]*\.hitTestBehavior\(HitTestMode.None\)/);
  assert.match(choice, /indicatorColor: UiColor.primary,\s*uncheckedBorderColor: UiColor.secondary/);
  assert.doesNotMatch(choice, /\.onChange\(/);
});

// Track layout parents across if/ForEach blocks, including @Builders returning a single UiOptionRow.
function checkOptionWidths(page, name) {
  page = page.replace(/\/\/[^\n]*|'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"/g, '');
  const wrappers = new Set([...page.matchAll(/@Builder\s+(?:private\s+)?(\w+)\([^\n]*?\)\s*\{\s*UiOptionRow\s*\(/g)]
    .map(m => m[1]));
  const horizontal = [false];
  const tokens = /\b(Row|Flex|Column|Stack|GridCol)\s*\(([^()]*)\)\s*\{|[{}]|\bUiOptionRow\s*\(|\bthis\.(\w+)\s*\(/g;
  for (const token of page.matchAll(tokens)) {
    const [text, container, args, method] = token;
    if (text.endsWith('{')) {
      horizontal.push(container ? container === 'Row' || (container === 'Flex' && !args.includes('FlexDirection.Column'))
        : horizontal.at(-1));
    } else if (text === '}') {
      horizontal.pop();
    } else if (horizontal.at(-1) && (!method || wrappers.has(method))) {
      let end = token.index + text.length;
      for (let depth = 1; depth && end < page.length; end++) {
        if (page[end] === '(') depth++;
        if (page[end] === ')') depth--;
      }
      const attributes = page.slice(end).match(/^(?:\s*\.\w+\([^()]*\))*/)[0];
      assert.match(attributes, /\.layoutWeight\(\s*1\s*\)/,
        name + ':' + page.slice(0, token.index).split('\n').length + ' needs a weighted option');
    }
  }
}

test('full-width UiOptionRow never crowds out a horizontal sibling in the shared components and panels', () => {
  for (const name of ['UiFoundation', 'RemoteOperationsPanel', 'AppSettings', 'PcShare']) {
    const page = read(name + '.ets');
    checkOptionWidths(page, name);
    assert.doesNotMatch(page, /[✓✔√○]|已选(?:择)?\s*·/);
    assert.equal(page.match(/\bRadio\s*\(/g)?.length ?? 0, name === 'RemoteOperationsPanel' ? 1 : 0, name);
  }
  assert.throws(() => checkOptionWidths('Row() { UiOptionRow({}) }', 'direct'), /weighted option/);
  assert.throws(() => checkOptionWidths('@Builder mode() { UiOptionRow({}) } Row() { this.mode() }', 'builder'),
    /weighted option/);
  checkOptionWidths('Row() { UiOptionRow({}).id(key).layoutWeight(1) }', 'weighted');
  checkOptionWidths('Row() { Column() { UiOptionRow({}) }.layoutWeight(1) }', 'weighted column');
});

test('display selections keep labels, width and spacing stable across both panels', () => {
  const desktop = read('RemoteDesktop.ets');
  const display = read('RemoteDisplayControls.ets');
  for (const page of [source, desktop]) assert.match(page, /RemoteDisplayControls\(\{/);
  for (const page of [desktop, display, read('VirtualPlanPage.ets')]) {
    assert.doesNotMatch(page, /[✓✔]|已选 · /);
  }
  assert.match(display, /Text\(this.label\)/);
  assert.match(display, /layoutWeight\(1\)/);
  assert.match(display, /accessibilitySelected\(this.selected\)/);
  assert.doesNotMatch(display, /FlexWrap|\.(?:width|height|padding|margin|fontSize|fontWeight|border)\([^\n)]*this.selected/);
  assert.match(display, /this.available && this.maxFps >= rate/);
  assert.match(display, /this.quality === 6 \? this.bitrateMbps \+ ' Mbps'/);
});

test('hardware back and panel back use the same menu hierarchy', () => {
  assert.match(source, /operationsParent\(this.route\)/);
  assert.match(read('RemoteDesktop.ets'), /operationsParent\(this.operationsPage\)/);
  for (const [parent, pages] of Object.entries({
    ops: ['display', 'security', 'external', 'more'], display: ['bitrate', 'resolution', 'dpi'], security: ['privacy'],
    external: ['mouse', 'hardware', 'key_mapping'], more: ['port_mapping', 'power', 'shortcuts', 'net', 'apps']
  })) {
    for (const page of pages) assert.equal(operationsParent(page), parent, page);
  }
});

test('display drawer owns resolution and dpi subpages and both entry points', () => {
  const desktop = read('RemoteDesktop.ets');
  for (const page of ['resolution', 'dpi']) assert.equal(operationsParent(page), 'display');
  assert.match(source, /this\.route==='resolution'\)\{return '分辨率';\}/);
  assert.match(source, /this\.route==='dpi'\)\{return '缩放';\}/);
  assert.match(source, /this\.displayList\(\)/);
  assert.match(source, /this\.displayEntry\('分辨率',this\.resolutionValue\(screen\),'openResolution','resolution'\)/);
  assert.match(source, /this\.displayEntry\('缩放',this\.dpiValue\(screen\),'openDpi','dpi'\)/);
  assert.match(source, /this\.superScreenSection\(\)/);
  const card = between('  currentScreenCard(', '  displayList()');
  assert.match(card, /Text\(screen\.name\|\|'当前显示器'\)/);
  assert.doesNotMatch(card, /screenMetaText|当前屏幕/);
  assert.match(source, /if\(this\.desktopControls\)\{\s*Text\('Ctrl \+ Alt \+ ←\/→ 快速切换屏幕'\)/);
  assert.match(desktop, /确定要使用「超级屏」吗？/);
  assert.match(desktop, /畅享高分辨率、高帧率，所有内容将适配显示至「超级屏」，同时关闭被控端显示屏。/);
  assert.match(desktop, /\[super_screen\] enter=/);
  assert.match(source, /this\.route==='resolution'\)\{this\.resolutionPage\(\)\}/);
  assert.match(source, /this\.route==='dpi'\)\{this\.dpiPage\(\)\}/);
  assert.doesNotMatch(source, /this\.action\('显示','显示器、超级屏、分辨率与缩放','openMonitors'/);
  assert.match(desktop, /private openOperationsDisplay\(\):void \{\s*this\.operationsInitial='display';\s*this\.operationsPage='display';\s*this\.toggleTools\(true\);\s*\}/);
  assert.match(desktop, /onMonitors:\(\)=>this\.openOperationsDisplay\(\)/);
  assert.match(desktop, /id\('pcScreensOverflow'\)[\s\S]*?onClick\(\(\)=>this\.openOperationsDisplay\(\)\)/);
  assert.doesNotMatch(desktop, /monitorPanel\(|expandedDisplaySettings/);
});

test('PC gets separate batch and virtual keyboard actions while mobile keeps its rail action', () => {
  const home = between('  home()', '  pointerParameters()');
  assert.match(home, /if \(this.desktopControls\) \{\s*this.quickAction\('整段发送',.*'openBatchInput',[\s\S]+this.onKeyboard\('batch'\)/);
  assert.match(read('RemoteDesktop.ets'), /onKeyboard:\(entry: [^)]+\) => this.openKeyboard\(entry\)/);
  const external = between("if(this.route==='external'){", "if(this.route==='hardware'){");
  assert.match(external, /if\(this.desktopControls\)\{\s*Button\('虚拟键盘'[^\n]+id\('openSoftKeyboard'\)[\s\S]+this.onKeyboard\('virtual'\)/);
  const rail = read('RemoteToolsRail.ets');
  assert.match(rail, /this.horizontal\?FlexDirection.Row:FlexDirection.Column/);
  assert.match(rail, /'键盘','railKeyboard',this.onKeyboard/);
});

test('toolbar timer restarts after activity, pauses while pressed and stops on teardown', () => {
  const rail=read('RemoteToolsRail.ets');
  const body=rail.slice(rail.indexOf('  private idleTimer:'),rail.indexOf('  @Prop selectedTool:'));
  const timers=new Map();
  let next=0;
  const Rail=vm.runInNewContext(stripTypeScriptTypes('class Rail { '+body+' } Rail'),{
    setTimeout(fn,ms){timers.set(++next,{fn,ms});return next;},
    clearTimeout(id){timers.delete(id);}
  });
  let folds=0;
  const instance=Object.assign(new Rail(),{idleSeconds:0,onIdle:()=>folds++});
  instance.aboutToAppear();
  assert.equal(timers.size,0);
  instance.idleSeconds=5;
  instance.restartIdle();
  assert.equal(timers.get(1).ms,5000);
  instance.restartIdle();
  assert.equal(timers.has(1),false);
  assert.equal(timers.size,1);
  instance.pressed=true;
  instance.restartIdle();
  assert.equal(timers.size,0);
  instance.pressed=false;
  instance.idleSeconds=10;
  instance.restartIdle();
  assert.equal(timers.get(3).ms,10000);
  const callback=timers.get(3).fn;
  timers.delete(3);
  callback();
  assert.equal(folds,1);
  instance.restartIdle();
  instance.idleSeconds=0;
  instance.restartIdle();
  assert.equal(timers.size,0);
  instance.idleSeconds=30;
  instance.restartIdle();
  instance.aboutToDisappear();
  assert.equal(timers.size,0);
});

test('auto-hide keeps the canvas stable, and never collapses over a panel or keyboard', () => {
  const text=read('RemoteDesktop.ets');
  const body=text.slice(text.indexOf('  private railVisible()'),text.indexOf('  private railAvailable()'));
  assert.ok(text.includes('else if(this.railVisible()&&!pcHost.supported)'));
  const Page=vm.runInNewContext(stripTypeScriptTypes('class Page { '+body+' } Page'),{pcHost:{supported:false}});
  const page=Object.assign(new Page(),{railAvailable:()=>true,inputOverlayOpen:()=>false,hasFrame:true});
  page.changeRailDelay(10);
  assert.equal(page.railIdleDelay(),10);
  assert.equal(page.reserveRail(),false);
  page.railFolded=true;
  assert.equal(page.reserveRail(),false);
  page.keyboard=true;
  assert.equal(page.railVisible(),false);
  assert.equal(page.railIdleDelay(),0);
  page.keyboard=false;
  page.inputOverlayOpen=()=>true;
  assert.equal(page.railIdleDelay(),0);
  page.changeRailDelay(0);
  page.inputOverlayOpen=()=>false;
  assert.equal(page.railFolded,false);
  assert.equal(page.reserveRail(),true);
  assert.equal(page.railIdleDelay(),0);
});

test('display shows five square orientation choices in a single row with the original values',()=>{
  const buttons=between("this.section('本机屏幕方向')","if(this.orientationChoice===0)");
  assert.equal((buttons.match(/Row\(/g)||[]).length,1);
  const keys=['System','Portrait','Landscape','ReversePortrait','ReverseLandscape'];
  keys.forEach((key,value)=>assert.ok(buttons.includes("'orientation"+key+"',"+value+")")));
  const builder=between('  orientationButton(', '  section(title:string)');
  assert.ok(builder.includes('.aspectRatio(1)'));
  assert.ok(builder.includes('this.onOrientation(value)'));
});

const railGeometry = vm.runInNewContext(stripTypeScriptTypes(
  read('RemotePresentationModel.ts').replace(/^export /gm,'')+
  '\n({railTravel,railFraction,railCorner,RAIL_DOT,RAIL_HIT})'));

test('rail defaults to the top right letterbox, avoids the mouse and prefers exposed black bars',()=>{
  const {railTravel,railCorner,RAIL_DOT,RAIL_HIT}=railGeometry;
  assert.equal(RAIL_DOT,30);
  assert.equal(RAIL_HIT,44);
  const bounds=railTravel(900,400,20,10,12,16);
  const frame={x:100,y:0,width:700,height:400};
  const corner=railCorner(bounds,frame,[]);
  assert.deepEqual({...corner},{x:855,y:13});
  assert.ok(corner.x>=frame.x+frame.width);
  const mouse=[{x:850,y:42,width:45,height:48}];
  assert.deepEqual({...railCorner(bounds,frame,mouse)},{x:855,y:351});
  const shifted={x:0,y:0,width:900,height:315};
  assert.equal(railCorner(bounds,shifted,[]).y,351);
  assert.equal(railCorner(bounds,{...shifted,height:400},[]).y,13);
});

test('rail drag clamps both axes and preserves a relative position across resizing',()=>{
  const {railTravel,railFraction}=railGeometry;
  const bounds=railTravel(900,400,20,10,12,16);
  assert.deepEqual({...railFraction(bounds,-99,999)},{x:0,y:1});
  assert.deepEqual({...railFraction(bounds,999,-99)},{x:1,y:0});
  const p=railFraction(bounds,439,182);
  assert.deepEqual({...p},{x:0.5,y:0.5});
  const resized=railTravel(700,300,0,0,0,0);
  assert.equal(resized.x+p.x*resized.width,335);
  assert.equal(resized.y+p.y*resized.height,135);
  assert.deepEqual({...railFraction(railTravel(0,0,0,0,0,0),0,0)},{x:1,y:0});
});

test('rail only saves a finished drag in the orientation where it started',()=>{
  const button=read('RemoteRailButton.ets');
  const body=button.slice(button.indexOf('  private move('),button.indexOf('  build()'));
  const Dot=vm.runInNewContext(stripTypeScriptTypes('class Dot { '+body+' } Dot'),railGeometry);
  const saved=[];
  const dot=Object.assign(new Dot(),{travel:railGeometry.railTravel(900,400,20,10,12,16),
    landscape:true,startedLandscape:true,origin:{x:855,y:13},onSave:(landscape,p)=>saved.push([landscape,p.x,p.y])});
  dot.move({offsetX:-416,offsetY:169});
  assert.equal(saved.length,0);
  dot.finish();
  assert.deepEqual(saved,[[true,0.5,0.5]]);
  dot.move({offsetX:20,offsetY:50});
  dot.landscape=false;
  dot.finish();
  assert.equal(saved.length,1);
  assert.equal(dot.pending,undefined);
});

const presentationGeometry = vm.runInNewContext(stripTypeScriptTypes(
  read('RemotePresentationModel.ts').replace(/^export /gm,'')+
  '\n({remotePresentation})'));

test('PC remote menu caps width/height with breathing room while mobile presentation stays unchanged', () => {
  const { remotePresentation } = presentationGeometry;
  const large = remotePresentation({
    width: 1560, height: 980, left: 0, right: 0, top: 48, bottom: 0,
    railWidth: 0, railHeight: 0, mobile: false, panel: true, frameWidth: 1920, frameHeight: 1080, pcControlsRight: 60,
  });
  assert.equal(large.panelWidth, 400);
  assert.equal(large.panelHeight, 620);
  assert.ok(large.panelHeight <= (980 - 48) - 16);
  assert.equal(large.panelY, 48 + 8);

  const small = remotePresentation({
    width: 900, height: 420, left: 0, right: 0, top: 48, bottom: 0,
    railWidth: 0, railHeight: 0, mobile: false, panel: true, frameWidth: 1920, frameHeight: 1080, pcControlsRight: 60,
  });
  const smallAvail = 420 - 48;
  assert.ok(small.panelWidth <= 400);
  assert.equal(small.panelHeight, Math.min(620, smallAvail * 0.8, smallAvail - 16));
  assert.ok(small.panelHeight <= smallAvail - 16);

  const tiny = remotePresentation({
    width: 320, height: 200, left: 0, right: 0, top: 48, bottom: 0,
    railWidth: 0, railHeight: 0, mobile: false, panel: true, frameWidth: 1920, frameHeight: 1080, pcControlsRight: 40,
  });
  assert.ok(tiny.panelWidth > 0 && tiny.panelWidth <= 304);
  assert.ok(tiny.panelHeight >= 1 && tiny.panelHeight <= (200 - 48) - 16);

  const mobileLandscape = remotePresentation({
    width: 900, height: 420, left: 0, right: 0, top: 0, bottom: 0,
    railWidth: 88, railHeight: 0, mobile: true, panel: true, frameWidth: 1920, frameHeight: 1080,
  });
  assert.equal(mobileLandscape.panelWidth, 360);
  assert.equal(mobileLandscape.panelHeight, 420);
  assert.equal(mobileLandscape.panelY, 0);

  const mobilePortrait = remotePresentation({
    width: 400, height: 800, left: 0, right: 0, top: 0, bottom: 0,
    railWidth: 0, railHeight: 72, mobile: true, panel: true, frameWidth: 1920, frameHeight: 1080,
  });
  assert.equal(mobilePortrait.panelWidth, 384);
  assert.ok(mobilePortrait.panelY > 0 && mobilePortrait.panelHeight > 0);
});

test('menu backdrop dismisses without pass-through and PC panel scrolls align top without layoutWeight(1)', () => {
  const desktop = read('RemoteDesktop.ets');
  assert.match(desktop, /private dismissRemoteMenu\(\):void/);
  const backdropIdx = desktop.indexOf(".id('remoteMenuBackdrop')");
  assert.ok(backdropIdx > 0);
  const backdrop = desktop.slice(backdropIdx, desktop.indexOf(".id('remoteMenuSheet')"));
  assert.match(backdrop, /\.onTouch\([\s\S]*stopPropagation/);
  assert.match(backdrop, /\.onMouse\([\s\S]*stopPropagation/);
  assert.match(backdrop, /\.onClick\([\s\S]*dismissRemoteMenu/);

  const sheetIdx = desktop.indexOf(".id('remoteMenuSheet')");
  const sheet = desktop.slice(sheetIdx, desktop.indexOf('if(pcHost.supported&&!this.terminalOpen)', sheetIdx));
  assert.match(sheet, /\.height\(pcHost\.supported\?'auto':this\.presentation\(\)\.panelHeight\)/);
  assert.match(sheet, /\.constraintSize\(\{maxHeight:this\.presentation\(\)\.panelHeight\}\)/);
  assert.match(sheet, /\.hitTestBehavior\(HitTestMode\.Default\)/);
  assert.doesNotMatch(sheet, /\.hitTestBehavior\(HitTestMode\.Block\)/);
  assert.match(sheet, /\.onTouch\([\s\S]*stopPropagation/);
  assert.match(sheet, /\.onMouse\([\s\S]*stopPropagation/);

  assert.match(desktop, /\.layoutWeight\(pcHost\.supported\?0:1\)\.width\('100%'\)\.constraintSize\(\{maxHeight:pcHost\.supported\?this\.pcSheetBodyMaxHeight\(16,48,10\):undefined\}\)\.align\(Alignment\.Top\)/);

  assert.match(source, /\.id\('operationsContent'\)\.layoutWeight\(this\.pcShrinkWrap\(\) \? 0 : 1\)[\s\S]*?\.align\(Alignment\.Top\)/);
  assert.match(source, /\.id\('remoteToolsPanel'\)\.width\('100%'\)\.height\(this\.pcShrinkWrap\(\) \? 'auto' : '100%'\)/);
  assert.doesNotMatch(source, /Scroll\(this\.contentScroller\)[\s\S]*?\.layoutWeight\(1\)/);

  const advanced = read('AdvancedPanel.ets');
  assert.match(advanced, /\.layoutWeight\(this\.pcShrinkWrap\(\) \? 0 : 1\)\.width\('100%'\)\s*\.constraintSize\(\{ maxHeight: this\.pcShrinkWrap\(\) \? this\.pcBodyMaxHeight\(\) : undefined \}\)\s*\.align\(Alignment\.Top\)/);
  assert.match(advanced, /\.height\(this\.pcShrinkWrap\(\) \? 'auto' : '100%'\)/);
});

test('leave closes overlays and navigates without waiting for teardown, geometry preserves view modes', () => {
  const desktop = read('RemoteDesktop.ets');
  const leaveIdx = desktop.indexOf('private leave():void');
  const leaveBody = desktop.slice(leaveIdx, desktop.indexOf('private restoreViewModes():void', leaveIdx));
  assert.match(leaveBody, /this\.toolsOpen=false;this\.centerOpen=false;this\.monitorsOpen=false;this\.advancedOpen=false;this\.keyboard=false;/);
  assert.match(leaveBody, /if\(this\.exitPending\|\|!this\.visible\)\{return;\}/);
  assert.match(leaveBody, /this\.exitPending=true;[\s\S]*this\.closeTerminal\(true\);this\.stopGamepad\(\);this\.clearLocal\(\);/);
  assert.match(leaveBody, /session\.clearPrimarySurface[\s\S]*session\.cancel\('user_disconnect'\)[\s\S]*windowPolicy\.applyRemote\(false\)[\s\S]*getRouter\(\)\.back\(\)/);
  assert.doesNotMatch(leaveBody, /\bawait\b|\.then\(|setTimeout/);
  assert.equal(desktop.match(/getRouter\(\)\.back\(\)/g)?.length, 1);
  assert.match(desktop, /\.id\('remoteExitingOverlay'\)/);
  assert.match(desktop, /private geometry\(\):void \{[\s\S]*?this\.safeReset\(TrackpadEnd\.Reset,true\);/);
  assert.match(desktop, /if\(!preserveViewModes\)\{this\.restoreViewModes\(\);\}/);
});

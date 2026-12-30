const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const modelCode = fs
  .readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/PasteProxyModel.ts'), 'utf8')
  .replace(/^export /gm, '');
const code = stripTypeScriptTypes(modelCode + `
  ({ shouldInterceptPasteShortcut, classifyProxyPasteText, utf8ByteLength,
     PASTE_PROXY_MAX_BYTES, VK_V });
`);

const {
  shouldInterceptPasteShortcut,
  classifyProxyPasteText,
  utf8ByteLength,
  PASTE_PROXY_MAX_BYTES,
  VK_V,
} = vm.runInNewContext(code, {
  Math, Number, Array, String, Object, JSON, console,
});

const pcPaste = (overrides) => shouldInterceptPasteShortcut(
  overrides.pcSupported ?? true,
  overrides.fromDock ?? false,
  overrides.externalKeyboard ?? true,
  overrides.imeFocused ?? false,
  overrides.keyboardOpen ?? false,
  overrides.vk ?? VK_V,
  overrides.ctrl ?? true,
  overrides.alt ?? false,
  overrides.shift ?? false,
  overrides.win ?? false,
);

test('shouldInterceptPasteShortcut: plain Ctrl+V on a PC canvas is proxied', () => {
  assert.equal(pcPaste({}), true);
  assert.equal(VK_V, 86);
});

test('shouldInterceptPasteShortcut: every extra modifier forwards natively', () => {
  assert.equal(pcPaste({ shift: true }), false);
  assert.equal(pcPaste({ alt: true }), false);
  assert.equal(pcPaste({ win: true }), false);
  assert.equal(pcPaste({ ctrl: false }), false);
});

test('shouldInterceptPasteShortcut: non-V keys forward natively', () => {
  assert.equal(pcPaste({ vk: 67 }), false);
  assert.equal(pcPaste({ vk: 0 }), false);
});

test('shouldInterceptPasteShortcut: mobile, dock and open keyboard forward natively', () => {
  assert.equal(pcPaste({ pcSupported: false }), false);
  assert.equal(pcPaste({ fromDock: true }), false);
  assert.equal(pcPaste({ externalKeyboard: false }), false);
  assert.equal(pcPaste({ imeFocused: true }), false);
  assert.equal(pcPaste({ keyboardOpen: true }), false);
});

test('classifyProxyPasteText: fresh local copy is pushed then pasted', () => {
  assert.equal(classifyProxyPasteText('本地新复制的文字', ''), 'push_and_paste');
  assert.equal(classifyProxyPasteText('第一行\n第二行\t结尾', ''), 'push_and_paste');
  assert.equal(classifyProxyPasteText('hello world', 'other text'), 'push_and_paste');
});

test('classifyProxyPasteText: text just synced from Windows pastes natively', () => {
  assert.equal(classifyProxyPasteText('已同步的文字', '已同步的文字'), 'native_paste');
});

test('classifyProxyPasteText: text already pushed to Windows pastes natively after host copies files', () => {
  assert.equal(classifyProxyPasteText('已推送到 Windows 的文字', '已推送到 Windows 的文字', false), 'native_paste');
  assert.equal(classifyProxyPasteText('已推送到 Windows 的文字', '已推送到 Windows 的文字', true), 'native_paste');
});

test('classifyProxyPasteText: newer Windows clipboard pastes natively', () => {
  assert.equal(classifyProxyPasteText('本地旧文本', '其它已同步文本', true), 'native_paste');
  assert.equal(classifyProxyPasteText('本地新文本', '其它已同步文本', false), 'push_and_paste');
});

test('classifyProxyPasteText: empty, NUL and over-limit text paste natively', () => {
  assert.equal(classifyProxyPasteText('', ''), 'native_paste');
  assert.equal(classifyProxyPasteText('a\u0000b', ''), 'native_paste');
  assert.equal(classifyProxyPasteText('a\u0000b', 'a\u0000b'), 'native_paste');
  assert.equal(PASTE_PROXY_MAX_BYTES, 30 * 1024);
  assert.equal(utf8ByteLength('中文'), 6);
  const justUnder = 'a'.repeat(PASTE_PROXY_MAX_BYTES);
  assert.equal(classifyProxyPasteText(justUnder, ''), 'push_and_paste');
  const over = 'a'.repeat(PASTE_PROXY_MAX_BYTES + 1);
  assert.equal(classifyProxyPasteText(over, ''), 'native_paste');
  const cjkOver = '中'.repeat(PASTE_PROXY_MAX_BYTES);
  assert.equal(classifyProxyPasteText(cjkOver, ''), 'native_paste');
});

const readSource = (name) => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', name), 'utf8');

test('latest manual sync supersedes previous automatic A before the user copies A again',async()=>{
  const source=readSource('AdvancedClient.ets').replace(/^import .*$/gm,'').replace(/^export /gm,'');
  const {AdvancedClient}=vm.runInNewContext(stripTypeScriptTypes(source+'\n({AdvancedClient})'),{
    RemoteFiles:class {},setInterval:()=>1,clearInterval(){},
    util:{TextEncoder:class {encodeInto(s){return Buffer.from(s);}}},
    pasteboard:{MIMETYPE_TEXT_PLAIN:'text/plain',getSystemPasteboard:()=>({getData:async()=>({getTag:()=>'',getRecordCount:()=>1,getMimeTypes:()=>['text/plain'],hasType:()=>true,getPrimaryText:()=> 'A'})})}
  });
  const sent=[];
  const c=new AdvancedClient(async command=>{
    if(command.event.action==='send')sent.push(command.event.text);
    return '{"sent":true}';
  },()=>true);
  c.setAutoClipboard(true);
  await c.autoPushLocal();
  await c.pushClipboardText('B');
  await c.autoPushLocal();
  assert.deepEqual(sent,['A','B','A']);
  c.draft='old';c.setAutoClipboardContext(false,true);
  assert.equal(c.draft,undefined);assert.equal(c.lastSyncedClipboardText,'');
});

test('close and clear stays off after polls and checks the local revoke result',async()=>{
  const source=readSource('AdvancedClient.ets').replace(/^import .*$/gm,'').replace(/^export /gm,'');
  const {AdvancedClient}=vm.runInNewContext(stripTypeScriptTypes(source+'\n({AdvancedClient})'),{
    RemoteFiles:class {},setInterval:()=>1,clearInterval(){}
  });
  for(const ok of [true,false]){
    const calls=[];
    const c=new AdvancedClient(async command=>{
      calls.push(command.event.action);
      return command.event.action==='disable'&&ok?'{"listening":false,"persistent":false}':'{"error":"advanced_queue_limit"}';
    });
    c.setAutoClipboardContext(true,true);c.draft='saved';
    await c.disableClipboard();
    for(let i=0;i<3;i++){c.setAutoClipboardContext(true,true);await c.autoTick();}
    assert.equal(c.autoClipboardEnabled,false);assert.equal(c.autoTimer,-1);assert.equal(c.draft,undefined);
    assert.deepEqual(calls,['listen','disable']);
    assert.match(c.view.clipText,ok?/缓存已清除/:/清除未确认/);
  }
});

test('an outstanding authorized local read cannot restore a draft or send after close',async()=>{
  const source=readSource('AdvancedClient.ets').replace(/^import .*$/gm,'').replace(/^export /gm,'');
  let release;
  const read=new Promise(resolve=>{release=resolve;});
  const {AdvancedClient}=vm.runInNewContext(stripTypeScriptTypes(source+'\n({AdvancedClient})'),{
    RemoteFiles:class {},setInterval:()=>1,clearInterval(){},
    util:{TextEncoder:class {encodeInto(s){return Buffer.from(s);}}},
    pasteboard:{getSystemPasteboard:()=>({getData:()=>read})}
  });
  const calls=[];
  const client=new AdvancedClient(async command=>{calls.push(command.event.action);return '{"listening":false,"persistent":false}';});
  const draft=client.captureLocalClipboard(),send=client.pushLocalClipboardNow();
  await client.disableClipboard();
  release({hasType:()=>true,getPrimaryText:()=> 'draft'});
  await draft;
  assert.equal((await send).ok,false);assert.equal(client.draft,undefined);
  assert.deepEqual(calls,['disable']);
});

test('automatic sync disables the manual window and never promises a manual-only persistent listener',async()=>{
  const source=readSource('AdvancedClient.ets').replace(/^import .*$/gm,'').replace(/^export /gm,'');
  const {AdvancedClient}=vm.runInNewContext(stripTypeScriptTypes(source+'\n({AdvancedClient})'),{
    RemoteFiles:class {},setInterval:()=>1,clearInterval(){}
  });
  const calls=[];
  let persistent=true;
  const c=new AdvancedClient(async ({event})=>{
    calls.push(event.action);
    return JSON.stringify({listening:event.action!=='disable',persistent:event.action!=='disable'&&persistent});
  });
  let view;
  c.observe(v=>{view=v;});
  c.setAutoClipboard(true);
  await c.listenClipboard();
  assert.equal(view.autoClipboard,true);assert.deepEqual(calls,['listen']);
  assert.doesNotMatch(view.clipText,/不会自动写/);
  assert.match(readSource('AdvancedPanel.ets'),/\.id\('listenClipboard'\)\.enabled\(!this\.view\.autoClipboard\)/);
  await c.disableClipboard();
  await c.listenClipboard();
  assert.match(view.clipText,/持续接收/);assert.doesNotMatch(view.clipText,/不会自动写/);
  persistent=false;
  await c.listenClipboard();
  assert.equal(view.autoClipboard,false);assert.match(view.clipText,/60秒.*不会自动写/);
});

test('manual receive window applies waiting text before the persistent listener resumes',async()=>{
  const source=readSource('AdvancedClient.ets').replace(/^import .*$/gm,'').replace(/^export /gm,'');
  const writes=[],calls=[];
  const {AdvancedClient}=vm.runInNewContext(stripTypeScriptTypes(source+'\n({AdvancedClient})'),{
    RemoteFiles:class {},setInterval:()=>1,clearInterval(){},
    util:{TextEncoder:class {encodeInto(s){return Buffer.from(s);}}},
    pasteboard:{ShareOption:{LOCALDEVICE:1},createData:(_,text)=>({text,getProperty:()=>({}),setProperty(){}}),
      getSystemPasteboard:()=>({getChangeCount:()=>1,getMimeTypes:async()=>[],hasDataSync:()=>false,setData:async data=>writes.push(data.text)})}
  });
  const c=new AdvancedClient(async command=>{
    const action=command.event.action;calls.push(action);
    if(action==='status')return '{"persistent":false,"incomingAvailable":true}';
    if(action==='peek')return '{"version":2,"text":"manual"}';
    return '{}';
  });
  c.autoClipboardEnabled=true;c.autoLastRead=Date.now();
  await c.autoTick();
  assert.deepEqual(calls,['status','peek','applied','listen']);assert.deepEqual(writes,['manual']);
});

test('auto clipboard preserves intent across polling, watch and resume', async()=>{
  const source=readSource('AdvancedClient.ets').replace(/^import .*$/gm,'').replace(/^export /gm,'');
  const {AdvancedClient}=vm.runInNewContext(stripTypeScriptTypes(source+'\n({AdvancedClient})'),{
    RemoteFiles:class { setForeground(){} disconnect(){} }, setInterval:()=>1, clearInterval(){}, audioStop(){}
  });
  for(const pc of [false,true]){
    const calls=[];
    const c=new AdvancedClient(async command=>{calls.push(command.event.action);return '{}';});
    const poll=available=>c.setAutoClipboardContext(available,pc);
    poll(true);
    assert.equal(c.autoClipboardEnabled,pc);
    c.setAutoClipboard(!pc);
    for(let n=0;n<5;n++)poll(true);
    assert.equal(c.autoClipboardEnabled,!pc);
    assert.deepEqual(calls,pc?['listen','disable']:['listen']);
    poll(false);assert.equal(c.autoClipboardEnabled,false);
    poll(true);assert.equal(c.autoClipboardEnabled,!pc);
    c.setForeground(false);poll(true);assert.equal(c.autoClipboardEnabled,false);
    c.setForeground(true);assert.equal(c.autoClipboardEnabled,!pc);
    c.setAutoClipboard(false);poll(true);
    assert.equal(c.autoTimer,-1);assert.equal(calls.at(-1),'disable');
  }
  assert.match(readSource('RemoteDesktop.ets'),/setAutoClipboardContext\(on,pcHost.supported\)/);
});

test('clipboard sends follow the selected desktop for manual, proxy and automatic text', async () => {
  const source = readSource('AdvancedClient.ets').replace(/^import .*$/gm,'').replace(/^export /gm,'');
  const { AdvancedClient } = vm.runInNewContext(stripTypeScriptTypes(source+'\n({AdvancedClient})'), {
    RemoteFiles: class {}, util:{ TextEncoder:class { encodeInto(text){return new TextEncoder().encode(text);} } }, JSON, Math, Number, String, Date,
    pasteboard:{MIMETYPE_TEXT_PLAIN:'text/plain',getSystemPasteboard:()=>({getData:async()=>({
      getTag:()=>'',getRecordCount:()=>1,getMimeTypes:()=>['text/plain'],hasType:()=>true, getPrimaryText:()=> '自动文本🙂'
    })})}
  });
  for(const mac of [true,false]){
    const calls=[];
    const client=new AdvancedClient(async command=>{
      calls.push(command);
      return JSON.stringify({sent:true});
    },()=>mac);
    client.foreground=true;
    await client.pushClipboardText('粘贴文本',!mac);
    client.draft='手动文本';
    await client.sendLocalClipboard();
    client.autoClipboardEnabled=true;
    await client.autoPushLocal();
    assert.equal(client.clipboardHost, mac?'Mac':'Windows');
    assert.equal(calls.length,3);
    for(const call of calls){
      assert.equal(call.op,'peer_clipboard');
      assert.equal(call.event.action,'send');
      assert.equal(call.event.richOffer,mac);
    }
  }
});

test('RemoteDesktop wires the transparent paste proxy TextInput', () => {
  const source = readSource('RemoteDesktop.ets');
  assert.ok(source.includes('pcPasteProxy'), 'proxy id missing');
  assert.ok(source.includes('HitTestMode.None'), 'proxy must not hit-test');
  assert.ok(source.includes('enableKeyboardOnFocus(false)'), 'proxy must not open soft keyboard');
  assert.ok(source.includes('.onPaste('), 'proxy must consume onPaste');
  assert.ok(source.includes('event.preventDefault'), 'proxy must prevent default insertion');
  assert.ok(source.includes('shouldInterceptPasteShortcut'), 'shortcut decision must be wired');
  assert.ok(source.includes('classifyProxyPasteText'), 'paste classification must be wired');
  assert.ok(source.includes('lastSyncedClipboardText'), 'proxy must compare against synced text');
  assert.ok(source.includes('pastePrefersRemote'), 'proxy must honor a newer Windows clipboard');
});

test('module.json5 requests only the six public permissions', () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, '../entry/src/main/module.json5'), 'utf8'));
  const names = manifest.module.requestPermissions.map(item => item.name).sort();
  assert.deepEqual(names, ['WINDOW_TOPMOST', 'INTERNET', 'GET_NETWORK_INFO', 'MICROPHONE',
    'READ_WRITE_DOWNLOAD_DIRECTORY', 'FILE_ACCESS_PERSIST'].map(name => 'ohos.permission.' + name).sort());
});

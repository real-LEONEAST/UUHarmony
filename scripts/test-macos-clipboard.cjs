'use strict';
// Mac rich clipboard and >30 KiB ETS-side limits. No device, account or native bridge needed.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/AdvancedClient.ets'), 'utf8')
  .replace(/^import .*$/gm, '').replace(/^export /gm, '');

function load(options = {}) {
  const writes = [];
  const calls = [];
  const logs = [];
  let changes = 1;
  const pasteboard = {
    MIMETYPE_TEXT_PLAIN: 'text/plain',
    MIMETYPE_TEXT_HTML: 'text/html',
    MIMETYPE_PIXELMAP: 'pixelMap',
    ShareOption: { LOCALDEVICE: 1 },
    createData: (type, value) => ({ type, value, getProperty: () => ({}),
      setProperty(property) { this.property = property; }, getTag() { return this.property.tag; },
      getMimeTypes: () => [type], getRecordCount: () => 1, hasType: t => t === type,
      getPrimaryText: () => value,
    }),
    getSystemPasteboard: () => ({
      getChangeCount: () => options.change?.() ?? changes,
      getMimeTypes: async () => options.types?.() ?? ['text/plain'],
      hasDataSync: () => false,
      getData: async () => {options.onRead?.(); return options.data || writes.at(-1) || {
        getTag: () => '', getMimeTypes: () => ['text/plain'], getRecordCount: () => 1,
        hasType: () => true, getPrimaryText: () => options.localText || '',
      };},
      setData: async payload => { writes.push(payload); changes++; },
    }),
  };
  const env = {
    pasteboard,
    util: {
      TextEncoder: class { encodeInto(s) { return Buffer.from(s, 'utf8'); } },
      Base64Helper: options.Base64Helper || class { decodeSync() { return new Uint8Array([0]); } },
    },
    hilog: { warn(...args) { logs.push(args); }, info(...args) { logs.push(args); } },
    audioConfigure: () => '{}', audioStatus: () => '{}', audioStop() {},
    RemoteFiles: class { setForeground() {} disconnect() {} dispose() {} },
    displayStatus: () => '', displayErrorText: s => s,
    setInterval: () => 1, clearInterval() {},
    JSON, Math, Number, String, Date, Buffer,
  };
  if (options.image) env.image = options.image;
  const { AdvancedClient } = vm.runInNewContext(
    stripTypeScriptTypes(source + '\n({AdvancedClient})'), env);
  const client = new AdvancedClient(async command => {
    calls.push(command);
    if (options.replies && options.replies[command.event.action]) return JSON.stringify(options.replies[command.event.action]);
    if (command.event.action === 'status') return JSON.stringify({ incomingVersion: options.replies?.peek?.version });
    return JSON.stringify({ sent: true, sentMessages: 1, totalMessages: 1 });
  }, () => options.mac === true, options.allowed, () => options.windows === true);
  return { client, calls, writes, logs };
}

test('Mac local push allows >30 KiB up to the 1 MiB cap while Windows keeps the 30 KiB contract', async () => {
  const text = 'a'.repeat(40 * 1024);
  const mac = load({ mac: true, localText: text });
  const ok = await mac.client.pushLocalClipboardNow(true);
  assert.equal(ok.ok, true);
  assert.equal(mac.calls.length, 1);
  assert.equal(mac.calls[0].event.action, 'send');
  assert.equal(mac.calls[0].event.richOffer, true);

  const win = load({ mac: false, localText: text });
  const rejected = await win.client.pushLocalClipboardNow(false);
  assert.equal(rejected.ok, false);
  assert.equal(win.calls.length, 0);
  assert.match(rejected.message, /超过上限/);

  const hard = load({ mac: true, localText: 'a'.repeat(1024 * 1024 + 1) });
  assert.equal((await hard.client.pushLocalClipboardNow(true)).ok, false);
  assert.equal(hard.calls.length, 0);
});

test('Mac manual capture and text push keep the larger chunked budget but reject NUL and over-cap', async () => {
  const text = '中'.repeat(12000);
  const mac = load({ mac: true, localText: text });
  await mac.client.captureLocalClipboard();
  assert.equal(mac.client.view.clipHasDraft, true);
  assert.equal(mac.client.view.clipDraftBytes, Buffer.byteLength(text));
  mac.client.draft = text;
  await mac.client.sendLocalClipboard();
  assert.equal(mac.calls.at(-1).event.text, text);
  const pushed = await mac.client.pushClipboardText(text, true);
  assert.equal(pushed.ok, true);
  assert.equal(mac.calls.at(-1).event.richOffer, true);

  const nul = load({ mac: true, localText: 'a\u0000b' });
  assert.equal((await nul.client.pushClipboardText('a\u0000b')).ok, false);
  const huge = load({ mac: true, localText: 'a'.repeat(1024 * 1024 + 1) });
  assert.equal((await huge.client.pushClipboardText('a'.repeat(1024 * 1024 + 1))).ok, false);
});

test('remote >30 KiB text applies through ETS while over-cap and NUL are refused before acknowledgement', async () => {
  const text = 'b'.repeat(64 * 1024);
  const ok = load({
    mac: true,
    replies: { peek: { version: 3, format: 'text', text, textBytes: text.length }, applied: { localPasteboardApplied: true } },
  });
  await ok.client.applyRemoteClipboard();
  assert.equal(ok.writes.length, 1);
  assert.equal(ok.writes[0].type, 'text/plain');
  assert.equal(ok.writes[0].value, text);
  assert.deepEqual(ok.calls.map(c => c.event.action), ['peek', 'applied']);

  const over = load({
    mac: true,
    replies: { peek: { version: 4, format: 'text', text: 'c'.repeat(1024 * 1024 + 1), textBytes: 1024 * 1024 + 1 } },
  });
  await over.client.applyRemoteClipboard();
  assert.equal(over.writes.length, 0);
  assert.deepEqual(over.calls.map(c => c.event.action), ['peek']);
  assert.match(over.client.view.clipText, /未应用/);

  const nul = load({
    mac: true,
    replies: { peek: { version: 5, format: 'text', text: 'x\u0000y', textBytes: 3 } },
  });
  await nul.client.applyRemoteClipboard();
  assert.equal(nul.writes.length, 0);
  assert.deepEqual(nul.calls.map(c => c.event.action), ['peek']);
});

test('Mac HTML and PNG rich content apply to the system pasteboard and acknowledge only after success', async () => {
  const html = load({
    mac: true,
    replies: { peek: { version: 6, format: 'html', text: '', html: '<b>富文本</b>', textBytes: 15 }, applied: { localPasteboardApplied: true } },
  });
  await html.client.applyRemoteClipboard();
  assert.deepEqual(html.writes.map(w => w.type), ['text/html']);
  assert.equal(html.writes[0].value, '<b>富文本</b>');
  assert.deepEqual(html.calls.map(c => c.event.action), ['peek', 'applied']);

  let released = 0;
  let sourceReleased = 0;
  const image = {
    PixelMapFormat:{RGBA_8888:3},
    createImageSource: buffer => ({
      getImageInfo:async()=>({mimeType:'image/png',size:{width:100,height:100}}),
      createPixelMap: async () => ({ buffer, release: async () => { released++; },
        getPixelBytesNumber:()=>40000,getImageInfo:async()=>({size:{width:100,height:100}}) }),
      release: async () => { sourceReleased++; },
    }),
  };
  const Base64Helper = class { decodeSync() { return new Uint8Array([0x89, 0x50, 0x4e, 0x47]); } };
  const png = load({
    mac: true,
    image, Base64Helper,
    replies: { peek: { version: 7, format: 'png', text: '', dataBase64: 'iVBORw==', textBytes: 4 }, applied: { localPasteboardApplied: true } },
  });
  png.client.foreground = true;
  await png.client.applyRemoteClipboard();
  assert.deepEqual(png.writes.map(w => w.type), ['pixelMap']);
  assert.equal(released, 1);
  assert.equal(sourceReleased, 1);
  assert.deepEqual(png.calls.map(c => c.event.action), ['peek', 'status', 'applied']);
  assert.equal(png.writes[0].property.shareOption, 1);
  assert.equal(png.writes[0].property.tag, 'UUHarmony.remoteClipboard');
});

test('unsupported RTF or failed image decode does not overwrite the local pasteboard or acknowledge', async () => {
  const rtf = load({
    mac: true,
    replies: { peek: { version: 8, format: 'rtf', text: '', dataBase64: 'e1xydGYx', textBytes: 7 } },
  });
  await rtf.client.applyRemoteClipboard();
  assert.equal(rtf.writes.length, 0);
  assert.deepEqual(rtf.calls.map(c => c.event.action), ['peek']);
  assert.match(rtf.client.view.clipText, /未应用/);

  const broken = load({
    mac: true,
    image: { createImageSource: () => ({ createPixelMap: async () => { throw new Error('decode'); }, release: async () => {} }) },
    Base64Helper: class { decodeSync() { return new Uint8Array([1, 2]); } },
    replies: { peek: { version: 9, format: 'png', text: '', dataBase64: 'AQI=', textBytes: 2 } },
  });
  await broken.client.applyRemoteClipboard();
  assert.equal(broken.writes.length, 0);
  assert.deepEqual(broken.calls.map(c => c.event.action), ['peek']);
});

test('auto sync applies remote rich content only after pasteboard write and keeps echo tracking clean', async () => {
  const html = load({
    mac: true,
    replies: {
      peek: { version: 10, format: 'html', text: '', html: '<i>auto</i>', textBytes: 11 },
      applied: { localPasteboardApplied: true },
    },
  });
  html.client.autoClipboardEnabled = true;
  html.client.foreground = true;
  await html.client.autoApplyRemote();
  assert.deepEqual(html.writes.map(w => w.type), ['text/html']);
  assert.deepEqual(html.calls.map(c => c.event.action), ['peek', 'applied']);
  assert.equal(html.client.appliedVersion, 10);
  assert.equal(html.client.lastRemoteText, '');

  const over = load({
    mac: true,
    replies: { peek: { version: 11, format: 'png', text: '', dataBase64: 'x'.repeat(1024 * 1024 * 2 + 1), textBytes: 1 } },
  });
  over.client.autoClipboardEnabled = true;
  over.client.foreground = true;
  await over.client.autoApplyRemote();
  assert.equal(over.writes.length, 0);
  assert.deepEqual(over.calls.map(c => c.event.action), ['peek']);
  assert.equal(over.client.appliedVersion, 0);
});

test('image size, MIME, cancellation and decoder failures never commit or acknowledge untrusted data',async()=>{
  for(const mode of ['dimensions','area','mime','decode','overflow','revoke','watch','stale','ok']){
    let allowed=true,decodes=0,release=0;
    const size=mode==='dimensions'?{width:8193,height:1}:mode==='area'?{width:5000,height:5000}:{width:2,height:2};
    const image={PixelMapFormat:{RGBA_8888:3},createImageSource:()=>({
      getImageInfo:async()=>({size,mimeType:mode==='mime'?'image/gif':'image/jpeg'}),
      release:async()=>{release++;},
      createPixelMap:async opts=>{
        decodes++;
        assert.equal(opts.index,0);
        if(mode==='decode')throw Error('bad image');
        if(mode==='watch')allowed=false;
        if(mode==='revoke')await sample.client.disableClipboard();
        return {
          getPixelBytesNumber:()=>mode==='overflow'?64*1024*1024:16,
          getImageInfo:async()=>({size:mode==='stale'?{width:9,height:7}:size}),
          release:async()=>{release++;}
        };
      }
    })};
    const sample=load({mac:true,image,allowed:()=>allowed,
      replies:{peek:{version:22,format:'jpeg',dataBase64:'/9j/',hasFallback:true}}});
    await sample.client.applyRemoteClipboard();
    const actions=sample.calls.map(c=>c.event.action);
    assert.equal(decodes,['dimensions','area','mime'].includes(mode)?0:1,mode);
    assert.equal(release,decodes&&mode!=='decode'?2:1,mode);
    assert.equal(sample.writes.length,mode==='ok'?1:0,mode);
    assert.equal(actions.includes('applied'),mode==='ok',mode);
    assert.equal(actions.includes('fallback'),!['watch','revoke','ok'].includes(mode),mode);
  }
});

test('clipboard role checks precede all OS reads and a stale peek cannot write after disable',async()=>{
  let reads=0;
  const blocked=load({mac:true,allowed:()=>false,onRead:()=>reads++});
  blocked.client.autoClipboardEnabled=true;
  await blocked.client.captureLocalClipboard();
  await blocked.client.pushLocalClipboardNow();
  await blocked.client.autoPushLocal();
  await blocked.client.autoApplyRemote();
  assert.equal(reads,0);
  assert.equal(blocked.calls.length,0);
  const sample=load({mac:true,replies:{peek:{version:23,text:'late'}}});
  const pending=sample.client.applyRemoteClipboard();
  await sample.client.disableClipboard();
  await pending;
  assert.equal(sample.writes.length,0);
  assert.deepEqual(sample.calls.map(c=>c.event.action),['peek','disable']);
  const win=load({replies:{peek:{version:24,text:'x'.repeat(30721)}}});
  await win.client.applyRemoteClipboard();
  assert.equal(win.writes.length,0);
});

function screenshot(options = {}) {
  const size = {width: 2, height: 2};
  const image = {
    PixelMapFormat: {RGBA_8888: 3},
    createImageSource: () => ({
      getImageInfo: async () => ({mimeType: 'image/png', size}),
      createPixelMap: async () => {
        await options.duringDecode?.();
        return {getPixelBytesNumber: () => 16, getImageInfo: async () => ({size}), release() {}};
      },
      release() {},
    }),
  };
  const replies = {peek: {version: 31, format: 'png', dataBase64: 'iVBORw=='}, ...options.replies};
  return load({...options, mac: !options.windows, image, replies});
}

test('Windows receives a pure image once, skips native composites, and image opt-out preserves text', async () => {
  const win=screenshot({windows:true});
  await win.client.applyRemoteClipboard();
  await win.client.applyRemoteClipboard();
  assert.equal(win.writes.length,1);
  assert.equal(win.client.view.writeOk,1);
  assert.equal(win.writes[0].property.tag,'UUHarmony.remoteClipboard');
  assert.ok(win.calls.every(c=>c.event.imageSync===true));
  for(const extra of ['PowerPoint 12.0 Internal Shapes','WPS Presentation','HTML Format','Rich Text Format']){
    const local=screenshot({windows:true,types:()=>['image/png',extra]});
    await local.client.applyRemoteClipboard();
    assert.equal(local.writes.length,0);
    assert.equal(local.client.view.writeSkip,1);
    assert.equal(local.logs.at(-1).at(-1),'skip_board_protected');
    assert.ok(!JSON.stringify(local.logs).includes(extra));
    assert.equal(local.calls.at(-1).event.action,'discard');
  }
  const off=screenshot({windows:true});
  const saved=[];
  off.client.configureImageSync(true,async value=>{saved.push(value);return true;});
  await off.client.setImageSync(false);
  await off.client.applyRemoteClipboard();
  assert.equal(off.writes.length,0);
  assert.deepEqual(saved,[false]);
  const plain=load({windows:true,replies:{peek:{version:32,format:'text',text:'normal'}}});
  plain.client.configureImageSync(false,async()=>true);
  await plain.client.applyRemoteClipboard();
  assert.deepEqual(plain.writes.map(w=>w.value),['normal']);
  assert.ok(plain.calls.every(c=>c.event.imageSync===false));
  const harmony=screenshot({windows:true});
  harmony.client.windowsTarget=()=>false;
  await harmony.client.applyRemoteClipboard();
  assert.equal(harmony.writes.length,0);
});

test('PPT, WPS and unknown local objects survive automatic and manual PNG receipt without a payload read', async () => {
  for (const types of [['pixelMap','text/html'], ['image/png','application/x-wps-presentation'],
    ['com.microsoft.PowerPoint.Slide.12'], ['image/svg+xml','image/jpeg'], ['text/rtf'], ['private/unknown']]) {
    for (const automatic of [true,false]) {
      let reads=0, decodes=0;
      const sample=screenshot({types:()=>types,onRead:()=>reads++,duringDecode:()=>decodes++});
      sample.client.autoClipboardEnabled=automatic;
      await sample.client.applyClipboard(automatic);
      assert.equal(reads+decodes,0);
      assert.equal(sample.writes.length,0);
      assert.deepEqual(sample.calls.map(c=>c.event.action),['peek','discard']);
      assert.equal(sample.calls[1].event.version,31);
    }
  }
  const denied=screenshot({types(){throw Error('unavailable');}});
  await denied.client.applyRemoteClipboard();
  assert.equal(denied.writes.length,0);
});

test('new local copy, superseding remote offer, or image toggle during decode invalidates the PNG without a text fallback', async () => {
  for (const mode of ['local','remote','toggle']) {
    let change=1;
    const sample=screenshot({
      change:()=>change,
      replies:mode==='remote'?{status:{incomingVersion:32}}:{},
      async duringDecode(){
        if(mode==='local')change++;
        if(mode==='toggle'){
          await sample.client.setImageSync(false);
          await sample.client.setImageSync(true);
        }
      },
    });
    await sample.client.applyRemoteClipboard();
    assert.equal(sample.writes.length,0,mode);
    assert.ok(!sample.calls.some(c=>['applied','fallback'].includes(c.event.action)),mode);
  }
});

test('ack retries do not rewrite an image and later tagged local text cannot be pushed back', async () => {
  const sample=screenshot({replies:{applied:{error:'advanced_queue_limit'}}});
  sample.client.autoClipboardEnabled=true;
  await sample.client.autoApplyRemote();
  await sample.client.autoApplyRemote();
  await sample.client.autoPushLocal();
  assert.equal(sample.writes.length,1);
  assert.equal(sample.calls.filter(c=>c.event.action==='applied').length,2);
  assert.ok(!sample.calls.some(c=>c.event.action==='send'));

  const text=load({mac:true,replies:{peek:{version:1,format:'text',text:'remote'}}});
  await text.client.applyRemoteClipboard();
  assert.equal(text.writes[0].getTag(),'UUHarmony.remoteClipboard');
  text.client.clearClipboardCache();
  text.client.autoClipboardEnabled=true;
  await text.client.autoPushLocal();
  await text.client.captureLocalClipboard();
  assert.equal(text.client.view.clipHasDraft,false);
  assert.equal((await text.client.pushLocalClipboardNow()).ok,false);
  assert.ok(!text.calls.some(c=>c.event.action==='send'));
});

test('a local Office text preview never becomes an outgoing paste or automatic text event',async()=>{
  for(const types of [['text/plain','image/png'],['text/plain','text/rtf','application/x-wps'],
     ['text/plain','image/svg+xml'],['text/plain','application/vnd.ms-powerpoint'],['text/plain']]){
    let reads=0;
    const data={getTag:()=>'',getRecordCount:()=>types.length===1?2:1,getMimeTypes:()=>types,
      hasType:t=>types.includes(t),getPrimaryText:()=>{reads++;return 'preview';}};
    const sample=load({mac:true,data});
    sample.client.autoClipboardEnabled=true;
    await sample.client.autoPushLocal();
    await sample.client.captureLocalClipboard();
    assert.equal((await sample.client.pushLocalClipboardNow()).ok,false);
    assert.equal(reads,0);
    assert.equal(sample.calls.length,0);
  }
});

test('a fresh remote object blocks the old local text on the very first poll until a real new copy',async()=>{
  let change=4;
  const sample=load({mac:true,change:()=>change,localText:'local text',
    replies:{status:{remoteRevision:6,persistent:true,incomingAvailable:false}}});
  sample.client.autoClipboardEnabled=true;
  await sample.client.autoTick();
  assert.deepEqual(sample.calls.map(c=>c.event.action),['status']);
  assert.equal(sample.client.pastePrefersRemote('old'),true);
  change++;
  sample.client.autoLastRead=0;
  await sample.client.autoTick();
  assert.equal(sample.calls.at(-1).event.action,'send');
  assert.equal(sample.calls.at(-1).event.expectedRemoteRevision,6);
});

test('a Ctrl+V racing the next status poll keeps the freshly copied host object',async()=>{
  const sample=load({replies:{send:{error:'stale_clipboard_read'}}});
  sample.client.autoClipboardEnabled=true;
  const result=await sample.client.pushClipboardText('older text');
  assert.equal(sample.calls[0].event.expectedRemoteRevision,0);
  assert.equal(result.ok,true); // forward the native paste key
  assert.equal(sample.client.lastSyncedClipboardText,'');
  sample.client.markClipboardSynced('lines\nnormalized');
  assert.equal(sample.client.pastePrefersRemote('lines\r\nnormalized'),true);
});

test('image switch persists through a new client, blocks PNG and leaves long plain text usable',async()=>{
  const prefsSource=fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages/RemotePreferences.ets'),'utf8')
    .replace(/^import .*$/gm,'').replace(/^export /gm,'');
  const values=new Map();let flushes=0;
  const preferences={getPreferencesSync:()=>({getSync:(k,d)=>values.get(k)??d,
    putSync:(k,v)=>values.set(k,v),flush:async()=>{flushes++;}})};
  const Prefs=vm.runInNewContext(stripTypeScriptTypes(prefsSource+'\nRemotePreferences'),{preferences});
  const first=new Prefs({});
  assert.equal(first.loadClipboardImageSync(),true);
  const a=screenshot();
  a.client.configureImageSync(first.loadClipboardImageSync(),v=>first.saveClipboardImageSync(v));
  await a.client.setImageSync(false);
  assert.equal(a.calls[0].event.action,'status');
  assert.equal(a.calls[0].event.imageSync,false);
  assert.equal(flushes,1);
  const second=new Prefs({});
  assert.equal(second.loadClipboardImageSync(),false);
  let decodes=0;
  const sample=screenshot({duringDecode:()=>decodes++});
  sample.client.configureImageSync(second.loadClipboardImageSync(),v=>second.saveClipboardImageSync(v));
  await sample.client.listenClipboard();
  await sample.client.applyRemoteClipboard();
  assert.equal(sample.writes.length+decodes,0);
  assert.ok(sample.calls.every(c=>c.event.imageSync===false));
  assert.equal(sample.calls[0].event.action,'listen');
  const text='字'.repeat(12000);
  const plain=load({mac:true,replies:{peek:{version:4,format:'text',text}}});
  plain.client.configureImageSync(second.loadClipboardImageSync(),v=>second.saveClipboardImageSync(v));
  plain.client.autoClipboardEnabled=true;
  await plain.client.autoApplyRemote();
  assert.equal(plain.writes[0].value,text);
  assert.ok((await plain.client.pushClipboardText('plain')).ok);
  assert.ok(plain.calls.every(c=>c.event.imageSync===false));
  assert.match(fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages/AdvancedPanel.ets'),'utf8'),/剪贴板图片同步/);
});

test('clipboard and decoder errors never expose payloads in logs or UI status',async()=>{
  const secret='fake-sensitive-clipboard-data';
  const sample=load({mac:true,onRead(){throw Object.assign(Error(secret),{code:201});},
    replies:{peek:{version:3,format:'text',text:secret}}});
  sample.client.autoClipboardEnabled=true;
  await sample.client.autoPushLocal();
  await sample.client.autoApplyRemote();
  assert.equal(sample.logs.length,2);
  assert.match(sample.logs[0][2],/clipboard_auto_read_failed/);
  assert.equal(sample.logs[1].at(-1),'write_ok');
  assert.ok(!JSON.stringify([sample.logs,sample.client.view]).includes(secret));
  const png=screenshot({duringDecode:()=>{throw Error(secret);}});
  await png.client.applyRemoteClipboard();
  assert.equal(png.client.view.writeFail,1);
  assert.deepEqual(png.logs.map(line=>line.at(-1)),['decode_fail','write_fail']);
  assert.ok(!JSON.stringify([png.logs,png.client.view]).includes(secret));
  assert.ok(!JSON.stringify([png.logs,png.client.view]).includes('iVBORw=='));
});

test('Rust protocol keeps shared hard caps, named rich formats and the legacy case split', () => {
  const rust = name => fs.readFileSync(path.join(__dirname, '../rust/src', name), 'utf8');
  const clipboard = rust('clipboard.rs');
  const rich = rust('clipboard_rich.rs');
  const protocol = rust('clipboard_protocol.rs');
  assert.match(clipboard, /pub const MAX_TEXT:usize=30\*1024;/);
  assert.match(clipboard, /pub const MAX_CLIPBOARD_BYTES:usize=1024\*1024;/);
  assert.match(clipboard, /rich_offer=mac/);
  assert.match(clipboard, /if rich_offer\{let offer=self\.rich\.offer_any_host/);
  assert.match(clipboard, /else\{out\.push\(\(1,crate::wire::envelope\(id,21,&text::text_request\(id,s\)\)\)\);\}/);
  assert.match(protocol, /MAX_CLIPBOARD_BYTES/);
  assert.match(rich, /const MAX_BLOCKS:usize=64;/);
  assert.match(rich, /REASSEMBLY_TIMEOUT/);
  assert.match(rich, /"public\.html"/);
  assert.match(rich, /"public\.rtf"/);
  assert.match(rich, /"public\.png"/);
  assert.match(rich, /"public\.jpeg"/);
  assert.match(rich, /"public\.tiff"/);
  assert.match(rich, /switch_to_next/);
});

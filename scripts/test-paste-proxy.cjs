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

test('module.json5 keeps no READ_PASTEBOARD ACL', () => {
  const manifest = fs.readFileSync(path.join(__dirname, '../entry/src/main/module.json5'), 'utf8');
  assert.equal(manifest.includes('READ_PASTEBOARD'), false);
});

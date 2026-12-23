const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const vm = require('node:vm');

function loadTs(relPath) {
  const fullPath = path.join(__dirname, '..', relPath);
  const src = fs.readFileSync(fullPath, 'utf8')
    .replace(/^import .*\r?\n/gm, '')
    .replace(/^export /gm, '');
  const code = stripTypeScriptTypes(src) + `
  ({
    winCursorToPointerStyle,
    isValidCursorShape,
    cursorMatchesScreen,
    mobileCursorLayout,
    pcCustomCursorSize,
    shouldApplyPcCursor,
  });`;
  return vm.runInNewContext(code);
}

const model = loadTs('entry/src/main/ets/pages/RemoteCursorModel.ts');

test('maps Win32 IDC_* cursor types to HarmonyOS PointerStyle values', () => {
  assert.equal(model.winCursorToPointerStyle(32512), 0);  // IDC_ARROW -> DEFAULT
  assert.equal(model.winCursorToPointerStyle(32513), 26); // IDC_IBEAM -> TEXT_CURSOR
  assert.equal(model.winCursorToPointerStyle(32514), 42); // IDC_WAIT -> LOADING
  assert.equal(model.winCursorToPointerStyle(32515), 13); // IDC_CROSS -> CROSS
  assert.equal(model.winCursorToPointerStyle(32642), 12); // IDC_SIZENWSE
  assert.equal(model.winCursorToPointerStyle(32643), 11); // IDC_SIZENESW
  assert.equal(model.winCursorToPointerStyle(32644), 22); // IDC_SIZEWE
  assert.equal(model.winCursorToPointerStyle(32645), 23); // IDC_SIZENS
  assert.equal(model.winCursorToPointerStyle(32646), 21); // IDC_SIZEALL
  assert.equal(model.winCursorToPointerStyle(32648), 15); // IDC_NO
  assert.equal(model.winCursorToPointerStyle(32649), 19); // IDC_HAND
  assert.equal(model.winCursorToPointerStyle(32650), 43); // IDC_APPSTARTING
  assert.equal(model.winCursorToPointerStyle(32651), 20); // IDC_HELP
  assert.equal(model.winCursorToPointerStyle(99999), 0);  // unknown -> DEFAULT
});

test('validates cursor shapes with PNG or non-zero cursorType', () => {
  assert.equal(model.isValidCursorShape(undefined), false);
  assert.equal(model.isValidCursorShape({
    revision: 1, hash: 'abcd', cursorType: 0, width: 32, height: 32, hotX: 0, hotY: 0,
  }), false);
  assert.equal(model.isValidCursorShape({
    revision: 1, hash: 'abcd', cursorType: 32513, width: 0, height: 0, hotX: 0, hotY: 0,
  }), true);
  assert.equal(model.isValidCursorShape({
    revision: 2, hash: 'ef01', cursorType: 32512, width: 32, height: 32, hotX: 9, hotY: 9, pngBase64: 'iVBORw0KGgo=',
  }), true);
});

test('computes mobile cursor layout with hotspot scaling and large cursor cap', () => {
  const ibeam = {
    revision: 1, hash: 'h1', cursorType: 32513, width: 32, height: 32, hotX: 8, hotY: 9, pngBase64: 'AAA=',
  };
  const layout1 = model.mobileCursorLayout(ibeam, 1.0, 0);
  assert.equal(layout1.widthVp, 32);
  assert.equal(layout1.heightVp, 32);
  assert.equal(layout1.hotXvp, 8);
  assert.equal(layout1.hotYvp, 9);
  assert.equal(layout1.dataUri, 'data:image/png;base64,AAA=');

  const layoutZoom = model.mobileCursorLayout(ibeam, 1.25, 0);
  assert.equal(layoutZoom.widthVp, 40);
  assert.equal(layoutZoom.hotXvp, 10);
  assert.equal(layoutZoom.hotYvp, 11.3);

  const large = {
    revision: 2, hash: 'h2', cursorType: 0, width: 96, height: 96, hotX: 48, hotY: 24, pngBase64: 'BBB=',
  };
  const capped = model.mobileCursorLayout(large, 1.0, 0);
  assert.equal(capped.widthVp, 48);
  assert.equal(capped.heightVp, 48);
  assert.equal(capped.hotXvp, 24);
  assert.equal(capped.hotYvp, 12);

  // Screen mismatch returns undefined
  const otherScreen = {
    revision: 3, hash: 'h3', cursorType: 32512, width: 32, height: 32, hotX: 0, hotY: 0, pngBase64: 'CCC=', screenId: 2,
  };
  assert.equal(model.mobileCursorLayout(otherScreen, 1.0, 1), undefined);
  assert.ok(model.mobileCursorLayout(otherScreen, 1.0, 2));
});

test('scales PC custom cursor size and hotspot for HiDPI displays within 256px cap', () => {
  const matebook = model.pcCustomCursorSize(32, 32, 8, 9, 1.9);
  assert.equal(matebook.width, 61);
  assert.equal(matebook.height, 61);
  assert.equal(matebook.focusX, 15);
  assert.equal(matebook.focusY, 17);

  const normal = model.pcCustomCursorSize(32, 32, 0, 0, 1.0);
  assert.equal(normal.width, 32);
  assert.equal(normal.height, 32);
  assert.equal(normal.focusX, 0);
  assert.equal(normal.focusY, 0);

  const capped = model.pcCustomCursorSize(128, 128, 64, 32, 3.0);
  assert.equal(capped.width, 256);
  assert.equal(capped.height, 256);
  assert.equal(capped.focusX, 128);
  assert.equal(capped.focusY, 64);
});

test('gates PC native cursor application strictly', () => {
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, false, false, false, false, false, true, true), true);
  assert.equal(model.shouldApplyPcCursor(false, true, true, false, false, false, false, false, false, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, false, true, false, false, false, false, false, false, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, true, false, false, false, false, false, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, true, false, false, false, false, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, false, true, false, false, false, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, false, false, true, false, false, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, false, false, false, true, false, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, false, false, false, false, true, true, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, false, false, false, false, false, false, true), false);
  assert.equal(model.shouldApplyPcCursor(true, true, true, false, false, false, false, false, false, true, false), false);
});

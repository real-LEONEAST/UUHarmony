const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/DisplayModel.ts'), 'utf8');
const code = stripTypeScriptTypes(source.replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '') + `
({ screenTypeLabel, dpiScaleText, uniqueResolutions, screenResolutionCount, screenMetaText,
  sortedResolutions, isResolutionSupportedByScreen, evaluateFollowLocalDisplay, resolutionModeOptions,
  dpiOptions, hasDisplayResolutionOptions, hasDisplayDpiOptions, validateDisplayModeRequest,
  displayErrorText, displayStatus, inventoryReadOnly, currentFrameReady, isPhysicalScreen, isMacSupportedScreen, macScreenRows, resolutionTierKey,
  superScreenActive, superScreenPending, superScreenErrorText, superScreenStatus });
`);
const M = vm.runInNewContext(code, {});

const screen = overrides => ({ id: 1, name: 'Monitor', primary: false,
  native: { width: 1920, height: 1080 }, videoTrackIndex: 0, ...overrides });

test('screenTypeLabel maps 0/1/2 and rejects unknown or missing values', () => {
  assert.equal(M.screenTypeLabel(0), '物理屏');
  assert.equal(M.screenTypeLabel(1), '虚拟屏');
  assert.equal(M.screenTypeLabel(2), '超级屏');
  assert.equal(M.screenTypeLabel(null), '');
  assert.equal(M.screenTypeLabel(undefined), '');
  assert.equal(M.screenTypeLabel(3), '');
  assert.equal(M.screenTypeLabel(-1), '');
});

test('dpiScaleText prefers currentDpi then falls back to dpr', () => {
  assert.equal(M.dpiScaleText(screen({ dpiScale: { currentDpi: 150, recommendedDpi: 125 } })), '150%');
  assert.equal(M.dpiScaleText(screen({ dpiScale: { currentDpi: 175 }, dpr: 2 })), '175%');
  assert.equal(M.dpiScaleText(screen({ dpr: 1.5 })), '150%');
  assert.equal(M.dpiScaleText(screen({ dpr: 1.25 })), '125%');
  assert.equal(M.dpiScaleText(screen({ dpiScale: { currentDpi: 0 }, dpr: 0 })), '');
  assert.equal(M.dpiScaleText(screen({ dpiScale: {}, dpr: NaN })), '');
  assert.equal(M.dpiScaleText(screen({})), '');
  assert.equal(M.dpiScaleText(screen({ dpiScale: null, dpr: null })), '');
});

test('uniqueResolutions dedupes by screen id plus logical and pixel dimensions', () => {
  const radii = screen({ id: 7, resolutions: [
    { width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280 },
    { width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280 },
    { width: 1600, height: 2560, logicalWidth: 1024, logicalHeight: 1638 },
    { width: 1600, height: 2560 },
  ] });
  assert.deepEqual([...M.uniqueResolutions(radii)].map(r => [r.logicalWidth ?? null, r.logicalHeight ?? null]),
    [[800, 1280], [1024, 1638], [null, null]]);
  radii.currentResolution=radii.resolutions[2];
  radii.resolutionType=4;
  const options=M.resolutionModeOptions(radii,null,true);
  assert.equal(options.length,2);
  assert.equal(M.resolutionModeOptions(radii,null,false).filter(o=>o.resolutionType===4).length,1);
  assert.equal(options.filter(o=>o.selected).length,1);
  assert.equal(options.find(o=>o.selected).logicalWidth,1024);
  assert.ok(options.every(o=>o.detail.includes(String(o.logicalWidth))));
  assert.equal(M.resolutionTierKey(radii, radii.resolutions[0]), '7|1600x2560|800x1280');
  assert.equal(M.resolutionTierKey(screen({ id: 8 }), radii.resolutions[0]), '8|1600x2560|800x1280');
});
test('uniqueResolutions dedupes by width x height and drops invalid sizes', () => {
  assert.equal(M.uniqueResolutions(screen({})).length, 0);
  const resolutions = [
    { width: 1920, height: 1080 }, { width: 1920, height: 1080 },
    { width: 1280, height: 720 }, { width: 0, height: 720 },
    { width: 1920, height: -1 }, { width: 1.5, height: 1080 },
    { width: 2560, height: 1600 },
  ];
  const unique = M.uniqueResolutions(screen({ resolutions }));
  assert.deepEqual([...unique].map(r => `${r.width}x${r.height}`), ['1920x1080', '1280x720', '2560x1600']);
  assert.equal(M.screenResolutionCount(screen({ resolutions })), 3);
  assert.equal(M.screenResolutionCount(screen({})), 0);
});

test('screenMetaText composes current resolution, orientation, type, primary, DPI and count', () => {
  const current = screen({ primary: true, screenType: 0, dpiScale: { currentDpi: 150 },
    currentResolution: { width: 1600, height: 2560 },
    resolutions: [{ width: 1600, height: 2560 }, { width: 1280, height: 720 }, { width: 1600, height: 2560 }] });
  assert.equal(M.screenMetaText(current), '1600 × 2560 · 竖屏 · 物理屏 · 主屏幕 · 150% · 2 档分辨率');

  assert.equal(M.screenMetaText(screen({ screenType: 1 })), '1920 × 1080 · 虚拟屏');
  assert.equal(M.screenMetaText(screen({ screenType: 2, dpr: 2 })), '1920 × 1080 · 超级屏 · 200%');
});

test('screenMetaText prefers a valid currentResolution and stays compatible with legacy rows', () => {
  assert.equal(M.screenMetaText(screen({ currentResolution: { width: 1280, height: 720 } })), '1280 × 720');
  assert.equal(M.screenMetaText(screen({ currentResolution: { width: 0, height: 0 } })), '1920 × 1080');
  assert.equal(M.screenMetaText(screen({ currentResolution: null })), '1920 × 1080');
  // Older payloads omit all new fields: only the native size is shown.
  assert.equal(M.screenMetaText({ id: 9, name: '', primary: false, native: { width: 800, height: 600 }, videoTrackIndex: -1 }), '800 × 600');
});

const withModes = overrides => screen({
  resolutions: [
    { width: 1280, height: 720 },
    { width: 1920, height: 1080 },
    { width: 2560, height: 1600 },
    { width: 1600, height: 900 },
    { width: 1280, height: 720 },
    { width: 0, height: 1080 },
  ],
  ...overrides,
});

test('sortedResolutions orders by area then width then height and stays unique', () => {
  const rows = M.sortedResolutions(withModes({}));
  assert.equal(rows.map(r => r.width + 'x' + r.height).join(','), '2560x1600,1920x1080,1600x900,1280x720');
  assert.equal(M.sortedResolutions(screen({})).length, 0);
  assert.equal(M.sortedResolutions(screen({ resolutions: [] })).length, 0);
});

test('isResolutionSupportedByScreen only accepts reported positive integer sizes', () => {
  const s = withModes({});
  assert.equal(M.isResolutionSupportedByScreen(s, 1920, 1080), true);
  assert.equal(M.isResolutionSupportedByScreen(s, 1600, 900), true);
  assert.equal(M.isResolutionSupportedByScreen(s, 1024, 768), false);
  assert.equal(M.isResolutionSupportedByScreen(s, 0, 1080), false);
  assert.equal(M.isResolutionSupportedByScreen(s, 1920.5, 1080), false);
  assert.equal(M.isResolutionSupportedByScreen(s, NaN, 1080), false);
});

test('evaluateFollowLocalDisplay reports supported, unknown and unsupported cases', () => {
  const s = withModes({ resolutionType: 2 });
  const ok = M.evaluateFollowLocalDisplay(s, { width: 1920, height: 1080 });
  assert.equal(ok.supported, true);
  assert.equal(ok.resolutionType, 2);
  assert.equal(ok.width, 1920);
  assert.equal(ok.height, 1080);

  for (const viewport of [null, undefined, { width: 0, height: 0 }, { width: 1.5, height: 2 }]) {
    const unknown = M.evaluateFollowLocalDisplay(s, viewport);
    assert.equal(unknown.supported, false);
    assert.equal(unknown.reason, 'local_size_unknown');
    assert.ok(unknown.message.includes('尺寸') || unknown.message.includes('屏幕'));
  }

  const unsupported = M.evaluateFollowLocalDisplay(s, { width: 3440, height: 1440 });
  assert.equal(unsupported.supported, false);
  assert.equal(unsupported.reason, 'unsupported_physical_resolution');
  assert.equal(unsupported.width, 3440);
  assert.ok(unsupported.message.includes('3440x1440'));
  assert.ok(unsupported.message.includes('超级屏'));
});

test('evaluateFollowLocalDisplay accepts any positive integer size on super and virtual screens', () => {
  const superScreen = withModes({ screenType: 2 });
  const virtualScreen = withModes({ screenType: 1 });
  for (const [target, viewport] of [
    [superScreen, { width: 3120, height: 2080 }],
    [superScreen, { width: 2848, height: 1320 }],
    [virtualScreen, { width: 2848, height: 1320 }],
    [virtualScreen, { width: 3120, height: 2080 }],
  ]) {
    const result = M.evaluateFollowLocalDisplay(target, viewport);
    assert.equal(result.supported, true, `${viewport.width}x${viewport.height}`);
    assert.equal(result.width, viewport.width);
    assert.equal(result.height, viewport.height);
    assert.equal(result.resolutionType, 2);
  }
  // Fractional viewport sizes are rounded to the nearest integer on virtual displays.
  const rounded = M.evaluateFollowLocalDisplay(superScreen, { width: 2847.6, height: 1319.5 });
  assert.equal(rounded.supported, true);
  assert.equal(rounded.width, 2848);
  assert.equal(rounded.height, 1320);
  // Out-of-range sizes stay unknown even on virtual displays.
  for (const viewport of [{ width: 0, height: 1080 }, { width: 32769, height: 1080 }, { width: NaN, height: 1080 }]) {
    assert.equal(M.evaluateFollowLocalDisplay(superScreen, viewport).supported, false);
  }
  // A physical screen still rejects a size missing from its resolution list.
  assert.equal(M.evaluateFollowLocalDisplay(withModes({ screenType: 0 }), { width: 2848, height: 1320 }).supported, false);
  assert.equal(M.evaluateFollowLocalDisplay(withModes({}), { width: 3120, height: 2080 }).supported, false);
});

test('resolutionModeOptions marks follow-local supported for super and virtual screens', () => {
  for (const screenType of [2, 1]) {
    const option = M.resolutionModeOptions(withModes({ screenType }), { width: 3120, height: 2080 })[0];
    assert.equal(option.key, 'followLocal');
    assert.equal(option.supported, true);
    assert.equal(option.detail, '3120x2080');
    assert.equal(option.width, 3120);
    assert.equal(option.height, 2080);
  }
  const physical = M.resolutionModeOptions(withModes({ screenType: 0 }), { width: 3120, height: 2080 })[0];
  assert.equal(physical.supported, false);
  assert.equal(physical.detail, '3120x2080·可能不支持');
});

test('resolutionModeOptions offers follow-local, follow-remote and sorted presets', () => {
  const s = withModes({ resolutionType: 4, currentResolution: { width: 1920, height: 1080 } });
  const options = M.resolutionModeOptions(s, { width: 1920, height: 1080 });
  const labels = options.map(o => o.label);
  assert.equal(labels[0], '跟随当前显示屏');
  assert.equal(labels[1], '跟随被控端');
  assert.equal(options[0].resolutionType, 2);
  assert.equal(options[0].supported, true);
  assert.equal(options[1].resolutionType, 3);
  const presets = options.filter(o => o.resolutionType === 4);
  assert.equal(presets.map(o => o.width + 'x' + o.height).join(','), '2560x1600,1920x1080,1600x900,1280x720');
  assert.equal(presets.filter(o => o.selected).length, 1);
  assert.equal(presets.find(o => o.selected).width, 1920);
  // follow-local selected flag reflects the reported resolutionType
  const follow = M.resolutionModeOptions(withModes({ resolutionType: 2 }), null)[0];
  assert.equal(follow.selected, true);
  assert.equal(follow.supported, false);
});

test('macScreenRows keeps known screen types and rejects unknown types', () => {
  const rows = [screen({ id: 1, screenType: 0 }), screen({ id: 2, screenType: 1 }), screen({ id: 3, screenType: 2 }), screen({ id: 4, screenType: null }), screen({ id: 5, screenType: 9 })];
  assert.deepEqual(M.macScreenRows(rows).map(s => s.id), [1, 2, 3]);
  assert.equal(M.isMacSupportedScreen(rows[0]), true);
  assert.equal(M.isMacSupportedScreen(rows[1]), true);
  assert.equal(M.isMacSupportedScreen(rows[2]), true);
  assert.equal(M.isPhysicalScreen(rows[0]), true);
  assert.equal(M.isPhysicalScreen(rows[1]), false);
  assert.equal(M.isPhysicalScreen(rows[2]), false);
  assert.equal(M.isPhysicalScreen(rows[3]), false);
  assert.equal(M.isPhysicalScreen(rows[4]), false);
  assert.equal(M.macScreenRows(undefined).length, 0);
});

test('Mac resolution options use only published logical and pixel tiers without follow modes or DPI', () => {
  const s = screen({
    resolutionType: 4,
    currentResolution: { width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280 },
    resolutions: [
      { width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280 },
      { width: 1280, height: 720, logicalWidth: 1280, logicalHeight: 720 },
    ],
  });
  const mac = M.resolutionModeOptions(s, { width: 1920, height: 1080 }, true);
  assert.equal(mac.length, 2);
  assert.ok(mac.every(o => o.resolutionType === 4));
  assert.equal(mac[0].logicalWidth, 800);
  assert.equal(mac[0].logicalHeight, 1280);
  assert.equal(mac.some(o => o.resolutionType === 2 || o.resolutionType === 3), false);
  assert.equal(M.resolutionModeOptions(screen({ resolutions: [] }), { width: 1920, height: 1080 }, true).length, 0);
  // Windows/HarmonyOS keep follow-local, follow-remote and all reported presets.
  const win = M.resolutionModeOptions(s, { width: 1920, height: 1080 });
  assert.equal(win[0].resolutionType, 2);
  assert.equal(win[1].resolutionType, 3);
  assert.equal(win.filter(o => o.resolutionType === 4).length, 2);
});

test('dpiOptions dedupes, sorts ascending and marks recommended and current', () => {
  const s = screen({ dpiScale: { currentDpi: 150, recommendedDpi: 125, dpis: [150, 100, 125, 150, 0, -1, 4.5, 10001] } });
  const options = M.dpiOptions(s);
  assert.equal(options.map(o => o.value).join(','), '100,125,150');
  assert.equal(options.map(o => o.recommended).join(','), 'false,true,false');
  assert.equal(options.map(o => o.selected).join(','), 'false,false,true');
  assert.ok(options[1].label.includes('推荐'));
  assert.equal(M.dpiOptions(screen({})).length, 0);
  assert.equal(M.dpiOptions(screen({ dpiScale: {} })).length, 0);
  assert.equal(M.dpiOptions(screen({ dpiScale: { dpis: [] } })).length, 0);
});

test('display option availability is false for empty HarmonyOS PC reports', () => {
  const empty = screen({ resolutions: [], dpiScale: null });
  assert.equal(M.hasDisplayResolutionOptions(empty), false);
  assert.equal(M.hasDisplayDpiOptions(empty), false);
  assert.equal(M.hasDisplayResolutionOptions(undefined), false);
  assert.equal(M.hasDisplayDpiOptions(undefined), false);
  assert.equal(M.hasDisplayResolutionOptions(withModes({})), true);
  assert.equal(M.hasDisplayDpiOptions(screen({ dpiScale: { dpis: [125, 175] } })), true);
  assert.equal(M.hasDisplayDpiOptions(screen({ dpiScale: { dpis: [] } })), false);
});

test('validateDisplayModeRequest requires an explicit non-negative integer screenId', () => {
  assert.equal(M.validateDisplayModeRequest({ screenId: 0, resolutionType: 4, width: 1920, height: 1080 }), null);
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, dpiScale: 150 }), null);
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, resolutionType: 2, width: 1920, height: 1080 }), null);
  for (const screenId of [undefined, null, -2, -1, 1.5, NaN, Infinity, '3']) {
    assert.equal(M.validateDisplayModeRequest({ screenId, dpiScale: 150 }), 'invalid_screen_id', String(screenId));
  }
  assert.equal(M.validateDisplayModeRequest({ screenId: 7 }), 'empty_display_mode_request');
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, resolutionType: 5 }), 'invalid_resolution_type');
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, resolutionType: 4, width: 0, height: 1080 }), 'invalid_resolution_width');
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, resolutionType: 4, width: 1920, height: 0 }), 'invalid_resolution_height');
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, dpiScale: 0 }), 'invalid_dpi_scale');
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, dpiScale: 20000 }), 'invalid_dpi_scale');
});

const displayState = overrides => ({
  screens: [], inventoryReceived: true, inventoryGeneration: 1, displayEpoch: 0,
  displayPending: false, inputBlocked: false, videoFrameObserved: false, resolutionMatched: false,
  screenBlocker: '', privacy: { supported: false, blocker: '' }, ...overrides,
});

test('displayStatus and error text describe Mac fallback and unpublished resolution failures', () => {
  assert.ok(M.displayErrorText('resolution_not_published').includes('保持原分辨率'));
  assert.ok(M.displayErrorText('mac_dpi_unsupported').includes('Mac'));
  assert.ok(M.displayErrorText('mac_resolution_tier_required').includes('档位'));
  assert.ok(M.displayErrorText('mac_logical_size_required').includes('保持原分辨率'));
  const fallback = M.displayStatus(displayState({ screenFallback: { screenId: 0, requestedScreen: 7, reason: 'screen_switch_report_or_frame_timeout' } }));
  assert.ok(!fallback.includes('已回退'));
  assert.ok(fallback.includes('回退'));
  assert.ok(fallback.includes('主屏幕'));
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, resolutionType: 4, width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280 }), null);
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, resolutionType: 4, width: 1600, height: 2560, logicalWidth: 0, logicalHeight: 1280 }), 'invalid_logical_width');
  assert.equal(M.validateDisplayModeRequest({ screenId: 7, resolutionType: 4, width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 40000 }), 'invalid_logical_height');
});

test('superScreenActive trusts the reported inventory and clears after a quit reply', () => {
  assert.equal(M.superScreenActive(undefined), false);
  assert.equal(M.superScreenActive(displayState({})), false);
  assert.equal(M.superScreenActive(displayState({ superScreenActive: true })), true);
  assert.equal(M.superScreenActive(displayState({ superScreenActive: false })), false);
  assert.equal(M.superScreenActive(displayState({ superScreen: { state: 'ok', enter: true } })), true);
  assert.equal(M.superScreenActive(displayState({ superScreenActive: false, superScreen: { state: 'ok', enter: true } })), false);
  assert.equal(M.superScreenActive(displayState({ superScreenActive: true, superScreen: { state: 'ok', enter: false } })), false);
  assert.equal(M.superScreenActive(displayState({ superScreen: { state: 'ok', enter: false } })), false);
  assert.equal(M.superScreenActive(displayState({ superScreen: { state: 'error', enter: true } })), false);
});

test('superScreenPending only matches the protocol pending state', () => {
  assert.equal(M.superScreenPending(undefined), false);
  assert.equal(M.superScreenPending(displayState({})), false);
  assert.equal(M.superScreenPending(displayState({ superScreen: { state: 'pending' } })), true);
  assert.equal(M.superScreenPending(displayState({ superScreen: { state: 'ok' } })), false);
});

test('superScreenErrorText covers capacity, protocol and confirmation failures', () => {
  assert.equal(M.superScreenErrorText('super_screen_pending'), '超级屏正在切换，请稍候。');
  assert.equal(M.superScreenErrorText('display_change_in_progress'), '正在切换显示器或显示设置，请稍候再操作超级屏。');
  assert.equal(M.superScreenErrorText('super_screen_already_active'), '超级屏已启用，无需重复进入。');
  assert.equal(M.superScreenErrorText('super_screen_not_active'), '当前没有已启用的超级屏。');
  assert.equal(M.superScreenErrorText('explicit_super_screen_confirmation_required'), '请先确认再切换超级屏。');
  assert.equal(M.superScreenErrorText('text_channel_not_open'), '画面设置通道尚未就绪，请稍后重试。');
  assert.equal(M.superScreenErrorText('super_screen_capability_required'), '电脑端暂不支持超级屏。');
  assert.equal(M.superScreenErrorText('super_screen_rejected', 7), '电脑拒绝了超级屏切换（错误码 7）。');
  assert.equal(M.superScreenErrorText('super_screen_rejected', 0), '电脑拒绝了超级屏切换，请更新后重试。');
  assert.equal(M.superScreenErrorText('unknown_code'), '超级屏切换未完成：unknown_code');
  assert.equal(M.superScreenErrorText(null, 5), '电脑拒绝了超级屏切换（错误码 5）。');
  assert.equal(M.superScreenErrorText(null, null), '');
});

test('superScreenStatus reflects pending, active, failure and idle states', () => {
  assert.ok(M.superScreenStatus(displayState({ superScreen: { state: 'pending', enter: true } })).includes('正在进入'));
  assert.ok(M.superScreenStatus(displayState({ superScreen: { state: 'pending', enter: false } })).includes('正在退出'));
  assert.equal(M.superScreenStatus(displayState({ superScreen: { state: 'error', error: 'super_screen_pending' } })), '超级屏正在切换，请稍候。');
  const active = M.superScreenStatus(displayState({ superScreenActive: true,
    screens: [screen({ id: 7, name: 'Super', screenType: 2 })] }));
  assert.ok(active.includes('超级屏已启用'));
  assert.ok(active.includes('Super'));
  assert.equal(M.superScreenStatus(displayState({ superScreenActive: true })), '超级屏已启用');
  assert.ok(M.superScreenStatus(displayState({})).includes('当前未启用超级屏'));
});

// Exercise the page and the actual AdvancedClient commands, replacing only the
// transport, timers and page dependencies. Host reports can arrive in either order.
const desktop = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/RemoteDesktop.ets'), 'utf8');
const advanced = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/AdvancedClient.ets'), 'utf8');
function methods(file, start, end) {
  const i = file.indexOf(start), j = file.indexOf(end, i);
  assert.ok(i >= 0 && j > i, start);
  return file.slice(i, j);
}

test('phone overlay takes scale from the fitted video and follows the selected Mac screen, including ID zero', () => {
  const session = { macTarget: true, cursorCaptureEnabled: false };
  const cursor = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/RemoteCursorModel.ts'), 'utf8');
  const Page = vm.runInNewContext(stripTypeScriptTypes(`
    ${cursor.replace(/^export /gm, '')}
    class Page {
      ${methods(desktop, '  private mobileVideoScale(', '  private syncRemoteCursor(')}
      ${methods(desktop, '  private fitWidth(', '  private trackpadObservation(')}
    }
    Page`), { session, pcHost: { supported: false } });
  const shape = { revision: 1, hash: 'test', cursorType: 0, width: 32, height: 32, hotX: 2, hotY: 9,
    screenId: 0, scaleX: 2, scaleY: 2, pngBase64: 'AAA=' };
  const page = Object.assign(new Page(), { stageW: 390, stageH: 844, frameWidth: 3024, frameHeight: 1964,
    mouseSize: 1, zoom: 1, centerView: { display: { selectedScreen: 0 } }, remoteCursorShape: shape });
  page.refreshMobileCursor();
  assert.equal(page.mobileCursorView.widthVp, 24);
  page.zoom = 3;
  page.refreshMobileCursor();
  assert.ok(Math.abs(page.mobileCursorView.widthVp - 32 * 2 * 390 * 3 / 3024) < 1e-10);
  page.centerView.display.selectedScreen = 8;
  page.refreshMobileCursor();
  assert.equal(page.mobileCursorView, undefined);
  assert.equal(page.mobileFallbackView.heightVp, 24);
  Object.assign(page, { frameWidth: 2880, frameHeight: 1800, zoom: 1,
    remoteCursorShape: { ...shape, screenId: 8, scaleX: undefined, scaleY: undefined } });
  page.refreshMobileCursor();
  assert.equal(page.mobileCursorView.widthVp, 24);
  page.remoteCursorImageFailed = shape.hash;
  page.refreshMobileCursor();
  assert.equal(page.mobileCursorView, undefined);
  assert.equal(page.mobileFallbackView.heightVp, 24);
  page.remoteCursorImageFailed = '';
  session.macTarget = false;
  for (const harmonyDesktop of [false, true]) {
    session.harmonyDesktop = harmonyDesktop;
    page.refreshMobileCursor();
    assert.equal(page.mobileCursorView.widthVp, 12);
    assert.equal(page.mobileFallbackView.heightVp, 9.4);
  }
});

const lifecycle = stripTypeScriptTypes(`
  ${source.replace(/^export /gm, '')}
  class Page {
    ${methods(desktop, '  private monitorSelectionAvailable()', '  private localViewportSize(')}
    ${methods(desktop, '  private displayModeAvailable()', '  private async applyDisplayMode(')}
    ${methods(desktop, '  private superScreenBlockedReason(', '  private ownedFilesAvailable(')}
    ${methods(desktop, '  private async switchScreen(', '  @State private retrying:')}
  }
  class Client {
    ${methods(advanced, ' async switchScreen(', '  // Physical resolution')}
    ${methods(advanced, '  async setSuperScreen(', '  private async call(')}
  }
  ({ Page, Client })
`);
const resolutionMethods = methods(desktop, '  private chooseResolutionMode(', '  private superScreenBlockedReason(');
const setDisplayModeSource = methods(advanced, '  async setDisplayMode(', '  // Official EnterSuperScreen');
const dpiSession={macTarget:true};
const { Page: ResolutionPage } = vm.runInNewContext(stripTypeScriptTypes(`class Page { ${resolutionMethods} } ({ Page })`),
  { evaluateFollowLocalDisplay: M.evaluateFollowLocalDisplay, session: dpiSession });
const displayModeErrorSource = advanced.slice(advanced.indexOf('export function displayModeErrorText'), advanced.indexOf('export class AdvancedClient')).replace(/^export /gm, '');
const { Client: DisplayModeClient } = vm.runInNewContext(stripTypeScriptTypes(`${displayModeErrorSource}\nclass Client { ${setDisplayModeSource} } ({ Client })`),
  { validateDisplayModeRequest: M.validateDisplayModeRequest });
const ordinary = screen({ screenType: 0 });
const superRow = screen({ id: 4, screenType: 2, dpiScale: { currentDpi: 150 } });
const ack = { state: 'ok', seq: 3000002, enter: true, errorCode: 0 };
function superSession() {
  const session = { busy: true, generation: 7, controlOpen: true, hasEstablishedVideo: true, appForeground: true };
  const clock = { ms: 0 }, events = [], modes = [];
  const { Page, Client } = vm.runInNewContext(lifecycle, { session, snapshotView: v => ({ ...v }),
    Date: { now: () => clock.ms }, setTimeout: () => 0 });
  const initial = displayState({ switchCommandSupported: true, screens: [ordinary], selectedScreen: 1, inventoryGeneration: 5 });
  const page = Object.assign(new Page(), { visible: true, controlEnabled: true, safeReset() {}, refreshMobileCursor() {},
    centerView: { display: initial, settingsCount: 1 }, preferences: { loadSuperScreenDpi: () => 150, loadChroma: () => 1 },
    applyDisplayMode(mode) { modes.push({ ...mode }); } });
  page.advanced = Object.assign(new Client(), { foreground: true, view: {}, show() {}, async refresh() {},
    async send({ op, event }) {
      events.push({ op, ...event });
      const result = event.action === 'super_screen'
        ? { superScreen: { seq: event.enter ? ack.seq : ack.seq + 1, state: 'pending', enter: event.enter } }
        : { requestedScreen: event.id, displayPending: true };
      return JSON.stringify({ ...page.centerView.display, ...result, sent: true });
    } });
  const report = { ...initial, inventoryGeneration: 6, screens: [superRow], superScreen: ack,
    selectedScreen: null, currentReported: 4, requestedScreen: 1, inputBlocked: true, displayError: 'screen_removed' };
  async function sample(patch) {
    page.centerView.display = { ...report, ...patch };
    page.restoreReconnectState();
    await new Promise(setImmediate);
  }
  return { page, session, events, modes, sample, report, clock };
}

test('Mac experimental super screen follows one matching fresh ACK and never reuses Windows DPI',async()=>{
  for(const result of ['ok','error','watch','newRoom']){
    const {page,session,events,modes,sample}=superSession();
    Object.assign(session,{macTarget:true,ownedMacToolsAllowed:true});
    const primary={...ordinary,primary:true};
    page.centerView.display.screens=[primary];
    await page.applySuperScreen(true);
    assert.deepEqual(events,[{op:'peer_advanced',action:'super_screen',confirmed:true,enter:true}]);
    const screens=[primary,superRow];
    await sample({screens,inventoryGeneration:5});
    await sample({screens,superScreen:{...ack,seq:ack.seq-1}});
    assert.equal(events.length,1);
    if(result==='watch')session.watch=true;
    if(result==='newRoom')session.generation++;
    if(result==='error')await sample({screens,superScreen:{...ack,state:'error',error:'super_screen_rejected'}});
    await sample({screens});
    await sample({screens});
    assert.deepEqual(events.slice(1),result==='ok'?[{op:'peer_advanced',action:'switch_screen',id:4,confirmed:true}]:[]);
    assert.deepEqual(modes,[]);
  }
});

test('Mac can quit an active super screen while the physical primary is hidden', async () => {
  const { page, session, events } = superSession();
  Object.assign(session, { macTarget: true, ownedMacToolsAllowed: true });
  Object.assign(page.centerView.display, {
    screens: [superRow], selectedScreen: superRow.id, superScreenActive: true, switchCommandSupported: false
  });
  assert.equal(page.superScreenAvailable(true), false);
  assert.equal(page.superScreenAvailable(), true);
  await page.applySuperScreen(false);
  assert.deepEqual(events, [{ op: 'peer_advanced', action: 'super_screen', confirmed: true, enter: false }]);
  assert.equal(page.superScreenAvailable(false), false);
});

test('Mac secondary switch followed by a super-only inventory permits only a confirmed exit without a frame', async () => {
  const { page, session, events, sample } = superSession();
  Object.assign(session, { macTarget: true, ownedMacToolsAllowed: true, selected: 'owner', windowFocused: true });
  const primary = { ...ordinary, id: 7, primary: true }, secondary = { ...ordinary, id: 8 };
  page.centerView.display.screens = [primary, secondary];
  await page.switchScreen(8);
  Object.assign(page.centerView.display, { selectedScreen: 8, currentReported: 8, displayPending: false,
    changeKind: 'switch', remoteSwitchConfirmed: true, videoFrameObserved: true });
  await page.applySuperScreen(true);
  page.controlEnabled = page.hasFrame = session.firstFrame = false;
  await sample({ screens: [{ ...superRow, id: 9 }], superScreenActive: true, currentReported: 9,
    requestedScreen: 8, changeKind: 'switch', superScreenExitOnly: true, switchCommandSupported: true });
  assert.deepEqual(events.map(e => e.action), ['switch_screen', 'super_screen']);
  assert.equal(page.superScreenBlockedReason(false), '');
  assert.equal(page.superScreenAvailable(true), false);
  assert.equal(page.displayModeAvailable(), false);
  assert.equal(page.centerView.display.inputBlocked, true);
  for (const [target, key, value] of [[session,'watch',true], [session,'multiMode',true],
    [session,'ownedMacToolsAllowed',false], [session,'controlOpen',false], [session,'hasEstablishedVideo',false],
    [session,'appForeground',false], [page,'viewOnly',true], [page,'exitPending',true],
    [page.centerView.display,'displayPending',true], [page.centerView.display,'superScreenExitOnly',false]]) {
    const original = target[key];
    target[key] = value;
    assert.equal(page.superScreenAvailable(false), false, key);
    target[key] = original;
  }
  let confirm;
  page.showDialog = dialog => { confirm = dialog.buttons[0].action; };
  page.confirmSuperScreen(false);
  session.generation++;
  confirm();
  assert.equal(events.length, 2);
  page.confirmSuperScreen(false);
  confirm();
  await new Promise(setImmediate);
  assert.deepEqual(events.slice(2), [{ op: 'peer_advanced', action: 'super_screen', confirmed: true, enter: false }]);
  assert.equal(page.controlEnabled, false);
  assert.equal(page.centerView.display.inputBlocked, true);
});

test('a delayed enter ACK with the previous screen removed sends one confirmed switch even without a current frame', async () => {
  const { page, events, sample, clock } = superSession();
  await page.applySuperScreen(true);
  assert.deepEqual(events, [{ op: 'peer_advanced', action: 'super_screen', confirmed: true, enter: true, dpiScale: 150 }]);
  page.controlEnabled = false;
  clock.ms = 4000;
  await sample({ superScreen: { ...ack, state: 'pending' } });
  await sample({ superScreen: { ...ack, seq: ack.seq - 1 } });
  assert.equal(events.length, 1);
  await sample();
  await sample();
  assert.deepEqual(events.slice(1), [{ op: 'peer_advanced', action: 'switch_screen', id: 4, confirmed: true }]);
});

test('a completed first refresh can switch immediately after the busy flag clears, including to screen zero', async () => {
  const { page, events, report } = superSession();
  page.advanced.refresh = async () => {
    page.advanced.view.controls = { ...report, screens: [ordinary, { ...superRow, id: 0 }],
      currentReported: 1, selectedScreen: 1, inputBlocked: false, displayError: null };
  };
  await page.applySuperScreen(true);
  await new Promise(setImmediate);
  assert.deepEqual(events.slice(1), [{ op: 'peer_advanced', action: 'switch_screen', id: 0, confirmed: true }]);
});

test('ACK alone, stale inventory, ordinary, virtual, untyped or ambiguous screens cannot trigger a switch', async () => {
  const { page, events, sample, report } = superSession();
  await page.applySuperScreen(true);
  await sample({ inventoryGeneration: 5 });
  await sample({ screens: [ordinary, screen({ id: 4, screenType: 1 }), screen({ id: 5 })] });
  await sample({ screens: [superRow, screen({ id: 7, screenType: 2 })] });
  await sample({ displayPending: true });
  assert.equal(events.length, 1);
  page.advanced.view.controls = { ...report, screens: [ordinary, superRow] };
  page.syncAdvancedDisplay();
  await new Promise(setImmediate);
  assert.deepEqual(events.map(e => e.id), [undefined, 4]);
});

test('an error, expired request, already selected screen, new session or multi-window mode cancels automatic selection', async () => {
  for (const stop of ['error', 'timeout', 'selected', 'reconnect', 'multi']) {
    const { page, session, events, clock, sample } = superSession();
    await page.applySuperScreen(true);
    if (stop === 'error') await sample({ superScreen: { ...ack, state: 'error', errorCode: 7 } });
    if (stop === 'timeout') clock.ms = 16000;
    if (stop === 'selected') await sample({ selectedScreen: 4, inputBlocked: false, displayError: null });
    if (stop === 'reconnect') session.generation++;
    if (stop === 'multi') session.multiMode = true;
    await sample();
    assert.equal(events.length, 1, stop);
  }
});

test('a manual choice or quit while waiting for inventory wins over delayed enter samples', async () => {
  for (const quit of [false, true]) {
    const { page, events, sample } = superSession();
    await page.applySuperScreen(true);
    await sample({ screens: [ordinary], selectedScreen: 1, inputBlocked: false });
    if (quit) await page.applySuperScreen(false);
    else await page.switchScreen(1);
    await sample();
    assert.equal(events.length, 2);
    assert.equal(events[1].action, quit ? 'super_screen' : 'switch_screen');
  }
});

test('quit follows only the exact original screen when the removed super capture still blocks input', async () => {
  for (const outcome of ['restored', 'blocked', 'different', 'unrelated']) {
    const { page, events, sample } = superSession();
    await page.applySuperScreen(true);
    await sample();
    await sample({ selectedScreen: 4, requestedScreen: 4, inputBlocked: false, displayError: null });
    await page.applySuperScreen(false);
    const quit = { ...ack, enter: false, seq: ack.seq + 1 };
    await sample({ superScreen: quit, requestedScreen: 4, inventoryGeneration: 7 });
    assert.deepEqual(events[2], { op: 'peer_advanced', action: 'super_screen', confirmed: true, enter: false });
    const result = { screens: [ordinary, screen({ id: 2 })], inventoryGeneration: 8, superScreen: quit,
      requestedScreen: outcome === 'unrelated' ? 6 : 4, currentReported: outcome === 'different' ? 2 : 1, inputBlocked: outcome !== 'restored',
      selectedScreen: outcome === 'restored' ? 1 : null, displayError: outcome === 'restored' ? null : 'screen_removed' };
    await sample(result);
    await sample(result);
    assert.deepEqual(events.filter(e => e.action === 'switch_screen').map(e => e.id), outcome === 'blocked' ? [4, 1] : [4]);
  }
});

test('a reconnect still restores remembered DPI once without implicitly selecting an existing super screen', async () => {
  const { sample, modes, events } = superSession();
  const drift = { screens: [{ ...superRow, dpiScale: { currentDpi: 125 } }], inputBlocked: false, selectedScreen: 4 };
  await sample(drift);
  await sample(drift);
  assert.deepEqual(modes, [{ screenId: 4, dpiScale: 150 }]);
  assert.deepEqual(events, []);
});

test('Mac resolution selection sends logical and pixel dimensions and only published DPI is allowed for an owner', () => {
  const modes = [], dialogs = [];
  const page = Object.assign(new ResolutionPage(), {
    desktopName: 'Mac', displayModeStatus: '', displayModeAvailable: () => true,
    showDialog: dialog => dialogs.push(dialog), applyDisplayMode: mode => modes.push(mode),
    localViewportSize: () => ({ width: 1920, height: 1080 }),
  });
  page.chooseResolutionMode(screen({ id: 7 }), { key: 'res1600x2560', label: '1600 × 2560', detail: '', resolutionType: 4,
    width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280, selected: false });
  assert.equal(dialogs.length, 1);
  dialogs[0].buttons[1].action();
  assert.deepEqual(JSON.parse(JSON.stringify(modes[0])), { screenId: 7, resolutionType: 4, width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280 });
  page.chooseResolutionMode(screen({ id: 7 }), { key: 'followLocal', label: '跟随当前显示屏', detail: '', resolutionType: 2, selected: false });
  assert.equal(dialogs.length, 1);
  page.chooseResolutionMode(screen({ id: 7 }), { key: 'res1280x720', label: '1280 × 720', detail: '', resolutionType: 4,
    width: 1280, height: 720, selected: false });
  assert.equal(dialogs.length, 1);
  assert.ok(page.displayModeStatus.includes('逻辑尺寸'));
  page.chooseDpi(screen({ id: 7 }), { value: 150, label: '150%', recommended: false, selected: false });
  assert.equal(modes.length, 1);
  const row=screen({id:7,dpiScale:{dpis:[100,150]}});
  page.chooseDpi(row,{value:150});
  dpiSession.ownedMacToolsAllowed=true;
  page.chooseDpi(row,{value:175});
  assert.equal(modes.length,1);
  page.chooseDpi(row,{value:150});
  assert.deepEqual({...modes[1]},{screenId:7,dpiScale:150});
});

test('AdvancedClient forwards Mac logical and pixel dimensions and surfaces remote rejection', async () => {
  const events = [];
  let reply = { sent: true };
  const client = Object.assign(new DisplayModeClient(), {
    view: { displayModeText: '' }, foreground: true, run: 0, show() {},
    async send(command) { events.push(command); return JSON.stringify(reply); },
  });
  const request = { screenId: 7, resolutionType: 4, width: 1600, height: 2560, logicalWidth: 800, logicalHeight: 1280 };
  assert.equal(await client.setDisplayMode(request), true);
  assert.deepEqual(JSON.parse(JSON.stringify(events[0])), { op: 'peer_advanced', event: { action: 'set_display_mode', ...request } });
  reply = { error: 'resolution_not_published' };
  assert.equal(await client.setDisplayMode(request), false);
  assert.ok(client.view.displayModeText.includes('保持原分辨率'));
  reply = { sent: true, seq: 2, displayMode: { seq: 1, ack: false, errorCodes: [5] } };
  assert.equal(await client.setDisplayMode(request), true);
  assert.equal(client.lastDisplayModeSeq,2);
  reply = { sent: true, seq: 3, displayMode: { seq: 3, ack: false, errorCodes: [5] } };
  assert.equal(await client.setDisplayMode(request), false);
  assert.ok(client.view.displayModeText.includes('拒绝'));
});

test('Mac multi-screen allows ordinary virtual screens and requires a unique primary and ownership for super screens', async () => {
  const macSession = { busy: true, generation: 1, multiMode: false, controlOpen: true, hasEstablishedVideo: true, appForeground: true, macTarget: true };
  const { Page } = vm.runInNewContext(lifecycle, { session: macSession, snapshotView: v => ({ ...v }), displayStatus: M.displayStatus, Date: { now: () => 0 }, setTimeout: () => 0 });
  const display = displayState({ switchCommandSupported: true,
    screens: [screen({ id: 0, screenType: 0,primary:false }), screen({ id: 1, screenType: 1 }), screen({ id: 2, screenType: 2 })],
    selectedScreen: 0, inventoryGeneration: 2 });
  let requested = -1;
  const page = Object.assign(new Page(), {
    visible: true, controlEnabled: true, hasFrame: true, safeReset() {}, refreshMobileCursor() {}, remoteCursorImageFailed: '',
    advanced: { async switchScreen(id) { requested = id; return displayState({ switchCommandSupported:true, screens: display.screens, selectedScreen: id }); }, view: { screenText: '' } },
    centerView: { display },
  });
  assert.equal(page.monitorSelectionAvailable(), true);
  assert.equal(page.displayModeAvailable(), true);
  assert.ok(page.superScreenBlockedReason().includes('自有 Mac'));
  assert.equal(page.superScreenAvailable(), false);
  await page.switchScreen(2);
  assert.equal(requested, -1);
  assert.ok(page.monitorRequestError.includes('唯一物理主屏'));
  macSession.ownedMacToolsAllowed=true;
  assert.equal(page.superScreenAvailable(true),false);
  display.screens[0].primary=true;
  assert.equal(page.superScreenAvailable(true),true);
  await page.switchScreen(2);
  assert.equal(requested,2);
  await page.switchScreen(1);
  assert.equal(page.centerView.display.selectedScreen, 1);
});

test('Mac display status ignores out-of-order and duplicate ACKs, including regular samples after refresh timers',()=>{
  const {Page}=vm.runInNewContext(lifecycle,{session:{macTarget:true}});
  const page=Object.assign(new Page(),{displayModeSeq:7,displayModeStatus:'pending'});
  page.observeDisplayMode({displayMode:{seq:6,ack:false}});
  assert.equal(page.displayModeStatus,'pending');
  page.observeDisplayMode({displayMode:{seq:7,ack:true}});
  assert.match(page.displayModeStatus,/已接受/);
  page.observeDisplayMode({displayMode:{seq:7,ack:false}});
  assert.match(page.displayModeStatus,/已接受/);
});
test('Mac monitor row keys change with logical size and available tiers',()=>{
  const panel=fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages/RemoteOperationsPanel.ets'),'utf8');
  const page=vm.runInNewContext(stripTypeScriptTypes('new class { '+methods(panel,'  private screenKey(','  private displayRows(')+' }()'),{resolutionTierKey:M.resolutionTierKey});
  page.macTarget=true;
  const a={width:3200,height:1800,logicalWidth:1600,logicalHeight:900};
  const b={...a,logicalWidth:1280,logicalHeight:720};
  const input=screen({currentResolution:a,resolutions:[a,b]});
  assert.notEqual(page.screenKey(input),page.screenKey({...input,currentResolution:b}));
  assert.notEqual(page.screenKey(input),page.screenKey({...input,resolutions:[a]}));
});

test('Mac virtual operations block super-screen, switch and DPI controls until native completion', () => {
  const session = { macTarget: true, ownedMacToolsAllowed: true, controlOpen: true, hasEstablishedVideo: true };
  const { Page } = vm.runInNewContext(lifecycle, { session });
  const display = displayState({ inventoryReceived: true, switchCommandSupported: true,
    screens: [screen({ id: 0, primary: true, screenType: 0 })] });
  const page = Object.assign(new Page(), { visible: true, controlEnabled: true, centerView: { display } });
  for (const [busy, pending] of [[true, false], [false, true], [false, false]]) {
    page.virtualScreenBusy = busy;
    display.virtualDisplay = { pending };
    for (const gate of ['monitorSelectionAvailable', 'displayModeAvailable', 'superScreenAvailable']) {
      assert.equal(page[gate](), !busy && !pending, gate);
    }
  }
});

test('Mac assistance basic input requires an unblocked frame from the current epoch', () => {
  const state={inventoryReceived:true, basicInputOnly:true, inputBlocked:false, trackAmbiguous:false};
  assert.equal(M.inventoryReadOnly(state),false);
  assert.doesNotMatch(M.displayStatus(state),/输入已暂停/);
  assert.equal(M.currentFrameReady(1,2,2,2,1440,900,false),true);
  assert.equal(M.currentFrameReady(1,1,2,2,1440,900,false),false);
  assert.equal(M.currentFrameReady(1,2,2,2,1440,900,true),false);
  assert.equal(M.inventoryReadOnly({...state,trackAmbiguous:true,inputBlocked:true}),true);
});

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

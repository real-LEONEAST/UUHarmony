const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const source = name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', name), 'utf8');
const view = source('DetachedView.ets');
const coordinator = source('DetachedCoordinator.ets').replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '');
const viewMethods = view.slice(view.indexOf('  aboutToAppear()'), view.indexOf('  onPageShow()')) +
  view.slice(view.indexOf('  private updateScreenShortcuts()'), view.indexOf('  private gate()'));

function setup() {
  const snapshot = {
    screens: [0, 5, 12, 30, 41].map(id => ({ id, name: id === 30 ? '投影屏' : '' })),
    streams: [],
  };
  const screenListeners = new Set();
  const sessionListeners = new Set();
  const multi = {
    snapshot: () => snapshot,
    observe(fn) { screenListeners.add(fn); fn(snapshot); return () => screenListeners.delete(fn); },
    isOwner: () => false,
    async open() {},
    async close() {},
    async revoke() {},
  };
  let slot = 0;
  const session = {
    multi, busy: true, isClosing: false, primaryScreenId: -1,
    freeRendererSlot: () => slot++,
    registerDetachedScreen() {},
    detachedReleased() {},
    setForeground() {},
    observe(fn) { sessionListeners.add(fn); fn(); return () => sessionListeners.delete(fn); },
  };
  let serial = 0;
  let focusedWindow = 100;
  const focusCalls = [];
  const click = view.match(/\.onClick\(\(\) => \{ (detached\.showScreen\([^)]+\)); \}\)/);
  assert.ok(click, 'the screen shortcut must dispatch to the coordinator');
  const { detached, DetachedPage, clickShortcut } = vm.runInNewContext(stripTypeScriptTypes(`
    ${coordinator}
    class DetachedPage {
      screenShortcuts = [];
      gate() {}
      ${viewMethods}
    }
    function clickShortcut(shortcut: DetachedScreenShortcut) { return ${click[1]}; }
    ({ detached, DetachedPage, clickShortcut });
  `), {
    session, setTimeout, clearTimeout,
    util: { generateRandomUUID: () => 'lease-' + ++serial },
    windowPolicy: { ownWindowFocused: () => focusedWindow === 100, ownWindowId: () => 100 },
    client: { monitor: () => () => {} },
  });

  function openScreen(id) {
    let lease;
    const windowId = 200 + id;
    const policy = {
      ownWindowId: () => windowId,
      ownWindowFocused: () => focusedWindow === windowId,
      async focusOwnWindow(sourceId) {
        focusCalls.push([sourceId, windowId]);
        focusedWindow = windowId;
        return true;
      },
      applyRemote() {},
      observe: () => () => {},
    };
    const opened = detached.open({
      abilityInfo: { bundleName: 'test' },
      async startAbility(want) {
        lease = want.parameters.lease;
        detached.setPolicy(lease, policy);
      },
    }, id);
    return {
      lease, policy,
      async attach() {
        assert.equal(await detached.attach(lease, 'surface-' + id, () => {}), true);
        assert.equal(await opened, true);
      },
    };
  }

  return {
    detached, DetachedPage, openScreen, clickShortcut, focusCalls, multi, session, snapshot,
    publishScreens: () => screenListeners.forEach(fn => fn(snapshot)),
    publishSession: () => sessionListeners.forEach(fn => fn()),
  };
}

const shortcutIds = page => Array.from(page.screenShortcuts, item => item.screenId);

test('the shortcut bar renders the live list in a horizontal scroll area', () => {
  assert.ok(/@State private screenShortcuts: DetachedScreenShortcut\[\]/.test(view), 'the list must be reactive');
  assert.ok(/Scroll\(\)\s*\{\s*Row\([^\n]*\)\s*\{\s*ForEach\(this\.screenShortcuts,/.test(view),
    'the shortcut bar must render from the live list');
  assert.ok(view.includes('.scrollable(ScrollDirection.Horizontal)'), 'the list must scroll horizontally');
  assert.ok(view.includes(".id('focusDetachedScreen' + shortcut.screenId)"), 'the button must use the real screen ID');
});

test('the fourth open window is reachable by its real screen ID from earlier windows', async () => {
  const { DetachedPage, openScreen, clickShortcut, focusCalls, snapshot, publishScreens } = setup();
  const first = openScreen(0);
  const page = new DetachedPage();
  page.lease = first.lease;
  page.aboutToAppear();
  assert.deepEqual(shortcutIds(page), []);
  await first.attach();
  await openScreen(5).attach();
  await openScreen(12).attach();
  const fourth = openScreen(30);
  assert.deepEqual(shortcutIds(page), [0, 5, 12]);
  await fourth.attach();
  assert.deepEqual(shortcutIds(page), [0, 5, 12, 30]);
  const fourthShortcut = page.screenShortcuts[3];
  assert.equal(fourthShortcut.label, '显示器 4 · 投影屏');
  assert.equal(await clickShortcut(fourthShortcut), true);
  assert.equal(await clickShortcut(page.screenShortcuts[1]), true);
  assert.deepEqual(focusCalls, [[100, 230], [230, 205]]);

  snapshot.screens[3].name = '会议室投影';
  publishScreens();
  assert.equal(page.screenShortcuts[3].label, '显示器 4 · 会议室投影');
  snapshot.screens.splice(3, 1);
  publishScreens();
  assert.equal(page.screenShortcuts[3].label, '显示器 ID 30');
});

test('closing and reopening a window invalidates its old shortcut', async () => {
  const { detached, DetachedPage, openScreen, clickShortcut, multi, session, publishSession } = setup();
  const first = openScreen(0);
  await first.attach();
  const page = new DetachedPage();
  page.lease = first.lease;
  page.aboutToAppear();
  const second = openScreen(30);
  await second.attach();
  const oldShortcut = page.screenShortcuts[1];

  multi.close = async () => { throw new Error('close_failed'); };
  const failedClose = detached.close(second.lease);
  assert.deepEqual(shortcutIds(page), [0]);
  await assert.rejects(failedClose, /close_failed/);
  assert.deepEqual(shortcutIds(page), [0, 30]);

  multi.close = async () => {};
  await detached.close(second.lease);
  assert.deepEqual(shortcutIds(page), [0]);
  const reopened = openScreen(30);
  await reopened.attach();
  assert.deepEqual(shortcutIds(page), [0, 30]);
  assert.equal(await clickShortcut(oldShortcut), false);
  assert.equal(await clickShortcut(page.screenShortcuts[1]), true);
  detached.clearPolicy(reopened.policy);
  assert.deepEqual(shortcutIds(page), [0]);

  session.isClosing = true;
  publishSession();
  assert.deepEqual(shortcutIds(page), []);
  session.busy = false;
  session.isClosing = false;
  publishSession();
  assert.equal(detached.hasPane(), false);
});

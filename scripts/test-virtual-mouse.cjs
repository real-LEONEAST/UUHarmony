const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const sources = ['MobileTouch.ts', 'MobileInput.ts', 'InputOwnershipArbiter.ts', 'OwnedInputDispatcher.ts',
  'VirtualMouse.ts', 'VirtualMouseControls.ts'];
const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const model = sources.map(name => fs.readFileSync(path.join(pages, name), 'utf8')
  .replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')).join('\n');
const code = stripTypeScriptTypes(model + `
  ({ MobileInput, OwnedInputDispatcher, TouchEventKind, VirtualMouse, VirtualContacts, VirtualMouseControls,
    VirtualMouseZone, virtualMousePanelLayout, virtualMousePlateOpacity, virtualMouseZoneAt });
`, { mode: 'transform' });

function fixture() {
  let now = 0;
  let nextTimer = 0;
  const timers = new Map();
  const { MobileInput, OwnedInputDispatcher, TouchEventKind: touch, VirtualMouse, VirtualContacts,
    VirtualMouseControls, VirtualMouseZone: zone,
    virtualMousePanelLayout: layout, virtualMousePlateOpacity: plateOpacity, virtualMouseZoneAt: hit } = vm.runInNewContext(code, {
    setTimeout(callback, delay) {
      const timer = ++nextTimer;
      timers.set(timer, { at: now + delay, callback });
      return timer;
    },
    clearTimeout(timer) { timers.delete(timer); }
  });
  function advance(ms) {
    const end = now + ms;
    for (;;) {
      const next = Array.from(timers).filter(([, timer]) => timer.at <= end)
        .sort(([, a], [, b]) => a.at - b.at)[0];
      if (!next) { break; }
      const [id, timer] = next;
      timers.delete(id);
      now = timer.at;
      timer.callback();
    }
    now = end;
  }

  const events = [];
  const held = new Set();
  const middle = [];
  const shown = [];
  const active = new Set();
  const guard = new VirtualContacts();
  const gate = { mode: 'virtualMouse', watch: false, focused: true, closing: false };
  const pointer = new VirtualMouse();
  let releases = 0;
  let reject = () => false;
  function record(e) {
    if (e.action === 'mouse_press') {
      assert.equal(held.has(e.button), false, 'duplicate wire press');
      held.add(e.button);
    } else if (e.action === 'mouse_release') {
      assert.equal(held.delete(e.button), true, 'unpaired wire release');
    }
    events.push({ ...e });
  }
  function resetSession() {
    // Same split as clearLocal/session.releaseInputs, with a mock native sink.
    controls.resetLocal();
    guard.cancel();
    dispatcher.resetLocal();
    releases++;
    for (const button of held) { record({ action: 'mouse_release', button }); }
  }
  const dispatcher = new OwnedInputDispatcher(batch => {
    if (batch.some(reject)) { return false; }
    batch.forEach(record);
    return true;
  }, resetSession);
  const mobile = new MobileInput(batch => dispatcher.send('mobile', batch));
  const controls = new VirtualMouseControls(pointer, mobile, {
    canInput: () => gate.mode === 'virtualMouse' && !gate.watch && gate.focused && !gate.closing && guard.ready(),
    send: (owner, batch) => dispatcher.send(owner, batch),
    showPointer: () => shown.push([pointer.x, pointer.y]),
    releaseInput: resetSession,
    middleButton: (down, queued) => middle.push({ down, queued })
  });
  function observe(kind, points) {
    if (kind === touch.Down) { points.forEach(point => active.add(point.id)); }
    if (kind === touch.Up) { points.forEach(point => active.delete(point.id)); }
    if (kind !== touch.Cancel) { guard.reconcile([...active]); }
  }
  const layoutAtSize = (size = 1) => layout(740, 391, size, 20, 30);
  function panel(kind, points, panelLayout = layoutAtSize()) {
    observe(kind, points);
    controls.panelTouch(kind, points, panelLayout.areas);
  }
  function canvas(kind, points) {
    observe(kind, points);
    controls.canvasTouch(kind, points, now, { width: 1000, height: 500, speed: 1 });
  }
  function at(id, target, panelLayout = layoutAtSize(), fx = 0.5, fy = 0.5) {
    const area = areaFor(panelLayout, target);
    const x = area.x + area.width * fx;
    const y = area.y + area.height * fy;
    return { id, x, y, windowX: x + panelLayout.left, windowY: y + panelLayout.top };
  }
  return { advance, timers, dispatcher, controls, pointer, shown, events, middle, touch, zone,
    panel, canvas, at, layout, layoutAtSize, plateOpacity, hit, held, gate, resetSession,
    rejectWhen: predicate => { reject = predicate; }, releases: () => releases };
}

const press = button => ({ action: 'mouse_press', button });
const release = button => ({ action: 'mouse_release', button });
const move = (abs_x, abs_y) => ({ action: 'mouse_move_absolute', abs_x, abs_y });
const scroll = delta_y => ({ action: 'mouse_scroll', delta_x: 0, delta_y });
const point = (id, x, y) => ({ id, x, y });
const areaFor = (layout, zone) => layout.areas.find(area => area.zone === zone);

test('all three buttons send their wire pairs from the center and four edges at each size', () => {
  const f = fixture();
  const { Left, Right, Middle } = f.zone;
  let id = 1;
  for (const scale of [0.8, 1, 1.4]) {
    const layout = f.layoutAtSize(scale);
    for (const [zone, button] of [[Left, 1], [Right, 2], [Middle, 4]]) {
      for (const [x, y] of [[0.5, 0.5], [0.01, 0.5], [0.99, 0.5], [0.5, 0.01], [0.5, 0.99]]) {
        const finger = f.at(id++, zone, layout, x, y);
        f.panel(f.touch.Down, [finger], layout);
        // Lifting outside the original area still releases the original button once.
        f.panel(f.touch.Up, [{ ...finger, x: 999, y: 999 }], layout);
        assert.deepEqual(f.events.splice(0), [move(0.5, 0.5), press(button), release(button)]);
      }
    }
  }
  assert.equal(f.middle.length, 30);
  f.middle.forEach((entry, i) => assert.deepEqual(entry, { down: i % 2 === 0, queued: true }));
  assert.equal(f.timers.size, 0);
});

test('the landscape layout places the main pair low and centered with a separate right-hand wheel group', () => {
  const f = fixture();
  const { Left, Right, Middle, ScrollUp, ScrollDown } = f.zone;
  const layout = f.layoutAtSize();
  const [left, right, mid, up, down] = [Left, Right, Middle, ScrollUp, ScrollDown]
    .map(zone => f.at(1, zone, layout));
  assert.equal((left.windowX + right.windowX) / 2, 740 / 2);
  assert.equal(left.windowY, right.windowY);
  assert.ok(left.windowY / 391 >= 0.7 && left.windowY / 391 <= 0.8);
  assert.ok(right.x - left.x - areaFor(layout, Left).width >= 16);
  assert.ok(mid.windowX / 740 > 0.85);
  assert.equal(mid.windowY, 391 / 2);
  assert.equal(up.windowX, down.windowX);
  assert.ok(up.windowX > mid.windowX && up.windowY < mid.windowY && mid.windowY < down.windowY);
});

test('layout and hit areas fit both orientations, including when a legacy position exceeds the stage', () => {
  const f = fixture();
  for (const [width, height, size, x, y] of [
    [740, 391, 0.8, 20, 30], [740, 391, 1.4, 140, 199], [390, 740, 1.4, 140, 199],
    [390, 740, 1.4, -120, -30], [164, 96, 1.4, 999, -80]
  ]) {
    const layout = f.layout(width, height, size, x, y);
    if (width === 164) { assert.ok(layout.scale > 0 && layout.scale < size); }
    else { assert.equal(layout.scale, size); }
    assert.ok(layout.left >= 0 && layout.left + layout.width <= width);
    assert.ok(layout.top >= 0 && layout.top + layout.height <= height);
    for (const [i, area] of layout.areas.entries()) {
      assert.ok(area.x >= 0 && area.y >= 0 && area.width > 0 && area.height > 0);
      const center = f.at(1, area.zone, layout);
      assert.equal(f.hit(center.x, center.y, layout.areas), area.zone);
      for (const other of layout.areas.slice(i + 1)) {
        assert.ok(area.x + area.width <= other.x || other.x + other.width <= area.x ||
          area.y + area.height <= other.y || other.y + other.height <= area.y);
      }
    }
  }

  const saved = f.layout(740, 391, 1, 140, 199);
  const moved = f.layout(740, 391, 1, saved.preferenceX - 40, saved.preferenceY - 16);
  assert.equal(moved.left, saved.left - 40);
  assert.equal(moved.top, saved.top - 16);
  assert.ok(moved.preferenceX < 0);
  assert.deepEqual(f.layout(740, 391, 1, moved.preferenceX, moved.preferenceY), moved);
});

test('gaps between both groups of buttons and wheel halves stay out of the panel hits', () => {
  const f = fixture();
  const { Left, Right, Middle, ScrollUp, ScrollDown, Gap } = f.zone;
  const narrow = f.layout(164, 96, 1.4, 999, -80);
  const [left, right, mid, up, down] = [Left, Right, Middle, ScrollUp, ScrollDown]
    .map(zone => areaFor(narrow, zone));
  const gapX = (mid.x + mid.width + up.x) / 2;
  const gapY = mid.y + mid.height * 0.25;
  assert.equal(f.hit((left.x + left.width + right.x) / 2, left.y + left.height / 2, narrow.areas), Gap);
  assert.equal(f.hit(gapX, gapY, narrow.areas), Gap);
  assert.equal(f.hit(up.x + up.width / 2, (up.y + up.height + down.y) / 2, narrow.areas), Gap);
  const gap = { id: 3, x: gapX, y: gapY, windowX: 0, windowY: 0 };
  f.panel(f.touch.Down, [gap], narrow);
  f.panel(f.touch.Move, [f.at(gap.id, Middle, narrow)], narrow);
  f.panel(f.touch.Up, [gap], narrow);
  assert.deepEqual(f.events, []);
});

test('compact plates are translucent independently of the centered icons and touch targets', () => {
  const f = fixture();
  const view = fs.readFileSync(path.join(pages, 'VirtualMousePanel.ets'), 'utf8');
  assert.match(view, /this\.glyph\(area\.zone\)[\s\S]+accessibilityText\(area\.label\)/);
  assert.deepEqual([0.4, 0.8, 0.9, 1].map(f.plateOpacity), [0.2, 0.4, 0.45, 0.5]);
  assert.match(view, /Rect\(\)\.width\(\(wheel \? 16 : 26\) \* this\.panelScale\(\)\)\.height\(\(wheel \? 14 : 30\) \* this\.panelScale\(\)\)/);
  assert.match(view, /\.fill\(PLATE_COLOR\)\s+\.opacity\(virtualMousePlateOpacity\(this\.mouseOpacity\)\)/);
  assert.match(view, /this\.panelLayout\.areas\.map\([\s\S]+\.responseRegion\(this\.hitRegions\(\)\)/);
  assert.match(view, /Stack\(\{ alignContent: Alignment.Center \}\) \{\s*this\.plate\(this\.isWheel\(area\.zone\)\)\s*this\.glyph\(area\.zone\)/);
  assert.match(view, /Rect\(\)\.width\(21 \* this\.panelScale\(\)\)\.height\(25 \* this\.panelScale\(\)\)/);
  assert.match(view, /GLYPH_FILL: ResourceColor = UiColor\.mouseFill/);
  for (const theme of ['base', 'dark']) {
    const colors = JSON.parse(fs.readFileSync(path.join(pages, '../../resources', theme, 'element/color.json'), 'utf8')).color;
    assert.equal(colors.find(c => c.name === 'ui_mouse_fill').value, '#8CFFFFFF');
  }
  assert.match(view, /\.fill\(GLYPH_FILL\)\.stroke\(GLYPH_OUTLINE\)/);
  assert.doesNotMatch(view, /\b(?:Path|Text)\(/);
});

test('each button holds independently and a duplicate contact cannot take over', () => {
  const f = fixture();
  const left = f.at(1, f.zone.Left);
  const otherLeft = f.at(2, f.zone.Left);
  const right = f.at(3, f.zone.Right);
  const middle = f.at(4, f.zone.Middle);
  f.panel(f.touch.Down, [left, otherLeft, right, middle]);
  f.canvas(f.touch.Down, [left]);
  f.panel(f.touch.Up, [otherLeft, middle]);
  f.panel(f.touch.Move, [f.at(left.id, f.zone.Right)]);
  f.panel(f.touch.Up, [right, left, left]);
  assert.deepEqual(f.events.filter(e => e.button), [press(1), press(2), press(4), release(4), release(2), release(1)]);
  assert.equal(f.held.size, 0);
});

test('the virtual left key and a hardware owner cannot release each other', () => {
  const f = fixture();
  const left = f.at(1, f.zone.Left);
  f.dispatcher.send('pointer', [press(1)]);
  f.panel(f.touch.Down, [left]);
  f.panel(f.touch.Up, [left]);
  assert.deepEqual([...f.held], [1]);
  f.dispatcher.send('pointer', [release(1)]);
  assert.deepEqual(f.events, [press(1), move(0.5, 0.5), release(1)]);
});

test('another finger drags from the existing local cursor while left is held', () => {
  const f = fixture();
  f.pointer.x = 0.3;
  f.pointer.y = 0.4;
  const left = f.at(1, f.zone.Left);
  const start = point(2, 150, 150);
  const end = point(2, 250, 175);
  f.panel(f.touch.Down, [left]);
  f.canvas(f.touch.Down, [start]);
  f.canvas(f.touch.Move, [left, end]);
  f.panel(f.touch.Up, [left]);
  f.canvas(f.touch.Up, [end]);
  f.advance(1000);
  assert.deepEqual(f.shown.at(-1), [0.4, 0.45]);
  assert.deepEqual(f.events, [move(0.3, 0.4), press(1), move(0.4, 0.45), release(1)]);
  f.canvas(f.touch.Down, [point(3, 250, 175)]);
  f.canvas(f.touch.Move, [point(3, 350, 175)]);
  f.canvas(f.touch.Up, [point(3, 350, 175)]);
  assert.deepEqual(f.events.at(-1), move(0.5, 0.45));
  assert.equal(f.held.size, 0);
});

test('standalone canvas tap works and paired or multi-finger canvas lifts never click', () => {
  const f = fixture();
  const canvas = point(1, 150, 150);
  const other = point(2, 350, 175);
  const left = f.at(3, f.zone.Left);
  f.canvas(f.touch.Down, [canvas]);
  f.canvas(f.touch.Up, [canvas]);
  assert.deepEqual(f.events.splice(0), [move(0.5, 0.5), press(1), release(1)]);
  f.canvas(f.touch.Down, [canvas]);
  f.panel(f.touch.Down, [left]);
  f.panel(f.touch.Up, [left]);
  f.canvas(f.touch.Up, [canvas]);
  assert.deepEqual(f.events.splice(0), [move(0.5, 0.5), press(1), release(1)]);
  f.canvas(f.touch.Down, [canvas, other]);
  f.canvas(f.touch.Up, [other]);
  f.canvas(f.touch.Move, [point(canvas.id, 250, 250)]);
  f.canvas(f.touch.Up, [canvas]);
  assert.deepEqual(f.events, []);
});

test('both scroll directions tap once and hold repeats until the owning finger lifts', () => {
  const f = fixture();
  for (const [zone, direction] of [[f.zone.ScrollUp, 120], [f.zone.ScrollDown, -120]]) {
    const finger = f.at(1, zone);
    f.panel(f.touch.Down, [finger]);
    f.advance(100);
    f.panel(f.touch.Up, [finger]);
    f.advance(1000);
    assert.deepEqual(f.events.splice(0), [move(0.5, 0.5), scroll(direction)]);

    f.panel(f.touch.Down, [finger]);
    f.advance(349);
    assert.deepEqual(f.events, [move(0.5, 0.5), scroll(direction)]);
    f.panel(f.touch.Move, [f.at(finger.id, f.zone.Middle)]);
    f.advance(651);
    const held = f.events.splice(0);
    assert.deepEqual(held, [move(0.5, 0.5), ...Array.from({ length: 8 }, () => scroll(direction))]);
    f.panel(f.touch.Up, [finger]);
    f.advance(1000);
    assert.deepEqual(f.events, []);
    assert.equal(f.timers.size, 0);
  }
});

test('stale and cross-direction callbacks cannot take ownership of a reused touch ID', () => {
  const f = fixture();
  const up = f.at(1, f.zone.ScrollUp);
  const down = f.at(1, f.zone.ScrollDown);
  const other = f.at(2, f.zone.ScrollDown);
  f.panel(f.touch.Down, [up, other]);
  const stale = f.timers.values().next().value.callback;
  f.panel(f.touch.Up, [up]);
  f.advance(350);
  assert.deepEqual(f.events.filter(e => e.delta_y), [scroll(120), scroll(-120), scroll(-120)]);
  f.panel(f.touch.Up, [other]);
  f.panel(f.touch.Down, [down]);
  const before = f.events.length;
  stale();
  assert.equal(f.events.length, before);
  f.advance(350);
  assert.deepEqual(f.events.at(-1), scroll(-120));
  f.panel(f.touch.Up, [down]);
  assert.equal(f.timers.size, 0);
});

for (const reason of ['panel cancel', 'canvas cancel', 'mode switch', 'watch', 'blur', 'exit']) {
  test(`${reason} clears held buttons, queued movement, and repeat timers`, () => {
    const f = fixture();
    const buttons = [f.at(1, f.zone.Left), f.at(2, f.zone.Right), f.at(3, f.zone.Middle)];
    const wheel = f.at(4, f.zone.ScrollUp);
    const canvas = point(5, 60, 40);
    const end = point(5, 80, 60);
    f.panel(f.touch.Down, [...buttons, wheel]);
    f.canvas(f.touch.Down, [canvas]);
    f.canvas(f.touch.Move, [end]);
    const queued = Array.from(f.timers.values(), timer => timer.callback);
    if (reason === 'panel cancel') { f.panel(f.touch.Cancel, []); }
    else if (reason === 'canvas cancel') { f.canvas(f.touch.Cancel, []); }
    else {
      if (reason === 'mode switch') { f.gate.mode = 'trackpad'; }
      if (reason === 'watch') { f.gate.watch = true; }
      if (reason === 'blur') { f.gate.focused = false; }
      if (reason === 'exit') { f.gate.closing = true; }
      f.resetSession();
    }
    const before = f.events.length;
    queued.forEach(run => run());
    f.advance(1000);
    f.canvas(f.touch.Move, [end]);
    f.canvas(f.touch.Up, [end]);
    f.panel(f.touch.Up, [...buttons, wheel]);
    assert.deepEqual(f.events.slice(-3), [release(1), release(2), release(4)]);
    assert.equal(f.events.length, before);
    assert.equal(f.timers.size, 0);
    assert.equal(f.held.size, 0);
    assert.equal(f.releases(), 1);
  });
}

test('returning from a reset requires old panel contacts to lift before fresh input', () => {
  const f = fixture();
  const old = f.at(1, f.zone.ScrollUp);
  const blocked = f.at(2, f.zone.Left);
  const next = f.at(3, f.zone.Middle);
  f.panel(f.touch.Down, [old]);
  f.resetSession();
  f.panel(f.touch.Down, [blocked]);
  f.panel(f.touch.Up, [old]);
  f.advance(1000);
  assert.deepEqual(f.events.splice(0), [move(0.5, 0.5), scroll(120)]);
  f.panel(f.touch.Up, [blocked]);
  f.panel(f.touch.Down, [next]);
  f.panel(f.touch.Up, [next]);
  assert.deepEqual(f.events, [move(0.5, 0.5), press(4), release(4)]);
});

test('a rejected middle press or release resets once and reports where it stopped', () => {
  for (const action of ['mouse_press', 'mouse_release']) {
    const f = fixture();
    const middle = f.at(1, f.zone.Middle);
    f.rejectWhen(e => e.button === 4 && e.action === action);
    f.panel(f.touch.Down, [middle]);
    f.panel(f.touch.Up, [middle]);
    assert.deepEqual(f.middle.at(-1), { down: action === 'mouse_press', queued: false });
    assert.deepEqual(f.events, action === 'mouse_press' ? [] : [move(0.5, 0.5), press(4), release(4)]);
    assert.equal(f.held.size, 0);
    assert.equal(f.releases(), 1);
  }
});

test('scroll repeat checks the session gate and releases a simultaneous button hold', () => {
  const f = fixture();
  const wheel = f.at(1, f.zone.ScrollUp);
  const left = f.at(2, f.zone.Left);
  f.panel(f.touch.Down, [wheel, left]);
  f.gate.focused = false;
  f.advance(1000);
  assert.deepEqual(f.events, [move(0.5, 0.5), scroll(120), move(0.5, 0.5), press(1), release(1)]);
  assert.equal(f.releases(), 1);
  assert.equal(f.timers.size, 0);
});

test('the former handle position is open for pointer movement', () => {
  const f = fixture();
  const layout = f.layoutAtSize();
  const left = f.at(1, f.zone.Left, layout);
  const right = f.at(1, f.zone.Right, layout);
  const formerGrip = point(1, (left.x + right.x) / 2, left.y - 45 * layout.scale);
  assert.equal(f.hit(formerGrip.x, formerGrip.y, layout.areas), f.zone.Gap);
  f.canvas(f.touch.Down, [formerGrip]);
  const end = point(formerGrip.id, formerGrip.x + 40, formerGrip.y + 10);
  f.canvas(f.touch.Move, [end]);
  f.canvas(f.touch.Up, [end]);
  assert.deepEqual(f.events, [move(0.54, 0.52)]);
});

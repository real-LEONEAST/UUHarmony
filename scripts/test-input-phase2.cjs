const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const read = name => fs.readFileSync(path.join(pages, name), 'utf8');
const sources = ['MobileInput.ts', 'InputOwnershipArbiter.ts', 'GamepadInput.ts', 'CameraGesture.ts'];
const model = sources.map(name => read(name)
  .replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '')).join('\n');
const code = stripTypeScriptTypes(model + `
  ({ MobileInput, InputOwnershipArbiter, GamepadInput, CameraGesture,
    cameraAutoHidePolicy, cameraDragButton, cameraNormalizedPoint });
`, { mode: 'transform' });
const {
  InputOwnershipArbiter, GamepadInput, CameraGesture,
  cameraAutoHidePolicy, cameraDragButton, cameraNormalizedPoint,
} = vm.runInNewContext(code);
const point = (id, x, y) => ({ id, x, y });

function arbiterFixture() {
  const changes = [];
  const batches = [];
  let failures = 0;
  const arbiter = new InputOwnershipArbiter(batch => { changes.push(...batch.map(c => ({ ...c }))); return true; }, () => { failures++; });
  const send = (owner, events) => arbiter.sendOwned(owner, events, arbiter.generation(), batch => { batches.push([...batch].map(e => ({ ...e }))); return true; });
  return { arbiter, changes, batches, failures: () => failures, send };
}

test('side mouse buttons 8 and 16 press, release and release_all while 3 stays invalid', () => {
  const f = arbiterFixture();
  assert.equal(f.arbiter.acquire('owner', ['m:8', 'm:16'], f.arbiter.generation()), true);
  assert.deepEqual(f.changes, [{ token: 'm:8', down: true }, { token: 'm:16', down: true }]);
  assert.equal(f.arbiter.held('m:8'), 1);
  assert.equal(f.arbiter.held('m:16'), 1);
  f.changes.length = 0;
  assert.equal(f.arbiter.releaseOwner('owner', f.arbiter.generation()), true);
  assert.deepEqual(f.changes, [{ token: 'm:16', down: false }, { token: 'm:8', down: false }]);
  assert.equal(f.arbiter.held('m:8'), 0);

  assert.equal(f.arbiter.acquire('bad', ['m:3'], f.arbiter.generation()), false);
  assert.equal(f.failures(), 0, 'token validation rejects before failing closed');

  assert.equal(f.send('buttons', [{ action: 'mouse_press', button: 8 }, { action: 'mouse_press', button: 16 }]), true);
  assert.deepEqual(f.batches.at(-1), [{ action: 'mouse_press', button: 8 }, { action: 'mouse_press', button: 16 }]);
  assert.equal(f.send('buttons', [{ action: 'mouse_release', button: 8 }, { action: 'mouse_release', button: 16 }]), true);
  assert.equal(f.send('wheel', [{ action: 'mouse_scroll', delta_x: 0, delta_y: 165 }]), true);
  assert.equal(f.send('wheel', [{ action: 'mouse_scroll', delta_x: 0, delta_y: -165 }]), true);
  assert.deepEqual(f.batches.slice(-2), [
    [{ action: 'mouse_scroll', delta_x: 0, delta_y: 165 }],
    [{ action: 'mouse_scroll', delta_x: 0, delta_y: -165 }],
  ]);
});

test('rust wire keeps the 1/2/4 side-button set and still rejects 3', () => {
  const rust = fs.readFileSync(path.join(__dirname, '../rust/src/input.rs'), 'utf8');
  assert.match(rust, /matches!\(\*n, 1 \| 2 \| 4 \| 8 \| 16\)/);
  assert.match(rust, /for button in \[8, 16\]/);
});

function gamepadFixture() {
  const events = [];
  const pad = new GamepadInput(batch => { events.push(...batch.map(e => ({ ...e }))); return true; });
  const last = () => events.at(-1);
  return { pad, events, last };
}

test('virtual gamepad attaches, keeps guide separate from LS, and resets/releases', () => {
  const f = gamepadFixture();
  assert.equal(f.pad.virtualKey('g:1024', true), true);
  assert.deepEqual(f.events[0], { action: 'gpd_connect', index: 0 });
  assert.equal(f.last().buttons, 1024);
  assert.equal(f.last().left_thumb_x, 0);
  f.pad.virtualKey('g:64', true);
  assert.equal(f.last().buttons, 1024 | 64, 'guide and LS coexist as buttons');
  f.pad.virtualKey('g:1024', false);
  assert.equal(f.last().buttons, 64);

  f.events.length = 0;
  f.pad.reset();
  assert.deepEqual(f.events.map(e => e.action), ['gpd_update', 'gpd_disconnect']);
  assert.equal(f.events[0].left_thumb_x, 0);
  assert.equal(f.events[0].left_thumb_y, 0);
  f.pad.virtualKey('g:4096', true);
  assert.deepEqual(f.events.at(-1).action, 'gpd_update');
  assert.deepEqual(f.events.at(-1).buttons, 4096);
  assert.ok(f.events.some(e => e.action === 'gpd_connect'), 're-attaches after reset');
});

test('virtual axes carry continuous strength, diagonals and triggers without clobbering physical state', () => {
  const f = gamepadFixture();
  f.pad.virtualAxis('ga:ls:x:1', true, 0.5);
  assert.equal(f.last().left_thumb_x, Math.round(0.5 * 32767));
  f.pad.virtualAxis('ga:ls:y:-1', true, 1);
  assert.equal(f.last().left_thumb_y, 32767, 'up token maps to positive wire Y');
  assert.equal(f.last().left_thumb_x, Math.round(0.5 * 32767), 'diagonal keeps X');
  f.pad.virtualAxis('ga:ls:x:1', true, 1);
  assert.equal(f.last().left_thumb_x, 32767, 'repeated down updates amplitude');

  f.pad.virtualAxis('ga:rs:x:-1', true, 0.25);
  assert.equal(f.last().right_thumb_x, Math.round(-0.25 * 32768));

  f.pad.axis(0, 0, 0.25);
  assert.equal(f.last().left_thumb_x, Math.round(Math.min(1, 1 + 0.25) * 32767), 'physical and virtual add, never overwrite');

  f.pad.virtualKey('gt:1', true);
  assert.equal(f.last().left_trigger, 255, 'digital trigger');
  f.pad.axis(0, 5, 0.5);
  assert.equal(f.last().left_trigger, 255, 'virtual trigger keeps priority over a physical axis');
  f.pad.virtualKey('gt:1', false);
  f.pad.axis(0, 5, 0.5);
  assert.equal(f.last().left_trigger, Math.round(255 * 0.5), 'physical trigger resumes after virtual release');

  f.pad.virtualKey('g:4096', true);
  assert.equal(f.last().buttons & 4096, 4096, 'button and axis concurrency');
  f.pad.virtualAxis('ga:ls:y:-1', false);
  assert.equal(f.last().left_thumb_y, 0, 'releasing the Y token recenters only Y');
  assert.equal(f.last().left_thumb_x, Math.round(Math.min(1, 1.25) * 32767), 'releasing one axis leaves the other');
});

test('camera policy follows only a real cursor signal and maps drag/letterbox input', () => {
  assert.deepEqual({ ...cameraAutoHidePolicy(true, true) }, { cameraMode: true, hideControls: false });
  assert.deepEqual({ ...cameraAutoHidePolicy(true, false) }, { cameraMode: false, hideControls: true });
  assert.deepEqual({ ...cameraAutoHidePolicy(true, undefined) }, { cameraMode: undefined, hideControls: false });
  assert.deepEqual({ ...cameraAutoHidePolicy(false, false) }, { cameraMode: undefined, hideControls: false });

  assert.deepEqual(
    ['mouse', 'left', 'right', 'middle', 'other'].map(cameraDragButton),
    [0, 1, 2, 4, 0]);
  assert.deepEqual({ ...cameraNormalizedPoint(500, 250, 1000, 500, 640, 480) }, { x: 0.5, y: 0.5 });
  assert.equal(cameraNormalizedPoint(2, 2, 1000, 500, 640, 480), undefined, 'letterbox bar');
  const near = cameraNormalizedPoint(166.7, 0.4, 1000, 500, 640, 480);
  assert.ok(near && near.x >= 0 && near.y >= 0);
});

test('camera drag presses the configured button, moves, releases, and can click on a tap', () => {
  const sent = [];
  const press = (button, down) => { sent.push([down ? 'down' : 'up', button]); return true; };
  const relative = (dx, dy) => { sent.push(['relative', dx, dy]); return true; };
  const absolute = (x, y) => { sent.push(['absolute', x, y]); return true; };
  const camera = new CameraGesture(relative, () => { sent.push(['failure']); }, press, absolute);
  camera.setFrame(640, 480);
  assert.equal(camera.configure({ zone: 'right_half', sensitivityX: 1, sensitivityY: 1, dragType: 'right', mouseMove: 'relative' }), true);
  assert.equal(camera.begin(1, 100, 100, 1000, 500, camera.epoch()), false, 'left half stays normal touch');
  assert.equal(camera.begin(2, 700, 250, 1000, 500, camera.epoch()), true);
  assert.equal(camera.move(2, 710, 250, camera.epoch()), true);
  assert.equal(camera.end(2), true);
  assert.deepEqual(sent.slice(0, 2), [['down', 2], ['relative', 10, 0]]);
  assert.deepEqual(sent.at(-1), ['up', 2]);

  sent.length = 0;
  camera.configure({ zone: 'full', sensitivityX: 1, sensitivityY: 1, dragType: 'middle', mouseMove: 'absolute', moveToClick: true });
  camera.begin(3, 500, 250, 1000, 500, camera.epoch());
  camera.move(3, 510, 250, camera.epoch());
  camera.end(3);
  assert.deepEqual(sent.filter(e => e[0] === 'absolute').at(-1)[0], 'absolute');
  assert.deepEqual(sent[0], ['absolute', 0.5, 0.5]);
  assert.deepEqual(sent[1], ['down', 4]);
  assert.deepEqual(sent.at(-1), ['up', 4]);

  sent.length = 0;
  camera.configure({ zone: 'full', sensitivityX: 1, sensitivityY: 1, dragType: 'mouse', mouseMove: 'relative', moveToClick: true });
  camera.begin(4, 500, 250, 1000, 500, camera.epoch());
  camera.end(4);
  assert.deepEqual(sent, [['down', 1], ['up', 1]], 'tap with no drag clicks once');

  sent.length = 0;
  camera.begin(5, 500, 250, 1000, 500, camera.epoch());
  camera.reset();
  assert.deepEqual(sent, [], 'mouse drag has no held button to release');
});

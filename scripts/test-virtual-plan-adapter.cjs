const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const readPage = (name) => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', name), 'utf8');
const modelCode = readPage('VirtualKeyModel.ts').replace(/^export /gm, '');
const adapterCode = readPage('UuPlanAdapter.ts')
  .replace(/^import .*$/gm, '')
  .replace(/^export /gm, '');
const code = stripTypeScriptTypes(`${modelCode}\n${adapterCode}\n({ adaptUuPlan });`);

const { adaptUuPlan } = vm.runInNewContext(code, {
  Math, Number, Array, String, Object, JSON, Set, console,
});

const control = (overrides = {}) => ({
  type: 'single_key',
  label: 'W',
  display_name: 'W',
  icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 1 },
  ...overrides,
});

const plan = (controls, extra = {}) => JSON.stringify({
  config_info: { name: '官方方案', source: 'official' },
  virtual_keys: controls,
  ...extra,
});

const adaptOfficial = (controls, extra) => adaptUuPlan(plan(controls, extra), 'official');

test('bundled default plan adapts as official with 13 controls', () => {
  const raw = fs.readFileSync(path.join(__dirname, '../entry/src/main/resources/rawfile/virtual-key-default.json'), 'utf8');
  const result = adaptUuPlan(raw, 'official');
  assert.equal(result.ok, true, result.error);
  assert.equal(result.error, '');
  assert.equal(result.plan.controls.length, 13);
  assert.notEqual(result.error, 'invalid_id');
});

test('official plan normalizes missing, null, empty, numeric and duplicate ids', () => {
  const result = adaptOfficial([
    control({ label: 'A' }),
    control({ label: 'B', id: null }),
    control({ label: 'C', id: '' }),
    control({ label: 'D', id: 42 }),
    control({ label: 'E', id: 'dup' }),
    control({ label: 'F', id: 'dup' }),
    control({ label: 'G', id: 'dup' }),
  ]);
  assert.equal(result.ok, true, result.error);
  const ids = result.plan.controls.map((item) => item.id);
  assert.equal(ids.length, 7);
  for (const id of ids) {
    assert.equal(typeof id, 'string');
    assert.ok(id.length > 0, 'generated id must not be empty');
  }
  assert.equal(new Set(ids).size, ids.length, 'all ids must be unique');
  assert.equal(result.plan.controls[3].id, '42');
  assert.equal(result.plan.controls[4].id, 'dup');
  assert.notEqual(result.plan.controls[5].id, 'dup');
  assert.notEqual(result.plan.controls[6].id, 'dup');
});

test('folder references resolve for string and numeric owner ids', () => {
  const result = adaptOfficial([
    control({ label: 'Grp', type: 'collection_table', id: 'grp' }),
    control({ label: 'W', id: 'child-a', collection_info: { owner_id: 'grp', index: 0 } }),
    control({ label: 'A', type: 'collection_round', id: 10 }),
    control({ label: 'S', id: 'child-b', collection_info: { owner_id: 10, index: 0 } }),
  ]);
  assert.equal(result.ok, true, result.error);
  const byId = new Map(result.plan.controls.map((item) => [item.id, item]));
  assert.equal(byId.get('child-a').ownerId, 'grp');
  assert.equal(byId.get('grp').kind, 'folder_list');
  assert.equal(byId.get('child-b').ownerId, '10');
  assert.equal(byId.get('10').kind, 'folder_round');
});

test('valid official string ids are preserved', () => {
  const result = adaptOfficial([
    control({ label: 'W', id: 'alpha' }),
    control({ label: 'A', id: 'beta' }),
  ]);
  assert.equal(result.ok, true, result.error);
  assert.equal(result.plan.controls.map((item) => item.id).join(','), 'alpha,beta');
});

test('illegal ids still fail with invalid_id', () => {
  assert.equal(adaptOfficial([control({ id: { a: 1 } })]).error, 'invalid_id');
  assert.equal(adaptOfficial([control({ id: true })]).error, 'invalid_id');
  assert.equal(adaptOfficial([control({ id: 'a\u0001b' })]).error, 'invalid_id');
  assert.equal(adaptOfficial([control({ id: 'x'.repeat(129) })]).error, 'invalid_id');
  assert.equal(adaptOfficial([control({ id: 1.5 })]).error, 'invalid_id');
});

test('existing control count and position limits are unchanged', () => {
  const tooMany = Array.from({ length: 129 }, (_, index) => control({ label: 'W', id: `c-${index}` }));
  assert.equal(adaptOfficial(tooMany).error, 'invalid_controls');

  const outOfRange = control({ id: 'pos' });
  outOfRange.icon.position.rel_x = 101;
  assert.equal(adaptOfficial([outOfRange]).error, 'invalid_position');
});

test('official plan with UTF-8 BOM adapts successfully', () => {
  const raw = '\uFEFF' + plan([control({ label: 'W', id: 'bom' })]);
  const result = adaptUuPlan(raw, 'official');
  assert.equal(result.ok, true, result.error);
  assert.equal(result.plan.controls.length, 1);
  assert.equal(result.plan.controls[0].id, 'bom');
  assert.equal(result.plan.name, '官方方案');
});

test('percentage alpha is normalized to 0..1', () => {
  const result = adaptOfficial([
    control({ label: 'W', id: 'a', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 0.5 } }),
    control({ label: 'A', id: 'b', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 50 } }),
    control({ label: 'S', id: 'c', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 100 } }),
    control({ label: 'D', id: 'd', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 0 } }),
    control({ label: 'E', id: 'e', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha: 1 } }),
  ]);
  assert.equal(result.ok, true, result.error);
  const opacity = result.plan.controls.map((item) => item.opacity);
  assert.equal(opacity.join(','), '0.5,0.5,1,0,1');
});

test('missing alpha still defaults to 1 while invalid alpha fails', () => {
  const noAlpha = adaptOfficial([
    control({ label: 'W', id: 'no-alpha', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30 } }),
  ]);
  assert.equal(noAlpha.ok, true, noAlpha.error);
  assert.equal(noAlpha.plan.controls[0].opacity, 1);

  const invalid = [-1, 101, '50', NaN];
  for (const alpha of invalid) {
    const result = adaptOfficial([
      control({ label: 'W', id: 'bad', icon: { position: { layout: 'global', rel_x: 50, rel_y: 50 }, radius: 30, alpha } }),
    ]);
    assert.equal(result.ok, false, `alpha=${String(alpha)} must fail`);
    assert.equal(result.error, 'invalid_alpha', `alpha=${String(alpha)}`);
  }
});

const { test } = require('node:test');
const path = require('node:path');
const { loadPlanModules, loadRuntime, selfTest, runtimeTests, summarizeCorpus, adaptStats } = require('./test-virtual-plan-corpus.cjs');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');

test('official control types, keys, macros, camera and round trip', () => {
  const result = selfTest();
  if (result && typeof result.then === 'function') { return result; }
});

test('runtime touch ownership, locking, direction, wheel, macro and suspend', async () => {
  await runtimeTests();
});

test('rejects malformed input without losing the typed model', () => {
  const api = loadPlanModules();
  const adapt = (raw) => api.adaptUuPlan(raw, 'official');
  if (typeof api.adaptUuPlan !== 'function') { throw new Error('adapter missing'); }
  if (api.adaptUuPlan('', 'official').ok) { throw new Error('empty must fail'); }
  if (api.adaptUuPlan('{', 'official').ok) { throw new Error('json'); }
  const deep = '['.repeat(40) + ']'.repeat(40);
  if (api.adaptUuPlan(deep, 'official').error !== 'size_or_depth') { throw new Error('depth'); }
});

test('corpus summary shape is stable without an external corpus', () => {
  const api = loadPlanModules();
  const raw = JSON.stringify({ config_info: { name: 't' }, virtual_keys: [{ type: 'single_key', label: 'W', icon: { position: { layout: 'global', rel_x: 1, rel_y: 1 }, radius: 20 } }] });
  const stats = adaptStats(api, raw);
  if (!stats.ok || stats.controls !== 1) { throw new Error('stats'); }
  if (typeof summarizeCorpus !== 'function') { throw new Error('summary'); }
});

test('official catalogue identity is preferred over names', () => {
  const fs = require('node:fs');
  const source = fs.readFileSync(path.join(pages, 'VirtualPlanStore.ets'), 'utf8');
  if (!source.includes('item.identity===identity')) { throw new Error('identity match missing'); }
  if (!source.includes('keepDraft')) { throw new Error('draft preservation missing'); }
  if (source.includes('ROCO_SHA256')) { throw new Error('sha whitelist should be gone'); }
});

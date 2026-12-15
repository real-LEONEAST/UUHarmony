const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const modelCode = fs
  .readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/SwipeBackspaceModel.ts'), 'utf8')
  .replace(/^export /gm, '');
const code = stripTypeScriptTypes(modelCode + `
  ({ splitCodePoints, DraftSwipeBackspaceSession, LiveSwipeBackspaceTracker,
     DEFAULT_SWIPE_STEP_PX, RECENT_CHARS_LIMIT });
`);

const {
  splitCodePoints,
  DraftSwipeBackspaceSession,
  LiveSwipeBackspaceTracker,
  DEFAULT_SWIPE_STEP_PX,
  RECENT_CHARS_LIMIT,
} = vm.runInNewContext(code, {
  Math, Number, Array, String, Object, JSON, console,
});

const same = (actual, expected) => assert.equal(JSON.stringify(actual), JSON.stringify(expected));
const noSurrogate = text => {
  for (let index = 0; index < text.length; index += 1) {
    const code = text.charCodeAt(index);
    if (code >= 0xD800 && code <= 0xDBFF) {
      const next = text.charCodeAt(index + 1);
      if (!(next >= 0xDC00 && next <= 0xDFFF)) {
        return false;
      }
      index += 1;
    } else if (code >= 0xDC00 && code <= 0xDFFF) {
      return false;
    }
  }
  return true;
};

test('splitCodePoints keeps surrogate pairs intact', () => {
  same(splitCodePoints('a😀b👍'), ['a', '😀', 'b', '👍']);
  same(splitCodePoints('中文'), ['中', '文']);
  same(splitCodePoints(''), []);
});

test('draft mode: a tap deletes exactly one code point', () => {
  const session = new DraftSwipeBackspaceSession();
  session.begin('abc', 3, 3, 100);
  const res = session.stepDelete();
  assert.equal(res.changed, true);
  assert.equal(res.text, 'ab');
  assert.equal(res.cursor, 2);
});

test('draft mode: repeated deletes stop cleanly at the start', () => {
  const session = new DraftSwipeBackspaceSession();
  session.begin('abc', 3, 3, 100);
  same([session.stepDelete().text, session.stepDelete().text, session.stepDelete().text], ['ab', 'a', '']);
  const extra = session.stepDelete();
  assert.equal(extra.changed, false);
  assert.equal(extra.text, '');
  assert.equal(extra.cursor, 0);
});

test('draft mode: a left swipe deletes one code point per step', () => {
  const session = new DraftSwipeBackspaceSession();
  const step = DEFAULT_SWIPE_STEP_PX;
  session.begin('abcdef', 6, 6, 200);
  const res = session.move(200 - step * 3);
  assert.equal(session.swiping, true);
  assert.equal(res.changed, true);
  assert.equal(res.text, 'abc');
  assert.equal(res.cursor, 3);
});

test('draft mode: a right swipe before release restores step by step', () => {
  const session = new DraftSwipeBackspaceSession();
  const step = DEFAULT_SWIPE_STEP_PX;
  session.begin('abcde', 5, 5, 200);
  session.move(200 - step * 2);
  assert.equal(session.text, 'abc');
  let res = session.move(200 - step);
  assert.equal(res.text, 'abcd');
  assert.equal(res.cursor, 4);
  res = session.move(200);
  assert.equal(res.text, 'abcde');
  assert.equal(res.cursor, 5);
});

test('draft mode: partial restore then left then right keeps order', () => {
  const session = new DraftSwipeBackspaceSession();
  const step = DEFAULT_SWIPE_STEP_PX;
  session.begin('abcdef', 6, 6, 200);
  session.move(200 - step * 4);
  assert.equal(session.text, 'ab');
  assert.equal(session.move(200 - step * 3).text, 'abc');
  assert.equal(session.move(200 - step * 4).text, 'ab');
  assert.equal(session.move(200 - step * 3).text, 'abc');
  assert.equal(session.move(200 - step * 2).text, 'abcd');
});

test('draft mode: mid-cursor delete and restore', () => {
  const session = new DraftSwipeBackspaceSession();
  session.begin('abcd', 2, 2, 100);
  const deleted = session.stepDelete();
  assert.equal(deleted.text, 'acd');
  assert.equal(deleted.cursor, 1);
  const restored = session.stepRestore();
  assert.equal(restored.text, 'abcd');
  assert.equal(restored.cursor, 2);
});

test('draft mode: selected range is deleted and restored in order', () => {
  const session = new DraftSwipeBackspaceSession();
  session.begin('abcd', 1, 3, 100);
  const deleted = session.stepDelete();
  assert.equal(deleted.text, 'ad');
  assert.equal(deleted.cursor, 1);
  assert.equal(session.stepRestore().text, 'abd');
  const restored = session.stepRestore();
  assert.equal(restored.text, 'abcd');
  assert.equal(restored.cursor, 3);
  assert.equal(session.stepRestore().changed, false);
});

test('draft mode: emoji delete and restore stay on code points', () => {
  const session = new DraftSwipeBackspaceSession();
  session.begin('😀👍', 4, 4, 100);
  const first = session.stepDelete();
  assert.equal(first.text, '😀');
  assert.equal(first.cursor, 2);
  assert.equal(noSurrogate(first.text), true);
  const second = session.stepDelete();
  assert.equal(second.text, '');
  assert.equal(second.cursor, 0);
  assert.equal(session.stepRestore().text, '😀');
  const restored = session.stepRestore();
  assert.equal(restored.text, '😀👍');
  assert.equal(restored.cursor, 4);
  assert.equal(noSurrogate(restored.text), true);
});

test('draft mode: swiping past the start is safe and restores only what was deleted', () => {
  const session = new DraftSwipeBackspaceSession();
  const step = DEFAULT_SWIPE_STEP_PX;
  session.begin('ab', 2, 2, 100);
  session.stepDelete();
  session.stepDelete();
  const over = session.move(100 - step * 10);
  assert.equal(over.changed, false);
  assert.equal(over.text, '');
  const back = session.move(100);
  assert.equal(back.text, 'ab');
  assert.equal(back.cursor, 2);
  const extra = session.move(100 + step * 10);
  assert.equal(extra.changed, false);
  assert.equal(extra.text, 'ab');
});

test('draft mode: reanchor keeps hold-deleted characters and restores on right swipe', () => {
  const session = new DraftSwipeBackspaceSession();
  const step = DEFAULT_SWIPE_STEP_PX;
  session.begin('abcdef', 6, 6, 0);
  session.stepDelete();
  session.stepDelete();
  session.stepDelete();
  assert.equal(session.text, 'abc');
  assert.equal(session.cursor, 3);
  assert.equal(session.deletedStack.length, 3);

  session.reanchor(0);
  assert.equal(session.swiping, true);
  assert.equal(session.deletedStack.length, 3);
  assert.equal(session.text, 'abc');

  assert.equal(session.move(step).text, 'abcd');
  assert.equal(session.cursor, 4);
  assert.equal(session.move(step * 2).text, 'abcde');
  assert.equal(session.cursor, 5);
  const full = session.move(step * 3);
  assert.equal(full.text, 'abcdef');
  assert.equal(full.cursor, 6);
  assert.equal(session.deletedStack.length, 0);
  assert.equal(session.move(step * 4).changed, false);
});

test('draft mode: reanchor from a mid-cursor hold restores in order', () => {
  const session = new DraftSwipeBackspaceSession();
  session.begin('abcd', 2, 2, 0);
  session.stepDelete();
  session.stepDelete();
  assert.equal(session.text, 'cd');
  session.reanchor(0);
  assert.equal(session.move(DEFAULT_SWIPE_STEP_PX).text, 'acd');
  const restored = session.move(DEFAULT_SWIPE_STEP_PX * 2);
  assert.equal(restored.text, 'abcd');
  assert.equal(restored.cursor, 2);
});

test('draft mode: end() drops the restore stack for the next gesture', () => {
  const session = new DraftSwipeBackspaceSession();
  session.begin('abc', 3, 3, 100);
  session.stepDelete();
  session.stepDelete();
  assert.equal(session.text, 'a');
  session.end();
  const res = session.move(200);
  assert.equal(res.changed, false);
  assert.equal(res.text, 'a');
  assert.equal(session.stepRestore().changed, false);
});

test('live mode: recordCommit then swipe delete and restore in order', () => {
  const tracker = new LiveSwipeBackspaceTracker();
  const step = DEFAULT_SWIPE_STEP_PX;
  tracker.recordCommit('abc');
  tracker.begin(100);
  const deleted = tracker.move(100 - step * 2);
  same(deleted.map(a => a.kind), ['backspace', 'backspace']);
  assert.equal(tracker.swiping, true);
  const restored = tracker.move(100);
  same(restored.map(a => a.kind), ['commit', 'commit']);
  same(restored.map(a => a.text), ['b', 'c']);
  same(tracker.recentChars, ['a', 'b', 'c']);
  tracker.end();
});

test('live mode: empty buffer still sends backspace but cannot restore', () => {
  const tracker = new LiveSwipeBackspaceTracker();
  const step = DEFAULT_SWIPE_STEP_PX;
  tracker.begin(100);
  same(tracker.move(100 - step).map(a => a.kind), ['backspace']);
  const restored = tracker.move(100);
  same(restored.map(a => a.kind), ['none']);
  same(tracker.recentChars, []);
});

test('live mode: invalidateHistory drops committed history for later gestures', () => {
  const tracker = new LiveSwipeBackspaceTracker();
  const step = DEFAULT_SWIPE_STEP_PX;
  tracker.recordCommit('abc');
  tracker.begin(100);
  tracker.move(100 - step);
  tracker.end();
  tracker.invalidateHistory();
  same(tracker.recentChars, []);
  tracker.begin(100 - step);
  const restored = tracker.move(100);
  same(restored.map(a => a.kind), ['none']);
  same(tracker.deletedStack, []);
});

test('live mode: emoji commits are tracked as single code points', () => {
  const tracker = new LiveSwipeBackspaceTracker();
  const step = DEFAULT_SWIPE_STEP_PX;
  tracker.recordCommit('😀👍');
  same(tracker.recentChars, ['😀', '👍']);
  tracker.begin(100);
  same(tracker.move(100 - step).map(a => a.kind), ['backspace']);
  const restored = tracker.move(100);
  same(restored.map(a => a.text), ['👍']);
  same(tracker.recentChars, ['😀', '👍']);
});

test('live mode: recentChars keeps only the latest 256 code points', () => {
  const tracker = new LiveSwipeBackspaceTracker();
  let text = '';
  for (let index = 0; index < 300; index += 1) {
    text += String.fromCharCode(0x4e00 + index);
  }
  tracker.recordCommit(text);
  assert.equal(tracker.recentChars.length, RECENT_CHARS_LIMIT);
  assert.equal(tracker.recentChars[0], String.fromCharCode(0x4e00 + 44));
  assert.equal(tracker.recentChars[RECENT_CHARS_LIMIT - 1], String.fromCharCode(0x4e00 + 299));
});

// Pure, ArkUI-independent backspace gesture state machines used by the remote
// keyboard dock. The draft session edits an in-app draft string; the live
// tracker mirrors characters that were already committed to the remote IME so
// a right swipe can re-commit them. Both work in whole Unicode code points.

export const DEFAULT_SWIPE_STEP_PX: number = 14;
export const SWIPE_ENTER_THRESHOLD_PX: number = 12;
export const RECENT_CHARS_LIMIT: number = 256;

export interface SwipeStepResult {
  changed: boolean;
  text: string;
  cursor: number;
}

export interface LiveSwipeAction {
  kind: string;
  text: string;
}

export function splitCodePoints(text: string): string[] {
  const result: string[] = [];
  let index = 0;
  while (index < text.length) {
    const high = text.charCodeAt(index);
    let size = 1;
    if (high >= 0xD800 && high <= 0xDBFF && index + 1 < text.length) {
      const low = text.charCodeAt(index + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        size = 2;
      }
    }
    result.push(text.slice(index, index + size));
    index += size;
  }
  return result;
}

function clamp(value: number, min: number, max: number): number {
  if (!Number.isFinite(value)) {
    return min;
  }
  if (value < min) {
    return min;
  }
  if (value > max) {
    return max;
  }
  return value;
}

function previousBoundary(text: string, cursor: number): number {
  let cut = cursor - 1;
  if (cut > 0) {
    const low = text.charCodeAt(cut);
    const high = text.charCodeAt(cut - 1);
    if (low >= 0xDC00 && low <= 0xDFFF && high >= 0xD800 && high <= 0xDBFF) {
      cut = cut - 1;
    }
  }
  return cut;
}

// Draft (batch) mode: the deleted characters are kept so that a right swipe
// before releasing the finger can splice them back at the exact cursor.
export class DraftSwipeBackspaceSession {
  text: string = '';
  cursor: number = 0;
  anchorX: number = 0;
  swiping: boolean = false;
  deletedStack: string[] = [];
  private pendingSelection: boolean = false;
  private selectionStart: number = 0;
  private selectionEnd: number = 0;

  begin(text: string, start: number, end: number, touchX: number): void {
    this.text = text;
    const length = text.length;
    const from = clamp(Math.floor(start), 0, length);
    const to = clamp(Math.floor(end), 0, length);
    this.selectionStart = from < to ? from : to;
    this.selectionEnd = from < to ? to : from;
    this.pendingSelection = this.selectionStart !== this.selectionEnd;
    this.cursor = this.selectionEnd;
    this.anchorX = touchX;
    this.swiping = false;
    this.deletedStack = [];
  }

  stepDelete(): SwipeStepResult {
    if (this.pendingSelection) {
      this.pendingSelection = false;
      const removed = splitCodePoints(this.text.slice(this.selectionStart, this.selectionEnd));
      // Push right-to-left so the leftmost character sits on top of the stack;
      // restoring then re-inserts the selection in its original order.
      let index = removed.length - 1;
      while (index >= 0) {
        this.deletedStack.push(removed[index]);
        index -= 1;
      }
      this.text = this.text.slice(0, this.selectionStart) + this.text.slice(this.selectionEnd);
      this.cursor = this.selectionStart;
      return { changed: true, text: this.text, cursor: this.cursor };
    }
    if (this.cursor <= 0) {
      this.cursor = 0;
      return { changed: false, text: this.text, cursor: this.cursor };
    }
    const cut = previousBoundary(this.text, this.cursor);
    this.deletedStack.push(this.text.slice(cut, this.cursor));
    this.text = this.text.slice(0, cut) + this.text.slice(this.cursor);
    this.cursor = cut;
    return { changed: true, text: this.text, cursor: this.cursor };
  }

  stepRestore(): SwipeStepResult {
    if (this.deletedStack.length === 0) {
      return { changed: false, text: this.text, cursor: this.cursor };
    }
    const ch: string = this.deletedStack[this.deletedStack.length - 1];
    this.deletedStack.pop();
    this.text = this.text.slice(0, this.cursor) + ch + this.text.slice(this.cursor);
    this.cursor += ch.length;
    return { changed: true, text: this.text, cursor: this.cursor };
  }

  move(touchX: number, stepPx: number = DEFAULT_SWIPE_STEP_PX): SwipeStepResult {
    const step = stepPx > 0 ? stepPx : DEFAULT_SWIPE_STEP_PX;
    let changed = false;
    const delta = touchX - this.anchorX;
    if (delta <= -step) {
      this.swiping = true;
      let count = Math.floor(-delta / step);
      while (count > 0) {
        if (this.stepDelete().changed) {
          changed = true;
        }
        this.anchorX -= step;
        count -= 1;
      }
    } else if (delta >= step) {
      let count = Math.floor(delta / step);
      while (count > 0) {
        if (this.stepRestore().changed) {
          changed = true;
        }
        this.anchorX += step;
        count -= 1;
      }
    } else if (delta <= -SWIPE_ENTER_THRESHOLD_PX) {
      this.swiping = true;
    }
    return { changed: changed, text: this.text, cursor: this.cursor };
  }

  // The long-press repeat deletes characters before a PanGesture takes over.
  // Re-anchor the swipe origin without dropping the restore stack so that a
  // right swipe after a hold still restores every character it deleted.
  reanchor(x: number): void {
    this.anchorX = Number.isFinite(x) ? x : 0;
    this.swiping = true;
  }

  end(): void {
    this.deletedStack = [];
    this.pendingSelection = false;
    this.swiping = false;
  }
}

// Live mode: the remote owns the real text, so the tracker only remembers the
// characters this dock committed. A left swipe sends Backspace; a right swipe
// re-commits the characters it saw deleted.
export class LiveSwipeBackspaceTracker {
  recentChars: string[] = [];
  deletedStack: string[] = [];
  anchorX: number = 0;
  swiping: boolean = false;

  recordCommit(text: string): void {
    const points = splitCodePoints(text);
    let index = 0;
    while (index < points.length) {
      this.recentChars.push(points[index]);
      index += 1;
    }
    const excess = this.recentChars.length - RECENT_CHARS_LIMIT;
    if (excess > 0) {
      this.recentChars.splice(0, excess);
    }
  }

  invalidateHistory(): void {
    this.recentChars = [];
  }

  begin(touchX: number): void {
    this.deletedStack = [];
    this.anchorX = touchX;
    this.swiping = false;
  }

  stepDelete(): LiveSwipeAction {
    if (this.recentChars.length > 0) {
      const ch: string = this.recentChars[this.recentChars.length - 1];
      this.recentChars.pop();
      this.deletedStack.push(ch);
    }
    return { kind: 'backspace', text: '' };
  }

  stepRestore(): LiveSwipeAction {
    if (this.deletedStack.length === 0) {
      return { kind: 'none', text: '' };
    }
    const ch: string = this.deletedStack[this.deletedStack.length - 1];
    this.deletedStack.pop();
    this.recentChars.push(ch);
    return { kind: 'commit', text: ch };
  }

  move(touchX: number, stepPx: number = DEFAULT_SWIPE_STEP_PX): LiveSwipeAction[] {
    const step = stepPx > 0 ? stepPx : DEFAULT_SWIPE_STEP_PX;
    const actions: LiveSwipeAction[] = [];
    const delta = touchX - this.anchorX;
    if (delta <= -step) {
      this.swiping = true;
      let count = Math.floor(-delta / step);
      while (count > 0) {
        actions.push(this.stepDelete());
        this.anchorX -= step;
        count -= 1;
      }
    } else if (delta >= step) {
      let count = Math.floor(delta / step);
      while (count > 0) {
        actions.push(this.stepRestore());
        this.anchorX += step;
        count -= 1;
      }
    } else if (delta <= -SWIPE_ENTER_THRESHOLD_PX) {
      this.swiping = true;
    }
    return actions;
  }

  reanchor(x: number): void {
    this.anchorX = Number.isFinite(x) ? x : 0;
    this.swiping = true;
  }

  end(): void {
    this.deletedStack = [];
    this.swiping = false;
  }
}


// Pure key-name shortcut model shared by the on-screen keyboard dock, the PC
// detached keyboard window and the persistence layer. No Chinese labels here:
// display strings are generated from modifier names plus a key name.

export interface KeyboardDockOffset {
  x: number;
  y: number;
}

export interface DraftDeleteResult {
  text: string;
  cursor: number;
}

export interface ShortcutKeyChoice {
  label: string;
  code: number;
}

export interface ModifierChoice {
  label: string;
  code: number;
}

export class KeyboardShortcut {
  id: string;
  label: string;
  modifiers: number[];
  code: number;
  custom: boolean;

  constructor(id: string, label: string, modifiers: number[], code: number, custom: boolean) {
    this.id = id;
    this.label = label;
    this.modifiers = modifiers;
    this.code = code;
    this.custom = custom;
  }
}

interface ShortcutRaw {
  id?: string;
  label?: string;
  modifiers?: number[];
  code?: number;
  custom?: boolean;
}

export const MODIFIER_ORDER: number[] = [162, 160, 164, 91];

export const MODIFIER_NAMES: Record<number, string> = {
  162: 'Ctrl',
  160: 'Shift',
  164: 'Alt',
  91: 'Win',
};

export const MODIFIER_CHOICES: ModifierChoice[] = [
  { label: 'Ctrl', code: 162 },
  { label: 'Shift', code: 160 },
  { label: 'Alt', code: 164 },
  { label: 'Win', code: 91 },
];

export const DEFAULT_KEYBOARD_SHORTCUTS: KeyboardShortcut[] = [
  new KeyboardShortcut('default_ctrl_a', 'Ctrl+A', [162], 65, false),
  new KeyboardShortcut('default_ctrl_c', 'Ctrl+C', [162], 67, false),
  new KeyboardShortcut('default_ctrl_v', 'Ctrl+V', [162], 86, false),
  new KeyboardShortcut('default_ctrl_z', 'Ctrl+Z', [162], 90, false),
  new KeyboardShortcut('default_ctrl_y', 'Ctrl+Y', [162], 89, false),
  new KeyboardShortcut('default_alt_tab', 'Alt+Tab', [164], 9, false),
  new KeyboardShortcut('default_alt_space', 'Alt+Space', [164], 32, false),
  new KeyboardShortcut('default_win_d', 'Win+D', [91], 68, false),
];

export const SHORTCUT_KEY_CHOICES: ShortcutKeyChoice[] = [
  { label: 'A', code: 65 }, { label: 'B', code: 66 }, { label: 'C', code: 67 },
  { label: 'D', code: 68 }, { label: 'E', code: 69 }, { label: 'F', code: 70 },
  { label: 'G', code: 71 }, { label: 'H', code: 72 }, { label: 'I', code: 73 },
  { label: 'J', code: 74 }, { label: 'K', code: 75 }, { label: 'L', code: 76 },
  { label: 'M', code: 77 }, { label: 'N', code: 78 }, { label: 'O', code: 79 },
  { label: 'P', code: 80 }, { label: 'Q', code: 81 }, { label: 'R', code: 82 },
  { label: 'S', code: 83 }, { label: 'T', code: 84 }, { label: 'U', code: 85 },
  { label: 'V', code: 86 }, { label: 'W', code: 87 }, { label: 'X', code: 88 },
  { label: 'Y', code: 89 }, { label: 'Z', code: 90 },
  { label: '0', code: 48 }, { label: '1', code: 49 }, { label: '2', code: 50 },
  { label: '3', code: 51 }, { label: '4', code: 52 }, { label: '5', code: 53 },
  { label: '6', code: 54 }, { label: '7', code: 55 }, { label: '8', code: 56 },
  { label: '9', code: 57 },
  { label: 'F1', code: 112 }, { label: 'F2', code: 113 }, { label: 'F3', code: 114 },
  { label: 'F4', code: 115 }, { label: 'F5', code: 116 }, { label: 'F6', code: 117 },
  { label: 'F7', code: 118 }, { label: 'F8', code: 119 }, { label: 'F9', code: 120 },
  { label: 'F10', code: 121 }, { label: 'F11', code: 122 }, { label: 'F12', code: 123 },
  { label: 'Tab', code: 9 },
  { label: 'Esc', code: 27 },
  { label: 'Enter', code: 13 },
  { label: 'Space', code: 32 },
  { label: 'Backspace', code: 8 },
  { label: 'Del', code: 46 },
  { label: 'Ins', code: 45 },
  { label: 'Home', code: 36 },
  { label: 'End', code: 35 },
  { label: 'PgUp', code: 33 },
  { label: 'PgDn', code: 34 },
  { label: 'Up', code: 38 },
  { label: 'Down', code: 40 },
  { label: 'Left', code: 37 },
  { label: 'Right', code: 39 },
];

// Key names for codes that only exist in the computer keyboard matrix
// (punctuation, navigation, numpad, menu). Labels are pure key names so they
// can be recombined with modifier names into a shortcut label.
export const EXTRA_KEY_LABELS: Record<number, string> = {
  8: 'Backspace', 9: 'Tab', 13: 'Enter', 19: 'Pause', 20: 'Caps',
  27: 'Esc', 32: 'Space', 33: 'PgUp', 34: 'PgDn', 35: 'End', 36: 'Home',
  37: 'Left', 38: 'Up', 39: 'Right', 40: 'Down', 44: 'PrtSc', 45: 'Ins', 46: 'Del',
  93: 'Menu', 96: 'Num0', 97: 'Num1', 98: 'Num2', 99: 'Num3', 100: 'Num4',
  101: 'Num5', 102: 'Num6', 103: 'Num7', 104: 'Num8', 105: 'Num9',
  106: 'Num*', 107: 'Num+', 109: 'Num-', 110: 'Num.', 111: 'Num/',
  144: 'NumLock', 145: 'ScrLk', 186: ';', 187: '=', 188: ',', 189: '-',
  190: '.', 191: '/', 192: '`', 219: '[', 220: '\\', 221: ']', 222: '\'',
};

export function shortcutKeyLabelByCode(code: number): string {
  const choice = SHORTCUT_KEY_CHOICES.find((item: ShortcutKeyChoice): boolean => item.code === code);
  if (choice) {
    return choice.label;
  }
  const extra = EXTRA_KEY_LABELS[code];
  if (extra) {
    return extra;
  }
  return code > 0 ? 'Key' + code.toString() : 'Key';
}

export function formatShortcutLabel(modifiers: number[], keyLabel: string): string {
  const parts: string[] = [];
  for (const code of MODIFIER_ORDER) {
    if (modifiers.includes(code)) {
      parts.push(MODIFIER_NAMES[code]);
    }
  }
  parts.push(keyLabel);
  return parts.join('+');
}

export function parseCustomShortcuts(raw: string): KeyboardShortcut[] {
  if (!raw) {
    return [];
  }
  let parsed: ShortcutRaw[] = [];
  try {
    const value = JSON.parse(raw) as ShortcutRaw[];
    if (!Array.isArray(value)) {
      return [];
    }
    parsed = value;
  } catch (_) {
    return [];
  }
  const result: KeyboardShortcut[] = [];
  for (const item of parsed) {
    if (!item) {
      continue;
    }
    if (typeof item.label !== 'string' || item.label.length === 0) {
      continue;
    }
    if (typeof item.code !== 'number' || !Number.isFinite(item.code)) {
      continue;
    }
    const rawModifiers = item.modifiers;
    if (!Array.isArray(rawModifiers)) {
      continue;
    }
    const modifiers: number[] = [];
    for (const modifier of rawModifiers) {
      if (typeof modifier === 'number' && Number.isFinite(modifier) && !modifiers.includes(modifier)) {
        modifiers.push(modifier);
      }
    }
    const id = typeof item.id === 'string' && item.id.length > 0
      ? item.id
      : 'custom_' + item.code.toString() + '_' + modifiers.join('_');
    result.push(new KeyboardShortcut(id, item.label, modifiers, item.code, item.custom !== false));
  }
  return result;
}

export function serializeCustomShortcuts(items: KeyboardShortcut[]): string {
  const list: KeyboardShortcut[] = [];
  for (const item of items) {
    list.push(new KeyboardShortcut(item.id, item.label, item.modifiers.slice(), item.code, item.custom));
  }
  return JSON.stringify(list);
}

// Split the flat shortcut list into fixed-size pages so a single row never
// overflows the dock width. Each page holds at most `pageSize` items; an empty
// list yields no pages so the caller can hide the pager entirely.
export function shortcutWidth(label:string,available:number):number {
  return Math.min(available,Math.max(48,14+label.length*6.5));
}

export function shortcutRows(items:KeyboardShortcut[],available:number):KeyboardShortcut[][] {
  const rows:KeyboardShortcut[][]=[];
  let row:KeyboardShortcut[]=[];
  let used=0;
  for(const item of items){
    const width=shortcutWidth(item.label,available);
    if(row.length>0&&used+width>available){
      rows.push(row);
      row=[];
      used=0;
    }
    row.push(item);
    used+=width+4;
  }
  if(row.length>0){rows.push(row);}
  return rows;
}

export function paginateShortcuts(items: KeyboardShortcut[], pageSize: number = 4): KeyboardShortcut[][] {
  const size = Number.isFinite(pageSize) ? Math.max(1, Math.floor(pageSize)) : 1;
  const pages: KeyboardShortcut[][] = [];
  for (let index = 0; index < items.length; index += size) {
    pages.push(items.slice(index, index + size));
  }
  return pages;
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

export function deleteDraftBackward(text: string, start: number, end: number): DraftDeleteResult {
  const length = text.length;
  let from = clamp(Math.floor(start), 0, length);
  let to = clamp(Math.floor(end), 0, length);
  if (from > to) {
    const swap = from;
    from = to;
    to = swap;
  }
  if (from !== to) {
    return { text: text.slice(0, from) + text.slice(to), cursor: from };
  }
  if (from <= 0) {
    return { text: text, cursor: 0 };
  }
  let cut = from - 1;
  if (cut > 0) {
    const low = text.charCodeAt(cut);
    const high = text.charCodeAt(cut - 1);
    if (low >= 0xDC00 && low <= 0xDFFF && high >= 0xD800 && high <= 0xDBFF) {
      cut = cut - 1;
    }
  }
  return { text: text.slice(0, cut) + text.slice(from), cursor: cut };
}

export function clampDockOffset(x: number, y: number, viewportW: number, viewportH: number,
  dockW: number, dockH: number): KeyboardDockOffset {
  const maxX = Math.max(0, Math.floor(viewportW - dockW));
  const maxY = Math.max(0, Math.floor(viewportH - dockH));
  return { x: clamp(Math.floor(x), 0, maxX), y: clamp(Math.floor(y), 0, maxY) };
}
export function rememberDraft(history:string[],text:string):string[] {
  return [text].concat(history.filter((item:string)=>item!==text)).slice(0,10);
}

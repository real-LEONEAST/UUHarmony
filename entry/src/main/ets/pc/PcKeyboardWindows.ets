import { display, window } from '@kit.ArkUI';
import { session } from '../pages/SessionClient';

// Callbacks bridged from the driving RemoteDesktop session into the detached
// on-screen keyboard sub window. Every member is a function so the sub window
// can poll live session state without holding a reference to the page struct.
export interface PcKeyboardBridge {
  available: () => boolean;
  connected: () => boolean;
  desktopName: () => string;
  batchMode: () => boolean;
  setBatchMode: (value: boolean) => void;
  onModifier: (key: number) => void;
  onKey: (key: number, label: string) => void;
  onCombo: (modifiers: number[], key: number, label: string) => void;
  onClear: () => void;
  onCommit: (text: string) => boolean;
  onSendDraft: (text: string) => boolean;
  onImeKey: (key: number, count: number) => boolean;
  canInput: () => boolean;
  shortcutsJson: () => string;
  saveShortcuts: (json: string) => void;
  draftText: () => string;
  setDraftText: (value: string) => void;
  fullLayout: () => boolean;
  setFullLayout: (full: boolean) => void;
  collapsed: () => boolean;
  setCollapsed: (value: boolean) => void;
  onDockBack: () => void;
  inputCongested: () => boolean;
}

export function emptyPcKeyboardBridge(): PcKeyboardBridge {
  return {
    available: () => false,
    connected: () => false,
    desktopName: () => '',
    batchMode: () => false,
    setBatchMode: (_value: boolean) => {},
    onModifier: (_key: number) => {},
    onKey: (_key: number, _label: string) => {},
    onCombo: (_modifiers: number[], _key: number, _label: string) => {},
    onClear: () => {},
    onCommit: (_text: string) => false,
    onSendDraft: (_text: string) => false,
    onImeKey: (_key: number, _count: number) => false,
    canInput: () => false,
    shortcutsJson: () => '',
    saveShortcuts: (_json: string) => {},
    draftText: () => '',
    setDraftText: (_value: string) => {},
    fullLayout: () => true,
    setFullLayout: (_full: boolean) => {},
    collapsed: () => true,
    setCollapsed: (_value: boolean) => {},
    onDockBack: () => {},
    inputCongested: () => false,
  };
}

const COMPACT_WIDTH_VP: number = 480;
const EXPANDED_WIDTH_VP: number = 540;
const COMPACT_HEIGHT_VP: number = 104;
const SHORTCUT_HEIGHT_VP: number = 168;
const EDITOR_HEIGHT_VP: number = 340;
const MIN_WIDTH_VP: number = 380;
const MIN_HEIGHT_VP: number = 72;

class PcKeyboardWindows {
  private stage: window.WindowStage | undefined = undefined;
  private child: window.Window | undefined = undefined;
  private opening: boolean = false;
  private revision: number = 0;
  private bridge: PcKeyboardBridge | undefined = undefined;
  private widthPx: number = 0;

  attach(stage: window.WindowStage): void { this.stage = stage; }

  detach(): void {
    this.revision++;
    this.stage = undefined;
    this.close();
  }

  isOpen(): boolean { return this.child !== undefined; }

  get currentBridge(): PcKeyboardBridge | undefined { return this.bridge; }

  updateBridge(bridge: PcKeyboardBridge): void {
    this.bridge = bridge;
    const child = this.child;
    if (child) { child.raiseToAppTop().catch(() => {}); }
  }

  async open(bridge: PcKeyboardBridge): Promise<void> {
    const stage = this.stage;
    if (!stage || this.opening) { throw new Error('pc_keyboard_window_unavailable'); }
    if (this.child) {
      this.bridge = bridge;
      await this.child.raiseToAppTop();
      return;
    }
    this.opening = true;
    this.bridge = bridge;
    const revision = ++this.revision;
    let child: window.Window | undefined = undefined;
    try {
      child = await stage.createSubWindowWithOptions('UUHarmonyKeyboard', {
        title: '整段发送输入框', decorEnabled: true, maximizeSupported: false
      });
      if (revision !== this.revision) { await child.destroyWindow(); return; }
      this.child = child;
      const current = child;
      child.on('windowEvent', (event: window.WindowEventType) => {
        if (this.child === current) {
          session.setSubKeyboardActive(event === window.WindowEventType.WINDOW_ACTIVE);
        }
      });
      child.on('subWindowClose', () => {
        // A system title-bar close is a real close: clean up only, never
        // bounce back into the embedded dock.
        if (this.child === current) {
          this.child = undefined;
          this.bridge = undefined;
          session.setSubKeyboardActive(false);
        }
      });
      try {
        const displayInfo = display.getDefaultDisplaySync();
        const density = displayInfo.densityPixels;
        this.widthPx = Math.round(Math.min(displayInfo.width, COMPACT_WIDTH_VP * density));
        const height = Math.round(Math.min(displayInfo.height, COMPACT_HEIGHT_VP * density));
        await child.setWindowLimits({
          minWidth: Math.min(displayInfo.width, Math.round(MIN_WIDTH_VP * density)),
          minHeight: Math.min(displayInfo.height, Math.round(MIN_HEIGHT_VP * density)),
          maxWidth: displayInfo.width, maxHeight: displayInfo.height,
        });
        await child.resize(this.widthPx, height);
      } catch (_) {}
      await child.loadContent('pages/PcKeyboardWindow');
      if (revision === this.revision) { await child.showWindow(); session.setSubKeyboardActive(true); }
    } catch (error) {
      session.setSubKeyboardActive(false);
      if (this.child === child) { this.child = undefined; this.bridge = undefined; }
      if (child) { await child.destroyWindow().catch(() => {}); }
      throw new Error('pc_keyboard_window_open_failed');
    } finally {
      this.opening = false;
    }
  }

  // Collapse/expand and content measurement smoothly resize the child window:
  // keep the user's width, only adjust the height to the compact form.
  resizeHeight(contentHeightVp: number, collapsed: boolean, shortcutEditorOpen: boolean, fullKeyboard: boolean = false, wide: boolean = false): void {
    const child = this.child;
    if (!child) { return; }
    const displayInfo = display.getDefaultDisplaySync();
    const density = displayInfo.densityPixels;
    child.setWindowLimits({
      minWidth: Math.min(displayInfo.width, Math.round(MIN_WIDTH_VP * density)),
      minHeight: Math.min(displayInfo.height, Math.round(MIN_HEIGHT_VP * density)),
      maxWidth: displayInfo.width, maxHeight: displayInfo.height,
    }).catch(() => {});
    const measured = contentHeightVp > 0 ? Math.round(Math.min(wide ? 460 : 360, contentHeightVp + 56) * density) : 0;
    let targetHeight: number;
    if (collapsed) {
      targetHeight = Math.round(COMPACT_HEIGHT_VP * density);
    } else if (fullKeyboard || shortcutEditorOpen) {
      targetHeight = Math.max(Math.round(EDITOR_HEIGHT_VP * density), measured);
    } else {
      targetHeight = Math.max(Math.round(SHORTCUT_HEIGHT_VP * density), measured);
    }
    targetHeight = Math.min(displayInfo.height, targetHeight);
    const width = this.widthPx > 0
      ? this.widthPx
      : Math.round(Math.min(displayInfo.width, (collapsed ? COMPACT_WIDTH_VP : EXPANDED_WIDTH_VP) * density));
    const expanded = wide && !collapsed && fullKeyboard;
    child.resize(expanded ? Math.min(displayInfo.width, Math.max(width, Math.round(856 * density))) : width, targetHeight).catch(() => {});
  }

  // "放回" restores the embedded dock: destroy the child, then tell the page.
  dockBack(): void {
    const bridge = this.bridge;
    this.revision++;
    const child = this.child;
    this.child = undefined;
    this.bridge = undefined;
    session.setSubKeyboardActive(false);
    child?.destroyWindow().catch(() => {});
    bridge?.onDockBack();
  }

  close(): void {
    this.revision++;
    const child = this.child;
    this.child = undefined;
    this.bridge = undefined;
    session.setSubKeyboardActive(false);
    child?.destroyWindow().catch(() => {});
  }
}

export const pcKeyboardWindows = new PcKeyboardWindows();


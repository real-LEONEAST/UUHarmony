import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { inputConsumer, KeyCode, pointer } from '@kit.InputKit';
import { display, window } from '@kit.ArkUI';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { HostNative } from './PcHostService';

// Low bits match privacy_screen/ohos.rs. The high bits distinguish reconnects
// even when the authorized primary capture is kept alive between connections.
const RESTORE = 1;
const DISABLE = 2;
const ENABLE = 3;
const exitKeys: inputConsumer.HotkeyOptions = {
  preKeys: [KeyCode.KEYCODE_CTRL_LEFT, KeyCode.KEYCODE_ALT_LEFT, KeyCode.KEYCODE_SHIFT_LEFT],
  finalKey: KeyCode.KEYCODE_ESCAPE, isRepeat: false
};

class MaskRun {
  context?: common.UIAbilityContext;
  mask?: window.Window;
  hotkey?: (keys: inputConsumer.HotkeyOptions) => void;
  pointerWasVisible?: boolean;
  filtered: boolean = false;
  imageRevision: number = -1;
  shown: boolean = false;
  timeout: number = -1;
  // Returned to legacy controllers as a numeric RPC error. See docs/PC-PRIVACY.md.
  step: number = 110;
  lease: number;
  ticket: number;
  generation: number;
  displayId: number;
  key: string;
  constructor(lease: number, ticket: number, generation: number, displayId: number, key: string) {
    this.lease = lease;
    this.ticket = ticket;
    this.generation = generation;
    this.displayId = displayId;
    this.key = key;
  }
}

class PcPrivacy {
  private host?: HostNative;
  private context?: common.UIAbilityContext;
  private store?: preferences.Preferences;
  private run?: MaskRun;
  private lease: number = 0;
  private handled: number = -1;
  private closing: boolean = false;

  private loadImage?: (owner:string)=>Promise<string>;
  private refreshImage(run:MaskRun, owner:string):void {
    if (!this.loadImage) { return; }
    const ticket = run.ticket;
    const revision = this.host?.saverRevision() ?? -1;
    run.imageRevision = revision;
    AppStorage.setOrCreate('uuPrivacyImage', '');
    this.loadImage(owner).catch(() => '').then((url:string) => {
      if (run.ticket === ticket && run.imageRevision === revision && this.valid(run)) { AppStorage.setOrCreate('uuPrivacyImage', url); }
    });
  }

  attach(context: common.UIAbilityContext, host: HostNative, store: preferences.Preferences, loadImage?: (owner:string)=>Promise<string>): void {
    this.loadImage = loadImage;
    this.context = context;
    this.host = host;
    this.store = store;
  }

  // Called from the host's existing state poll, independently of the visible page.
  sync(owner: string, displayId: number): void {
    const host = this.host;
    if (!host || !this.context || !this.store || this.closing) { return; }
    const ticket = host.privacyTicket();
    const action = ticket & 3;
    const generation = host.captureGeneration();
    const key = 'blackMask.' + owner;
    if (!action || !owner || !generation || displayId < 0) { this.stop(); return; }
    const current = this.run;
    if (current && (current.generation !== generation || current.key !== key || current.displayId !== displayId)) {
      this.stop();
      return;
    }
    if (ticket === this.handled) {
      if (current?.shown && this.loadImage && current.imageRevision !== host.saverRevision()) {
        this.refreshImage(current, owner);
      }
      return;
    }
    this.handled = ticket;
    const run = new MaskRun(++this.lease, ticket, generation, displayId, key);
    try {
      const enabled = action === ENABLE || (action === RESTORE && this.store.getSync(key, false) === true);
      if (!enabled) {
        this.disable(run, action === DISABLE);
        return;
      }
      if (current?.shown) {
        current.ticket = ticket;
        this.refreshImage(current, owner);
        this.confirm(current);
        return;
      }
      if (current) { this.stop(); this.handled = -1; return; }
      this.run = run;
      this.refreshImage(run, owner);
      run.timeout = setTimeout(() => this.fail(run, 111), 6000);
      this.context.startAbility({ bundleName: this.context.abilityInfo.bundleName,
        abilityName: 'PrivacyAbility', parameters: { lease: run.lease } }, { displayId: displayId })
        .catch((error: BusinessError) => this.fail(run, 110, error.code));
    } catch (error) {
      if (this.run === run) { this.fail(run, 110, (error as BusinessError).code); }
      else { host.privacyResult(ticket, -124); }
    }
  }

  private valid(run: MaskRun): boolean {
    return this.run === run && this.host?.privacyTicket() === run.ticket &&
      this.host?.captureGeneration() === run.generation;
  }

  // The maximize promise can finish before the compositor publishes the final
  // bounds. Keep the same coverage requirements throughout the transition.
  private async waitForCoverage(run: MaskRun, mask: window.Window, width: number, height: number): Promise<boolean> {
    for (let attempt = 0; attempt < 30 && this.valid(run); attempt++) {
      const props = mask.getWindowProperties();
      const rect = props.windowRect;
      if (props.focusable || props.touchable) { return false; }
      if ((props.displayId ?? display.getDefaultDisplaySync().id) === run.displayId &&
        rect.width >= width && rect.height >= height && mask.isWindowShowing()) { return true; }
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 50); });
    }
    return false;
  }

  async open(lease: number, context: common.UIAbilityContext, stage: window.WindowStage): Promise<void> {
    const run = this.run;
    const host = this.host;
    if (!host || !run || run.lease !== lease || !this.valid(run)) { await context.terminateSelf(); return; }
    run.context = context;
    try {
      run.step = 112;
      const mask = stage.getMainWindowSync();
      run.mask = mask;
      const screen = display.getDisplayByIdSync(run.displayId);
      run.step = 113;
      await mask.setWindowFocusable(false);
      await mask.setWindowTouchable(false);
      const props = mask.getWindowProperties();
      if (!this.valid(run) || props.focusable || props.touchable || props.id <= 0) { this.fail(run); return; }
      run.step = 114;
      await mask.setWindowTopmost(true);
      if (!this.valid(run)) { this.fail(run, 123); return; }
      run.step = 115;
      const result = host.privacyWindow(props.id, run.generation);
      if (result !== 0) { this.fail(run, 115, result); return; }
      run.filtered = true;
      // A non-focusable mask cannot receive ordinary key events. Require the
      // system hotkey to be registered before putting black content on screen.
      const exit = (_keys: inputConsumer.HotkeyOptions): void => {
        if (this.run === run) { this.disable(run, true); }
      };
      run.step = 116;
      inputConsumer.on('hotkeyChange', exitKeys, exit);
      run.hotkey = exit;
      run.step = 117;
      await stage.loadContent('pages/PcPrivacyMask');
      if (!this.valid(run)) { this.fail(run, 123); return; }
      run.step = 118;
      mask.setWindowDecorVisible(false);
      run.step = 119;
      // The viewer uses the same desktop hot zone. Disabling Dock hover
      // here also prevents remote users from reaching the taskbar.
      await mask.maximize(window.MaximizePresentation.ENTER_IMMERSIVE);
      run.step = 120;
      if (!await this.waitForCoverage(run, mask, screen.width, screen.height)) { this.fail(run); return; }
      run.step = 121;
      // Visibility is window-scoped. Keep the mask non-focusable and
      // click-through even when the pointer moves into another app.
      mask.getUIContext().runScopedTask(() => {
        run.pointerWasVisible = pointer.isPointerVisibleSync();
        pointer.setPointerVisibleSync(false);
      });
      run.step = 122;
      const onEvent = (event: window.WindowEventType): void => {
        if (event === window.WindowEventType.WINDOW_HIDDEN || event === window.WindowEventType.WINDOW_DESTROYED ||
          event === window.WindowEventType.WINDOW_ACTIVE) { this.fail(run); }
      };
      mask.on('windowEvent', onEvent);
      mask.on('windowSizeChange', (size: window.Size) => {
        if (size.width !== screen.width || size.height !== screen.height) { this.fail(run); }
      });
      run.shown = true;
      await this.confirm(run);
    } catch (error) { this.fail(run, run.step, (error as BusinessError).code); }
  }

  private async save(key: string, enabled: boolean): Promise<void> {
    if (!this.store) { throw new Error('preferences'); }
    this.store.putSync(key, enabled);
    await this.store.flush();
  }

  private async confirm(run: MaskRun): Promise<void> {
    try {
      if ((run.ticket & 3) === ENABLE) { await this.save(run.key, true); }
      if (!this.valid(run) || this.host?.privacyResult(run.ticket, 3) !== 0) { this.fail(run); return; }
      clearTimeout(run.timeout);
    } catch (error) { this.fail(run, 124, (error as BusinessError).code); }
  }

  private async disable(run: MaskRun, remember: boolean): Promise<void> {
    try {
      await this.close();
      if (remember) { await this.save(run.key, false); }
      this.host?.privacyResult(run.ticket, 1);
    } catch (_) { this.host?.privacyResult(run.ticket, -125); }
  }

  destroyed(lease: number): void {
    const run = this.run;
    if (run && run.lease === lease) { this.fail(run); }
  }

  private fail(run: MaskRun, step: number = run.step, code: number = 0): void {
    if (this.run !== run) { return; }
    hilog.warn(0x0303, 'UUPrivacy', 'Mask failed step=%{public}d code=%{public}d', step, code);
    this.stop(step);
  }

  stop(step: number = 123): void {
    const run = this.run;
    if (!run) { return; }
    this.host?.privacyResult(run.ticket, -step);
    this.close().catch(() => hilog.error(0x0303, 'UUPrivacy', 'Mask cleanup failed'));
  }

  private async close(): Promise<void> {
    const run = this.run;
    if (!run) { return; }
    this.run = undefined;
    if (this.loadImage) { AppStorage.setOrCreate('uuPrivacyImage', ''); }
    this.closing = true;
    clearTimeout(run.timeout);
    if (run.hotkey) {
      try { inputConsumer.off('hotkeyChange', exitKeys, run.hotkey); }
      catch (_) { hilog.warn(0x0303, 'UUPrivacy', 'Hotkey cleanup failed'); }
    }
    const visible = run.pointerWasVisible;
    if (visible !== undefined && run.mask) {
      try { run.mask.getUIContext().runScopedTask(() => pointer.setPointerVisibleSync(visible)); }
      catch (_) { hilog.warn(0x0303, 'UUPrivacy', 'Pointer restore failed'); }
    }
    try {
      if (run.context) {
        try { await run.context.terminateSelf(); } catch (_) {
          // Keep a usable desktop even if Ability termination is delayed or refused.
          if (run.mask) { await run.mask.minimize(); }
          await run.context.terminateSelf();
        }
      }
    } finally {
      if (run.filtered && this.host?.privacyWindow(0, run.generation) !== 0) {
        hilog.error(0x0303, 'UUPrivacy', 'Filter reset failed');
      }
      this.closing = false;
    }
  }
}

export const pcPrivacy = new PcPrivacy();

import { display } from '@kit.ArkUI';
import { pointer } from '@kit.InputKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  CursorShapeData,
  POINTER_STYLE_DEFAULT,
  cursorMatchesScreen,
  isValidCursorShape,
  pcCustomCursorSize,
  winCursorToPointerStyle,
} from './RemoteCursorModel';

const MAX_CACHE_ENTRIES = 16;

interface CachedPixelMap {
  pixelMap: image.PixelMap;
  focusX: number;
  focusY: number;
}

export class RemoteCursorController {
  private cache: Map<string, CachedPixelMap> = new Map<string, CachedPixelMap>();
  private inflight: Map<string, Promise<CachedPixelMap | undefined>> = new Map<string, Promise<CachedPixelMap | undefined>>();
  private epoch: number = 0;
  private appliedKey: string = '';
  private appliedWindowId: number = 0;
  private cachedDensity: number = 0;
  private customCursorFailed: boolean = false;
  private loggedCustomError: boolean = false;
  private loggedCustomOk: boolean = false;
  private loggedStyleError: boolean = false;
  private decoder: util.Base64Helper = new util.Base64Helper();

  private densityPixels(): number {
    try {
      const value = display.getDefaultDisplaySync().densityPixels;
      if (Number.isFinite(value) && value >= 1) {
        this.cachedDensity = value;
      }
    } catch (_) {}
    return this.cachedDensity > 0 ? this.cachedDensity : 1;
  }

  apply(windowId: number, shape: CursorShapeData | undefined, activeScreenId: number | undefined, force: boolean = false, remoteDpi?: number): void {
    if (windowId <= 0) {
      return;
    }
    if (!isValidCursorShape(shape) || !cursorMatchesScreen(shape, activeScreenId)) {
      this.restoreDefault(windowId, force);
      return;
    }
    // Windows scales cursor PNGs by its display DPI; normalizing by 100/dpi keeps
    // the client cursor at the local physical size on 125%..500% remote screens.
    const dpi = typeof remoteDpi === 'number' && Number.isFinite(remoteDpi) && remoteDpi >= 50 && remoteDpi <= 500
      ? remoteDpi
      : 100;
    // Windows 4.52.0.7792 sends cursorType=32512 (IDC_ARROW) even for resize PNGs,
    // so prefer the real PNG bitmap via setCustomCursor whenever available.
    if (shape.pngBase64 && !this.customCursorFailed) {
      const density = this.densityPixels();
      const cacheKey = shape.hash + '@' + Math.round(density * 100) + '@' + Math.round(dpi);
      const key = windowId + ':png:' + cacheKey;
      if (!force && this.appliedKey === key) {
        return;
      }
      const cached = this.cache.get(cacheKey);
      if (cached) {
        this.touchCache(cacheKey, cached);
        this.epoch++;
        this.setCustom(windowId, key, cached, shape.cursorType, this.epoch);
        return;
      }
      const run = ++this.epoch;
      this.decodeShape(shape, cacheKey, density, dpi).then((entry: CachedPixelMap | undefined) => {
        if (run !== this.epoch) {
          return;
        }
        if (entry) {
          this.setCustom(windowId, key, entry, shape.cursorType, run);
        } else {
          this.applyStandardStyle(windowId, shape.cursorType, force);
        }
      }).catch(() => {
        if (run === this.epoch) {
          this.applyStandardStyle(windowId, shape.cursorType, force);
        }
      });
      return;
    }
    this.applyStandardStyle(windowId, shape.cursorType, force);
  }

  restoreDefault(windowId: number, force: boolean = false): void {
    if (windowId <= 0 && this.appliedWindowId <= 0) {
      return;
    }
    const target = windowId > 0 ? windowId : this.appliedWindowId;
    this.epoch++;
    const key = target + ':default';
    if (!force && this.appliedKey === key) {
      return;
    }
    this.appliedKey = key;
    this.appliedWindowId = target;
    try {
      pointer.setPointerStyleSync(target, POINTER_STYLE_DEFAULT as pointer.PointerStyle);
    } catch (err) {
      if (!this.loggedStyleError) {
        this.loggedStyleError = true;
        hilog.warn(0x0303, 'UUCursor', 'restoreDefault failed code=%{public}s', JSON.stringify(err));
      }
    }
  }

  dispose(windowId: number): void {
    this.restoreDefault(windowId, true);
    this.epoch++;
    this.inflight.clear();
    this.cache.forEach((entry: CachedPixelMap) => {
      try {
        entry.pixelMap.release();
      } catch (_) {}
    });
    this.cache.clear();
    this.appliedKey = '';
  }

  private applyStandardStyle(windowId: number, cursorType: number, force: boolean): void {
    const style = winCursorToPointerStyle(cursorType);
    const key = windowId + ':style:' + style;
    if (!force && this.appliedKey === key) {
      return;
    }
    this.appliedKey = key;
    this.appliedWindowId = windowId;
    try {
      pointer.setPointerStyleSync(windowId, style as pointer.PointerStyle);
    } catch (err) {
      if (!this.loggedStyleError) {
        this.loggedStyleError = true;
        hilog.warn(0x0303, 'UUCursor', 'setPointerStyleSync failed style=%{public}d err=%{public}s', style, JSON.stringify(err));
      }
    }
  }

  private setCustom(windowId: number, key: string, entry: CachedPixelMap, fallbackType: number, run: number): void {
    this.appliedKey = key;
    this.appliedWindowId = windowId;
    try {
      const customCursor: pointer.CustomCursor = {
        pixelMap: entry.pixelMap,
        focusX: entry.focusX,
        focusY: entry.focusY,
      };
      const config: pointer.CursorConfig = { followSystem: true };
      pointer.setCustomCursor(windowId, customCursor, config).then(() => {
        if (!this.loggedCustomOk && run === this.epoch) {
          this.loggedCustomOk = true;
          hilog.info(0x0303, 'UUCursor', 'stage=custom_ok type=%{public}d hot=%{public}d,%{public}d',
            fallbackType, entry.focusX, entry.focusY);
        }
      }).catch((err: Object) => {
        if (run !== this.epoch) {
          return;
        }
        if (!this.loggedCustomError) {
          this.loggedCustomError = true;
          hilog.warn(0x0303, 'UUCursor', 'setCustomCursor failed err=%{public}s', JSON.stringify(err));
        }
        if ((err as Record<string, Object>)?.['code'] === 801) {
          this.customCursorFailed = true;
        }
        this.applyStandardStyle(windowId, fallbackType, true);
      });
    } catch (err) {
      if (!this.loggedCustomError) {
        this.loggedCustomError = true;
        hilog.warn(0x0303, 'UUCursor', 'setCustomCursor sync throw err=%{public}s', JSON.stringify(err));
      }
      if ((err as Record<string, Object>)?.['code'] === 801) {
        this.customCursorFailed = true;
      }
      this.applyStandardStyle(windowId, fallbackType, true);
    }
  }

  private touchCache(hash: string, entry: CachedPixelMap): void {
    this.cache.delete(hash);
    this.cache.set(hash, entry);
  }

  private storeCache(hash: string, entry: CachedPixelMap): void {
    if (this.cache.has(hash)) {
      this.touchCache(hash, entry);
      return;
    }
    this.cache.set(hash, entry);
    while (this.cache.size > MAX_CACHE_ENTRIES) {
      const oldestKey = this.cache.keys().next().value as string | undefined;
      if (!oldestKey) {
        break;
      }
      const evicted = this.cache.get(oldestKey);
      this.cache.delete(oldestKey);
      if (evicted) {
        try {
          evicted.pixelMap.release();
        } catch (_) {}
      }
    }
  }

  private decodeShape(shape: CursorShapeData, cacheKey: string, density: number, remoteDpi: number): Promise<CachedPixelMap | undefined> {
    const existing = this.cache.get(cacheKey);
    if (existing) {
      return Promise.resolve(existing);
    }
    const pending = this.inflight.get(cacheKey);
    if (pending) {
      return pending;
    }
    const task = this.decodePng(shape, density, remoteDpi).then((entry: CachedPixelMap | undefined) => {
      this.inflight.delete(cacheKey);
      if (entry) {
        this.storeCache(cacheKey, entry);
      }
      return entry;
    }).catch(() => {
      this.inflight.delete(cacheKey);
      return undefined;
    });
    this.inflight.set(cacheKey, task);
    return task;
  }

  private async decodePng(shape: CursorShapeData, density: number, remoteDpi: number): Promise<CachedPixelMap | undefined> {
    if (!shape.pngBase64) {
      return undefined;
    }
    let source: image.ImageSource | undefined = undefined;
    try {
      const bytes = this.decoder.decodeSync(shape.pngBase64);
      const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      source = image.createImageSource(buffer);
      const target = pcCustomCursorSize(shape.width, shape.height, shape.hotX, shape.hotY, density, remoteDpi);
      const pixelMap = await source.createPixelMap({
        editable: false,
        desiredSize: { width: target.width, height: target.height },
      });
      return { pixelMap, focusX: target.focusX, focusY: target.focusY };
    } catch (_) {
      return undefined;
    } finally {
      if (source) {
        try {
          await source.release();
        } catch (_) {}
      }
    }
  }
}

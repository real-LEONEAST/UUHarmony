export interface CursorShapeData {
  revision: number;
  hash: string;
  cursorType: number;
  width: number;
  height: number;
  hotX: number;
  hotY: number;
  pngBase64?: string;
  screenId?: number;
}

export interface MobileCursorLayout {
  widthVp: number;
  heightVp: number;
  hotXvp: number;
  hotYvp: number;
  dataUri: string;
}

// HarmonyOS @ohos.multimodalInput.pointer PointerStyle enum values.
export const POINTER_STYLE_DEFAULT = 0;
export const POINTER_STYLE_NORTH = 4;
export const POINTER_STYLE_NORTH_EAST_SOUTH_WEST = 11;
export const POINTER_STYLE_NORTH_WEST_SOUTH_EAST = 12;
export const POINTER_STYLE_CROSS = 13;
export const POINTER_STYLE_CURSOR_FORBID = 15;
export const POINTER_STYLE_HAND_POINTING = 19;
export const POINTER_STYLE_HELP = 20;
export const POINTER_STYLE_MOVE = 21;
export const POINTER_STYLE_RESIZE_LEFT_RIGHT = 22;
export const POINTER_STYLE_RESIZE_UP_DOWN = 23;
export const POINTER_STYLE_TEXT_CURSOR = 26;
export const POINTER_STYLE_LOADING = 42;
export const POINTER_STYLE_RUNNING = 43;

export function winCursorToPointerStyle(cursorType: number): number {
  switch (cursorType) {
    case 32512: return POINTER_STYLE_DEFAULT;               // IDC_ARROW
    case 32513: return POINTER_STYLE_TEXT_CURSOR;           // IDC_IBEAM
    case 32514: return POINTER_STYLE_LOADING;               // IDC_WAIT
    case 32515: return POINTER_STYLE_CROSS;                 // IDC_CROSS
    case 32516: return POINTER_STYLE_NORTH;                 // IDC_UPARROW
    case 32642: return POINTER_STYLE_NORTH_WEST_SOUTH_EAST; // IDC_SIZENWSE
    case 32643: return POINTER_STYLE_NORTH_EAST_SOUTH_WEST; // IDC_SIZENESW
    case 32644: return POINTER_STYLE_RESIZE_LEFT_RIGHT;     // IDC_SIZEWE
    case 32645: return POINTER_STYLE_RESIZE_UP_DOWN;        // IDC_SIZENS
    case 32646: return POINTER_STYLE_MOVE;                  // IDC_SIZEALL
    case 32648: return POINTER_STYLE_CURSOR_FORBID;         // IDC_NO
    case 32649: return POINTER_STYLE_HAND_POINTING;         // IDC_HAND
    case 32650: return POINTER_STYLE_RUNNING;               // IDC_APPSTARTING
    case 32651: return POINTER_STYLE_HELP;                  // IDC_HELP
    default: return POINTER_STYLE_DEFAULT;
  }
}

export function isValidCursorShape(shape: CursorShapeData | undefined): shape is CursorShapeData {
  if (!shape || typeof shape.revision !== 'number' || typeof shape.hash !== 'string' || shape.hash.length === 0) {
    return false;
  }
  const hasPng = typeof shape.pngBase64 === 'string' && shape.pngBase64.length > 0 &&
    shape.width > 0 && shape.height > 0 && shape.width <= 256 && shape.height <= 256;
  return hasPng || (typeof shape.cursorType === 'number' && shape.cursorType > 0);
}

export function cursorMatchesScreen(shape: CursorShapeData | undefined, activeScreenId?: number): boolean {
  if (!shape) { return false; }
  if (shape.screenId === undefined || activeScreenId === undefined || activeScreenId < 0) {
    return true;
  }
  return shape.screenId === activeScreenId;
}

export function mobileCursorLayout(
  shape: CursorShapeData | undefined,
  mouseSize: number,
  activeScreenId?: number
): MobileCursorLayout | undefined {
  if (!isValidCursorShape(shape) || !shape.pngBase64 || !cursorMatchesScreen(shape, activeScreenId)) {
    return undefined;
  }
  if (shape.width <= 0 || shape.height <= 0) {
    return undefined;
  }
  const clampedSize = Number.isFinite(mouseSize) ? Math.max(0.8, Math.min(1.4, mouseSize)) : 1;
  // Windows 32x32 PNG glyphs are ~18-22px tall; render 32px -> ~32vp at mouseSize=1
  // and cap larger custom cursors so they never cover the viewport.
  const maxDim = Math.max(shape.width, shape.height);
  const baseScale = maxDim > 48 ? 48 / maxDim : 1;
  const scale = baseScale * clampedSize;
  const hotX = Math.max(0, Math.min(shape.width - 1, shape.hotX || 0));
  const hotY = Math.max(0, Math.min(shape.height - 1, shape.hotY || 0));
  return {
    widthVp: Math.round(shape.width * scale * 10) / 10,
    heightVp: Math.round(shape.height * scale * 10) / 10,
    hotXvp: Math.round(hotX * scale * 10) / 10,
    hotYvp: Math.round(hotY * scale * 10) / 10,
    dataUri: 'data:image/png;base64,' + shape.pngBase64,
  };
}

export interface PcCursorSize {
  width: number;
  height: number;
  focusX: number;
  focusY: number;
}

export function pcCustomCursorSize(
  width: number,
  height: number,
  hotX: number,
  hotY: number,
  densityPixels: number,
): PcCursorSize {
  const safeW = Math.max(1, Math.min(256, Math.round(width || 32)));
  const safeH = Math.max(1, Math.min(256, Math.round(height || 32)));
  const rawScale = Number.isFinite(densityPixels) ? Math.max(1, Math.min(4, densityPixels)) : 1;
  // HarmonyOS SetCustomCursor does not upscale 32x32 PNGs on HiDPI PC displays even with
  // followSystem=true; scale to the display's vp density while staying within 256x256 px.
  const maxScale = 256 / Math.max(safeW, safeH);
  const scale = Math.min(rawScale, maxScale);
  const targetW = Math.max(1, Math.min(256, Math.round(safeW * scale)));
  const targetH = Math.max(1, Math.min(256, Math.round(safeH * scale)));
  const scaleX = targetW / safeW;
  const scaleY = targetH / safeH;
  const clampedHotX = Math.max(0, Math.min(safeW - 1, hotX || 0));
  const clampedHotY = Math.max(0, Math.min(safeH - 1, hotY || 0));
  return {
    width: targetW,
    height: targetH,
    focusX: Math.max(0, Math.min(targetW - 1, Math.round(clampedHotX * scaleX))),
    focusY: Math.max(0, Math.min(targetH - 1, Math.round(clampedHotY * scaleY))),
  };
}

export function shouldApplyPcCursor(
  pcSupported: boolean,
  visible: boolean,
  controlEnabled: boolean,
  viewOnly: boolean,
  watching: boolean,
  panelOpen: boolean,
  keyboardOpen: boolean,
  cursorCaptureEnabled: boolean,
  displayBlocked: boolean,
  hovered: boolean,
  hasShape: boolean,
): boolean {
  return pcSupported && visible && controlEnabled && !viewOnly && !watching &&
    !panelOpen && !keyboardOpen && !cursorCaptureEnabled && !displayBlocked &&
    hovered && hasShape;
}

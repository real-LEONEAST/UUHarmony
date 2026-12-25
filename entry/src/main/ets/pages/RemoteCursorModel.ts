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

export interface MobileFallbackCursor {
  widthVp: number;
  heightVp: number;
}

// The fallback arrow is drawn in a 16x25 user-space box that stands in for a
// standard 32x32 Windows cursor bitmap.
const FALLBACK_REFERENCE_BOX = 32;
const FALLBACK_BASE_WIDTH = 16;
const FALLBACK_BASE_HEIGHT = 25;
// Keep the local cursor proportional to the video, but clamp it so it stays
// visible on high-resolution desktops and never covers the phone viewport.
const MOBILE_CURSOR_MIN_VP = 12;
const MOBILE_CURSOR_MAX_VP = 32;

function round1(value: number): number {
  return Math.round(value * 10) / 10;
}

function clampMobileMouseSize(mouseSize: number): number {
  return Number.isFinite(mouseSize) ? Math.max(0.8, Math.min(1.4, mouseSize)) : 1;
}

// videoScale is vp per remote video pixel (displayedWidthVp / frameWidth).
// Missing or invalid input falls back to 1 so the model stays usable offline.
function safeCursorVideoScale(videoScale?: number): number {
  return typeof videoScale === 'number' && Number.isFinite(videoScale) && videoScale > 0
    ? videoScale
    : 1;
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
  activeScreenId?: number,
  videoScale?: number
): MobileCursorLayout | undefined {
  if (!isValidCursorShape(shape) || !shape.pngBase64 || !cursorMatchesScreen(shape, activeScreenId)) {
    return undefined;
  }
  if (shape.width <= 0 || shape.height <= 0) {
    return undefined;
  }
  // Remote cursor bitmaps are reported in Windows/video pixels. Render them at
  // the same proportion as the video (vp per pixel) instead of treating every
  // bitmap pixel as a vp, which made 32x32 cursors huge on phone viewports.
  const factor = safeCursorVideoScale(videoScale) * clampMobileMouseSize(mouseSize);
  const maxDim = Math.max(shape.width, shape.height);
  const boxVp = Math.max(MOBILE_CURSOR_MIN_VP, Math.min(MOBILE_CURSOR_MAX_VP, maxDim * factor));
  const scale = boxVp / maxDim;
  const hotX = Math.max(0, Math.min(shape.width - 1, shape.hotX || 0));
  const hotY = Math.max(0, Math.min(shape.height - 1, shape.hotY || 0));
  return {
    widthVp: round1(shape.width * scale),
    heightVp: round1(shape.height * scale),
    hotXvp: round1(hotX * scale),
    hotYvp: round1(hotY * scale),
    dataUri: 'data:image/png;base64,' + shape.pngBase64,
  };
}

export function mobileFallbackCursor(mouseSize: number, videoScale?: number): MobileFallbackCursor {
  const factor = safeCursorVideoScale(videoScale) * clampMobileMouseSize(mouseSize);
  const boxVp = Math.max(MOBILE_CURSOR_MIN_VP, Math.min(MOBILE_CURSOR_MAX_VP, FALLBACK_REFERENCE_BOX * factor));
  const scale = boxVp / FALLBACK_REFERENCE_BOX;
  return {
    widthVp: round1(FALLBACK_BASE_WIDTH * scale),
    heightVp: round1(FALLBACK_BASE_HEIGHT * scale),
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
  remoteDpi?: number,
): PcCursorSize {
  const safeW = Math.max(1, Math.min(256, Math.round(width || 32)));
  const safeH = Math.max(1, Math.min(256, Math.round(height || 32)));
  const safeDensity = Number.isFinite(densityPixels) ? Math.max(1, Math.min(4, densityPixels)) : 1;
  // The remote sends cursor bitmaps already scaled for its Windows DPI, so on a
  // 150%/200% remote display the PNG is 1.5x/2x larger. Normalize by 100/dpi so
  // the client draws the same physical cursor size as its own local cursor.
  const validDpi = typeof remoteDpi === 'number' && Number.isFinite(remoteDpi) && remoteDpi >= 50 && remoteDpi <= 500
    ? remoteDpi
    : 100;
  const dpiFactor = validDpi === 100 ? 1 : 100 / validDpi;
  // HarmonyOS SetCustomCursor does not upscale 32x32 PNGs on HiDPI PC displays even with
  // followSystem=true; scale to the display's vp density while staying within 256x256 px.
  const maxScale = 256 / Math.max(safeW, safeH);
  const scale = Math.min(safeDensity * dpiFactor, maxScale);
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

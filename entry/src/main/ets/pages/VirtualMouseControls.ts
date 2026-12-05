// SPDX-License-Identifier: GPL-3.0-only
import { MobileInput, RemoteInput } from './MobileInput';
import { TouchEventKind, TouchPoint } from './MobileTouch';
import { VirtualMouse } from './VirtualMouse';

export enum VirtualMouseZone {
  Gap, Left, Right, Middle, ScrollUp, ScrollDown
}

export interface VirtualMousePanelArea {
  zone: VirtualMouseZone;
  id: string;
  label: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

const POSITION_X_ORIGIN: number = 20;
const POSITION_Y_ORIGIN: number = 30;
const EDGE_INSET: number = 8;
const BUTTON_SIZE: number = 48;
const PAIR_GAP: number = 20;
const PAIR_CENTER_Y: number = 0.74;
const WHEEL_WIDTH: number = 32;
const WHEEL_HALF_HEIGHT: number = 42;
const WHEEL_GAP: number = 4;
const SIDE_INSET: number = 16;
const SIDE_GAP: number = 12;

export interface VirtualMousePanelLayout {
  scale: number;
  left: number;
  top: number;
  width: number;
  height: number;
  preferenceX: number;
  preferenceY: number;
  areas: VirtualMousePanelArea[];
}

export function virtualMousePlateOpacity(preferredOpacity: number): number {
  return preferredOpacity * 0.5;
}

export function virtualMousePanelLayout(stageWidth: number, stageHeight: number, size: number,
  preferenceX: number, preferenceY: number): VirtualMousePanelLayout {
  const pairHalfWidth = BUTTON_SIZE + PAIR_GAP / 2;
  const sideWidth = SIDE_INSET + WHEEL_WIDTH + SIDE_GAP + BUTTON_SIZE;
  const wheelHalfHeight = WHEEL_HALF_HEIGHT + WHEEL_GAP / 2;
  const pairCenterX = stageWidth / 2;
  const pairCenterY = stageHeight * PAIR_CENTER_Y;
  const sideCenterY = stageHeight / 2;
  // The groups can fit beside each other or, on taller stages, above and below each other.
  const sideBySide = pairCenterX / (pairHalfWidth + sideWidth + EDGE_INSET);
  const stacked = (pairCenterY - sideCenterY) / (BUTTON_SIZE / 2 + wheelHalfHeight + EDGE_INSET);
  const widthFit = stageWidth / (2 * (pairHalfWidth + EDGE_INSET));
  const heightFit = (stageHeight - pairCenterY) / (BUTTON_SIZE / 2 + EDGE_INSET);
  const scale = Math.max(0, Math.min(size, Math.max(sideBySide, stacked), widthFit, heightFit));

  const inset = EDGE_INSET * scale;
  const buttonSize = BUTTON_SIZE * scale;
  const pairLeft = pairCenterX - pairHalfWidth * scale;
  const pairTop = pairCenterY - buttonSize / 2;
  const wheelLeft = stageWidth - (SIDE_INSET + WHEEL_WIDTH) * scale;
  const wheelTop = sideCenterY - wheelHalfHeight * scale;
  const middleLeft = stageWidth - sideWidth * scale;
  const left = Math.min(pairLeft, middleLeft);
  const top = Math.min(pairTop, wheelTop);
  const right = Math.max(pairCenterX + pairHalfWidth * scale, stageWidth - SIDE_INSET * scale);
  const bottom = Math.max(pairTop + buttonSize, sideCenterY + wheelHalfHeight * scale);
  // The previous 20/30 defaults anchor the new layout. Saved values shift it within the stage.
  const offsetX = Math.max(inset - left, Math.min(preferenceX - POSITION_X_ORIGIN, stageWidth - inset - right));
  const offsetY = Math.max(inset - top, Math.min(preferenceY - POSITION_Y_ORIGIN, stageHeight - inset - bottom));
  const areas: VirtualMousePanelArea[] = [
    { zone: VirtualMouseZone.Left, id: 'virtualMouseLeft', label: '左键',
      x: pairLeft - left, y: pairTop - top, width: buttonSize, height: buttonSize },
    { zone: VirtualMouseZone.Right, id: 'virtualMouseRight', label: '右键',
      x: pairCenterX + PAIR_GAP / 2 * scale - left, y: pairTop - top, width: buttonSize, height: buttonSize },
    { zone: VirtualMouseZone.Middle, id: 'virtualMouseMiddle', label: '中键',
      x: middleLeft - left, y: sideCenterY - buttonSize / 2 - top, width: buttonSize, height: buttonSize },
    { zone: VirtualMouseZone.ScrollUp, id: 'virtualMouseScrollUp', label: '上滚',
      x: wheelLeft - left, y: wheelTop - top, width: WHEEL_WIDTH * scale, height: WHEEL_HALF_HEIGHT * scale },
    { zone: VirtualMouseZone.ScrollDown, id: 'virtualMouseScrollDown', label: '下滚',
      x: wheelLeft - left, y: sideCenterY + WHEEL_GAP / 2 * scale - top,
      width: WHEEL_WIDTH * scale, height: WHEEL_HALF_HEIGHT * scale }
  ];
  return {
    scale, areas, left: left + offsetX, top: top + offsetY,
    width: right - left, height: bottom - top,
    preferenceX: POSITION_X_ORIGIN + offsetX, preferenceY: POSITION_Y_ORIGIN + offsetY
  };
}

export function virtualMouseZoneAt(x: number, y: number, areas: VirtualMousePanelArea[]): VirtualMouseZone {
  for (const area of areas) {
    if (x >= area.x && x < area.x + area.width && y >= area.y && y < area.y + area.height) {
      return area.zone;
    }
  }
  return VirtualMouseZone.Gap;
}

export interface VirtualMouseMotion {
  width: number;
  height: number;
  speed: number;
}

export interface VirtualMouseCallbacks {
  canInput: () => boolean;
  send: (owner: string, events: RemoteInput[]) => boolean;
  showPointer: () => void;
  releaseInput: () => void;
  middleButton: (down: boolean, queued: boolean) => void;
}

const SCROLL_DELAY_MS: number = 350;
const SCROLL_REPEAT_MS: number = 100;
const WHEEL_NOTCH: number = 120;

function buttonForZone(zone: VirtualMouseZone): number {
  switch (zone) {
    case VirtualMouseZone.Left: return 1;
    case VirtualMouseZone.Right: return 2;
    case VirtualMouseZone.Middle: return 4;
    default: return 0;
  }
}

function wheelForZone(zone: VirtualMouseZone): number {
  if (zone === VirtualMouseZone.ScrollUp) { return WHEEL_NOTCH; }
  if (zone === VirtualMouseZone.ScrollDown) { return -WHEEL_NOTCH; }
  return 0;
}

interface PanelContact {
  id: number;
  zone: VirtualMouseZone;
  timer: number;
}

// The panel and canvas share contact ownership and the existing local pointer.
// The page owns the session gate and observes physical contacts across mode changes.
export class VirtualMouseControls {
  private panel: Map<number, PanelContact> = new Map();
  private canvas: Set<number> = new Set();
  private canvasPaired: boolean = false;
  private epoch: number = 0;
  private pointer: VirtualMouse;
  private mobile: MobileInput;
  private callbacks: VirtualMouseCallbacks;

  constructor(pointer: VirtualMouse, mobile: MobileInput, callbacks: VirtualMouseCallbacks) {
    this.pointer = pointer;
    this.mobile = mobile;
    this.callbacks = callbacks;
  }

  ownsPanelContact(id: number): boolean { return this.panel.has(id); }

  // For the session's input-reset observer. The session sends native release-all.
  resetLocal(): void {
    this.epoch++;
    this.panel.forEach((contact: PanelContact) => this.stopScroll(contact));
    this.panel.clear();
    this.canvas.clear();
    this.canvasPaired = false;
    this.pointer.cancel();
    this.mobile.cancel();
  }

  cancel(): void {
    if (this.panel.size || this.canvas.size) { this.releaseInput(); }
  }

  private releaseInput(): void {
    this.resetLocal();
    this.callbacks.releaseInput();
  }

  private accepts(kind: TouchEventKind): boolean {
    if (kind === TouchEventKind.Cancel || !this.callbacks.canInput()) {
      this.cancel();
      return false;
    }
    return true;
  }

  canvasTouch(kind: TouchEventKind, points: TouchPoint[], now: number, motion: VirtualMouseMotion): void {
    if (!this.accepts(kind)) { return; }
    const epoch = this.epoch;
    for (const point of points) {
      if (this.epoch !== epoch) { break; }
      if (kind === TouchEventKind.Down) {
        this.canvasDown(point, now);
      } else if (kind === TouchEventKind.Move && this.canvas.has(point.id)) {
        if (this.pointer.move(point.id, point.x, point.y, motion.width, motion.height, motion.speed)) {
          this.callbacks.showPointer();
          this.mobile.absolute(this.pointer.x, this.pointer.y);
        }
      } else if (kind === TouchEventKind.Up) {
        this.canvasUp(point, now);
      }
    }
  }

  private canvasDown(point: TouchPoint, now: number): void {
    if (this.ownsPanelContact(point.id) || this.canvas.has(point.id)) { return; }
    this.canvas.add(point.id);
    if (this.canvas.size > 1) {
      this.pointer.cancel();
      this.canvasPaired = true;
      return;
    }
    this.canvasPaired = Array.from(this.panel.values()).some((contact: PanelContact) =>
      buttonForZone(contact.zone) !== 0 || wheelForZone(contact.zone) !== 0);
    this.pointer.down(point.id, point.x, point.y, now);
    this.callbacks.showPointer();
  }

  private canvasUp(point: TouchPoint, now: number): void {
    if (!this.canvas.delete(point.id)) { return; }
    const tap = this.pointer.up(point.id, point.x, point.y, now) && !this.canvasPaired;
    if (this.canvas.size) { return; }
    this.canvasPaired = false;
    const owner = 'virtual-mouse:canvas:' + point.id;
    if (tap) {
      this.send(owner, [this.anchor(), { action: 'mouse_press', button: 1 }, { action: 'mouse_release', button: 1 }]);
    } else {
      this.send(owner, []);
    }
  }

  panelTouch(kind: TouchEventKind, points: TouchPoint[], areas: VirtualMousePanelArea[]): void {
    if (!this.accepts(kind) || kind === TouchEventKind.Move) { return; }
    const epoch = this.epoch;
    for (const point of points) {
      if (this.epoch !== epoch) { break; }
      if (kind === TouchEventKind.Down) {
        this.panelDown(point, areas);
        continue;
      }
      const contact = this.panel.get(point.id);
      if (contact) { this.panelUp(contact); }
    }
  }

  private panelDown(point: TouchPoint, areas: VirtualMousePanelArea[]): void {
    if (this.panel.has(point.id) || this.canvas.has(point.id)) { return; }
    const hit = virtualMouseZoneAt(point.x, point.y, areas);
    const occupied = Array.from(this.panel.values()).some((contact: PanelContact) => contact.zone === hit);
    const contact: PanelContact = { id: point.id, zone: occupied ? VirtualMouseZone.Gap : hit, timer: -1 };
    this.panel.set(point.id, contact);
    const button = buttonForZone(contact.zone);
    const wheel = wheelForZone(contact.zone);
    if (button || wheel) {
      this.canvasPaired = this.canvas.size > 0;
      this.callbacks.showPointer();
    }
    if (button) {
      this.panelButton(contact, button, true);
    } else if (wheel && this.send(this.panelOwner(contact), [this.anchor(), this.scroll(wheel)])) {
      this.repeatScroll(contact, wheel, SCROLL_DELAY_MS);
    }
  }

  private panelUp(contact: PanelContact): void {
    this.panel.delete(contact.id);
    this.stopScroll(contact);
    const button = buttonForZone(contact.zone);
    if (button) {
      this.panelButton(contact, button, false);
    }
  }

  private panelButton(contact: PanelContact, button: number, down: boolean): void {
    const event: RemoteInput = { action: down ? 'mouse_press' : 'mouse_release', button };
    const queued = this.send(this.panelOwner(contact), down ? [this.anchor(), event] : [event]);
    if (contact.zone === VirtualMouseZone.Middle) { this.callbacks.middleButton(down, queued); }
  }

  private repeatScroll(contact: PanelContact, wheel: number, delay: number): void {
    contact.timer = setTimeout(() => {
      // A cleared callback may already be queued, including after an ID is reused.
      if (this.panel.get(contact.id) !== contact) { return; }
      contact.timer = -1;
      if (!this.callbacks.canInput()) { this.cancel(); return; }
      if (this.send(this.panelOwner(contact), [this.scroll(wheel)])) {
        this.repeatScroll(contact, wheel, SCROLL_REPEAT_MS);
      }
    }, delay);
  }

  private stopScroll(contact: PanelContact): void {
    if (contact.timer >= 0) { clearTimeout(contact.timer); contact.timer = -1; }
  }

  private panelOwner(contact: PanelContact): string { return 'virtual-mouse:panel:' + contact.id; }

  private anchor(): RemoteInput {
    return { action: 'mouse_move_absolute', abs_x: this.pointer.x, abs_y: this.pointer.y };
  }

  private scroll(wheel: number): RemoteInput {
    return { action: 'mouse_scroll', delta_x: 0, delta_y: wheel };
  }

  private send(owner: string, events: RemoteInput[]): boolean {
    const epoch = this.epoch;
    const queued = this.mobile.flush() && this.epoch === epoch &&
      (events.length === 0 || this.callbacks.send(owner, events));
    // The shared dispatcher can synchronously invoke the session's reset observer.
    if (!queued && this.epoch === epoch) { this.releaseInput(); }
    return queued && this.epoch === epoch;
  }
}

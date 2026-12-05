// SPDX-License-Identifier: GPL-3.0-only
import { MobileInput, RemoteInput } from './MobileInput';
import { MobileTouch, TouchAction, TouchActionKind, TouchButton, TouchEventKind, TouchPoint, TouchView } from './MobileTouch';

export enum TrackpadEnd {
  Up = 'up',
  PlatformCancel = 'platform_cancel',
  InputGate = 'input_gate',
  Reset = 'reset',
  ContactSequence = 'contact_sequence'
}

export enum TrackpadAction {
  None = 'none',
  LeftClick = 'left_click',
  RightClick = 'right_click',
  LeftDrag = 'left_drag',
  Scroll = 'scroll'
}

export enum TrackpadCandidate {
  None = 'none',
  TaskView = 'task_view',
  ShowDesktop = 'show_desktop',
  WindowLeft = 'window_left',
  WindowRight = 'window_right',
  DesktopLeft = 'desktop_left',
  DesktopRight = 'desktop_right'
}

export interface TrackpadObservation {
  gesture: number;
  contacts: number;
  peakContacts: number;
  end?: TrackpadEnd;
  action: TrackpadAction;
  candidate: TrackpadCandidate;
}

export interface TrackpadShortcut {
  modifiers: number[];
  key: number;
}

const VK_TAB: number = 9;
const VK_D: number = 68;
const VK_LEFT: number = 37;
const VK_RIGHT: number = 39;
const VK_LWIN: number = 91;
const VK_LSHIFT: number = 160;
const VK_LCONTROL: number = 162;
const VK_LALT: number = 164;

export function windowsTrackpadShortcut(observation: TrackpadObservation): TrackpadShortcut | undefined {
  if (observation.end !== TrackpadEnd.Up || observation.contacts !== 0 || observation.action !== TrackpadAction.None) {
    return undefined;
  }
  switch (observation.candidate) {
    case TrackpadCandidate.TaskView: return { modifiers: [VK_LWIN], key: VK_TAB };
    case TrackpadCandidate.ShowDesktop: return { modifiers: [VK_LWIN], key: VK_D };
    case TrackpadCandidate.WindowLeft: return { modifiers: [VK_LALT, VK_LSHIFT], key: VK_TAB };
    case TrackpadCandidate.WindowRight: return { modifiers: [VK_LALT], key: VK_TAB };
    case TrackpadCandidate.DesktopLeft: return { modifiers: [VK_LWIN, VK_LCONTROL], key: VK_LEFT };
    case TrackpadCandidate.DesktopRight: return { modifiers: [VK_LWIN, VK_LCONTROL], key: VK_RIGHT };
    default: return undefined;
  }
}

class TrackpadStroke {
  readonly gesture: number;
  ids: number[] = [];
  contacts: number = 0;
  peakContacts: number = 0;
  lastTime: number = 0;
  lifted: boolean = false;
  suppressed: boolean = false;
  swipeStart: TouchPoint[] = [];
  action: TrackpadAction = TrackpadAction.None;
  candidate: TrackpadCandidate = TrackpadCandidate.None;

  constructor(gesture: number) {
    this.gesture = gesture;
  }
}

function validContacts(points: TouchPoint[]): boolean {
  const ids: Set<number> = new Set();
  for (const point of points) {
    if (!Number.isInteger(point.id) || point.id < 0 || ids.has(point.id) ||
      !Number.isFinite(point.x) || !Number.isFinite(point.y)) {
      return false;
    }
    ids.add(point.id);
  }
  return true;
}

function continues(ids: number[], kind: TouchEventKind, active: TouchPoint[], changed: TouchPoint[]): boolean {
  switch (kind) {
    case TouchEventKind.Down:
      return active.length === ids.length + changed.length &&
        ids.every((id: number) => active.some((point: TouchPoint) => point.id === id)) &&
        changed.every((point: TouchPoint) => !ids.includes(point.id) &&
          active.some((live: TouchPoint) => live.id === point.id));
    case TouchEventKind.Move:
      return active.length === ids.length && active.every((point: TouchPoint) => ids.includes(point.id));
    case TouchEventKind.Up:
      return ids.length === active.length + changed.length &&
        active.every((point: TouchPoint) => ids.includes(point.id)) &&
        changed.every((point: TouchPoint) => ids.includes(point.id) &&
          !active.some((live: TouchPoint) => live.id === point.id));
    default:
      return false;
  }
}

// The same three or four contacts must move together along one dominant axis.
// Displacement is measured in local touch units and stays inside the recognizer.
function swipeCandidate(start: TouchPoint[], end: TouchPoint[]): TrackpadCandidate {
  const deltas: TouchPoint[] = [];
  let dx = 0;
  let dy = 0;
  for (const origin of start) {
    const point = end.find((item: TouchPoint) => item.id === origin.id);
    if (point === undefined) {
      return TrackpadCandidate.None;
    }
    const delta: TouchPoint = { id: origin.id, x: point.x - origin.x, y: point.y - origin.y };
    deltas.push(delta);
    dx += delta.x;
    dy += delta.y;
  }
  const horizontal = Math.abs(dx) >= Math.abs(dy);
  const primary = horizontal ? dx : dy;
  const cross = horizontal ? dy : dx;
  if (Math.abs(primary) < 48 * start.length || Math.abs(primary) < 1.5 * Math.abs(cross) ||
    (!horizontal && start.length === 4)) {
    return TrackpadCandidate.None;
  }
  const direction = Math.sign(primary);
  for (const delta of deltas) {
    const along = horizontal ? delta.x : delta.y;
    const across = horizontal ? delta.y : delta.x;
    if (along * direction < 24 || Math.abs(across) > Math.abs(along)) {
      return TrackpadCandidate.None;
    }
  }
  if (!horizontal) {
    return direction < 0 ? TrackpadCandidate.TaskView : TrackpadCandidate.ShowDesktop;
  }
  if (start.length === 3) {
    return direction < 0 ? TrackpadCandidate.WindowLeft : TrackpadCandidate.WindowRight;
  }
  return direction < 0 ? TrackpadCandidate.DesktopLeft : TrackpadCandidate.DesktopRight;
}

// Keep the existing wheel scaling and batching in a queue dedicated to this gesture source.
export class TrackpadWheel {
  private readonly input: MobileInput;
  private readonly anchor: () => boolean;
  private directionX: number = 0;
  private directionY: number = 0;
  private generation: number = 0;

  constructor(anchor: () => boolean, send: (events: RemoteInput[]) => boolean) {
    this.anchor = anchor;
    this.input = new MobileInput(send);
  }

  move(action: TouchAction): void {
    const generation = this.generation;
    if (action.scrollStarted && (!this.anchor() || generation !== this.generation)) {
      return;
    }
    const x = Math.sign(action.dx);
    const y = Math.sign(action.dy);
    const reversed = x * this.directionX < 0 || y * this.directionY < 0;
    if (reversed && (!this.flush() || generation !== this.generation)) {
      return;
    }
    if (x !== 0) {
      this.directionX = x;
    }
    if (y !== 0) {
      this.directionY = y;
    }
    this.input.scroll(action.dx, action.dy);
  }

  flush(): boolean {
    this.directionX = 0;
    this.directionY = 0;
    return this.input.flush();
  }

  cancel(): void {
    this.generation++;
    this.directionX = 0;
    this.directionY = 0;
    this.input.cancel();
  }
}

export class TrackpadGestures {
  readonly touch: MobileTouch;
  private readonly wheel: TrackpadWheel | undefined;
  private onAction: (action: TouchAction) => void;
  private observe: (observation: TrackpadObservation) => void;
  private stroke: TrackpadStroke | undefined = undefined;
  private dispatching: TrackpadStroke | undefined = undefined;
  private sequence: number = 0;
  private awaitingDown: boolean = false;

  constructor(onAction: (action: TouchAction) => void, onView: (view: TouchView) => void,
    observe: (observation: TrackpadObservation) => void, wheel: TrackpadWheel | undefined) {
    this.onAction = onAction;
    this.observe = observe;
    this.wheel = wheel;
    this.touch = new MobileTouch((action: TouchAction) => this.forward(action), onView);
  }

  // active contains all effective contacts after the event. changed contains the
  // new Down or ended Up contacts. The page keeps its existing mode, view and gates.
  handle(kind: TouchEventKind, active: TouchPoint[], changed: TouchPoint[], now: number, enabled: boolean = true): void {
    if (kind === TouchEventKind.Cancel || !enabled) {
      this.cancel(kind === TouchEventKind.Cancel ? TrackpadEnd.PlatformCancel : TrackpadEnd.InputGate);
      return;
    }
    const valid = validContacts(active) && (kind === TouchEventKind.Move || validContacts(changed)) &&
      Number.isFinite(now) && now >= 0;
    if (this.stroke === undefined) {
      if (active.length === 0) {
        this.awaitingDown = false;
        return;
      }
      if (kind !== TouchEventKind.Down || !valid || !continues([], kind, active, changed)) {
        if (valid && !this.awaitingDown) {
          this.awaitingDown = true;
          const incomplete = new TrackpadStroke(++this.sequence);
          this.recordCount(incomplete, active.length);
          this.report(incomplete, TrackpadEnd.ContactSequence);
        }
        return;
      }
      this.awaitingDown = false;
      this.stroke = new TrackpadStroke(++this.sequence);
    }

    const stroke = this.stroke;
    const grewToSwipe = active.length > stroke.peakContacts && active.length >= 3;
    const countChanged = active.length !== stroke.contacts;
    if (valid) {
      this.recordCount(stroke, active.length);
    }
    if (!valid || now < stroke.lastTime || !continues(stroke.ids, kind, active, changed)) {
      this.cancel(TrackpadEnd.ContactSequence);
      return;
    }
    if (kind !== TouchEventKind.Move && changed.length === 0) {
      return;
    }

    stroke.ids = active.map((point: TouchPoint) => point.id);
    stroke.lastTime = now;
    if (countChanged && active.length > 0) {
      this.report(stroke);
    }
    if (this.stroke !== stroke) {
      return;
    }
    if (!stroke.suppressed) {
      if (active.length > 4 || (kind === TouchEventKind.Down && (stroke.lifted || stroke.action !== TrackpadAction.None))) {
        stroke.suppressed = true;
        stroke.candidate = TrackpadCandidate.None;
        this.stopLower(stroke);
      } else if (grewToSwipe) {
        this.stopLower(stroke);
        stroke.swipeStart = active.map((point: TouchPoint): TouchPoint => {
          return { id: point.id, x: point.x, y: point.y };
        });
      }
    }
    if (this.stroke !== stroke) {
      return;
    }
    if (kind === TouchEventKind.Up) {
      // Judge the full contact set at its first lift. Wait for every contact
      // to lift cleanly before reporting a candidate.
      if (!stroke.suppressed && !stroke.lifted && stroke.swipeStart.length > 0) {
        stroke.candidate = swipeCandidate(stroke.swipeStart, active.concat(changed));
      }
      stroke.lifted = true;
    }

    if (!stroke.suppressed && stroke.peakContacts <= 2) {
      this.dispatching = stroke;
      try {
        this.touch.handle(kind, kind === TouchEventKind.Up ? changed : active, active, now);
      } finally {
        this.dispatching = undefined;
      }
    }
    if (this.stroke === stroke && active.length === 0) {
      this.complete(stroke);
    }
  }

  cancel(reason: TrackpadEnd = TrackpadEnd.Reset): void {
    const stroke = this.stroke;
    this.stroke = undefined;
    if (stroke !== undefined) {
      this.awaitingDown = stroke.contacts > 0;
    }
    this.wheel?.cancel();
    this.touch.cancel();
    if (stroke !== undefined) {
      this.report(stroke, reason);
    } else if (reason === TrackpadEnd.PlatformCancel) {
      this.awaitingDown = true;
      this.report(new TrackpadStroke(++this.sequence), reason);
    }
  }

  private stopLower(stroke: TrackpadStroke): void {
    if (stroke.action === TrackpadAction.Scroll) {
      this.wheel?.cancel();
    }
    this.touch.cancel();
  }

  private forward(action: TouchAction): void {
    const stroke = this.stroke;
    if (this.dispatching !== undefined && this.dispatching !== stroke && action.kind !== TouchActionKind.Release) {
      return;
    }
    if (stroke !== undefined) {
      if (action.kind === TouchActionKind.Scroll) {
        // MobileTouch emits its first scroll after the pair crosses its motion slop.
        stroke.action = TrackpadAction.Scroll;
        if (this.wheel !== undefined) {
          this.wheel.move(action);
          return;
        }
      } else if (action.kind === TouchActionKind.Press) {
        if (stroke.contacts > 0) {
          stroke.action = TrackpadAction.LeftDrag;
        } else {
          stroke.action = action.button === TouchButton.Left ? TrackpadAction.LeftClick : TrackpadAction.RightClick;
        }
      }
    }
    this.onAction(action);
  }

  private complete(stroke: TrackpadStroke): void {
    if (stroke.action === TrackpadAction.Scroll && !stroke.suppressed) {
      this.wheel?.flush();
    }
    if (this.stroke === stroke) {
      this.stroke = undefined;
      this.report(stroke, TrackpadEnd.Up);
    }
  }

  private recordCount(stroke: TrackpadStroke, count: number): void {
    stroke.contacts = count;
    stroke.peakContacts = Math.max(count, stroke.peakContacts);
  }

  private report(stroke: TrackpadStroke, end?: TrackpadEnd): void {
    this.observe({
      gesture: stroke.gesture, contacts: stroke.contacts, peakContacts: stroke.peakContacts, end: end,
      action: end === undefined ? TrackpadAction.None : stroke.action,
      candidate: end === TrackpadEnd.Up ? stroke.candidate : TrackpadCandidate.None
    });
  }
}

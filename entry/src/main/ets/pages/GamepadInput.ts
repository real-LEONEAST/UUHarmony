import { RemoteInput } from './MobileInput';

// Harmony key codes mapped to the Windows gamepad button mask.
const masks = new Map<number, number>([
  [2012, 1], [2013, 2], [2014, 4], [2015, 8], [2312, 16], [2311, 32],
  [2314, 64], [2315, 128], [2307, 256], [2308, 512],
  [2301, 4096], [2302, 8192], [2304, 16384], [2305, 32768]
]);
// 1024 is the Xbox guide bit. It travels as a normal button and never as an axis.
const AXIS_TOKEN = /^ga:(ls|rs):([xy]):(-?1)$/;
function stick(value:number):number {
  const bounded = Math.max(-1, Math.min(1, value));
  if (bounded === 0) { return 0; }
  return Math.round(bounded * (bounded < 0 ? 32768 : 32767));
}
function clampStrength(value:number):number {
  return Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : 1;
}
function axisIndex(stickName:string, axisName:string):number {
  return (stickName === 'rs' ? 2 : 0) + (axisName === 'y' ? 1 : 0);
}
export class GamepadInput {
  device = -1;
  private buttons = 0;
  private digitalTriggers = 0;
  private axes: number[] = new Array<number>(8).fill(0);
  private virtualButtons = 0;
  private virtualTriggers = 0;
  private virtualAxes: number[] = new Array<number>(4).fill(0);
  private virtualAxisTokens: Map<string, number> = new Map();
  private attached = false;
  private dirty = false;
  constructor(private sink:(events:RemoteInput[])=>boolean) {}

  reset():void {
    const wasAttached = this.attached;
    this.device = -1;
    this.attached = false;
    this.dirty = false;
    this.buttons = 0;
    this.digitalTriggers = 0;
    this.axes.fill(0);
    this.virtualButtons = 0;
    this.virtualTriggers = 0;
    this.virtualAxes.fill(0);
    this.virtualAxisTokens.clear();
    if (wasAttached) {
      // Recenter then detach so a suspended/disconnected session cannot keep a stick held.
      try {
        this.sink([
          {action:'gpd_update',index:0,buttons:0,left_thumb_x:0,left_thumb_y:0,
            right_thumb_x:0,right_thumb_y:0,left_trigger:0,right_trigger:0},
          {action:'gpd_disconnect',index:0}
        ]);
      } catch (_) {}
    }
  }
  private select(id:number):boolean {
    if (!Number.isInteger(id) || id < 0 || (this.device >= 0 && id !== this.device)) { return false; }
    this.device = id;
    return true;
  }
  key(id:number, code:number, down:boolean):boolean {
    const mask = masks.get(code) || 0;
    const trigger = code === 2309 ? 1 : code === 2310 ? 2 : 0;
    if (!(mask || trigger) || !this.select(id)) { return false; }
    const next = down ? this.buttons | mask : this.buttons & ~mask;
    const nextTriggers = down ? this.digitalTriggers | trigger : this.digitalTriggers & ~trigger;
    if (next !== this.buttons || nextTriggers !== this.digitalTriggers) {
      this.buttons = next;
      this.digitalTriggers = nextTriggers;
      this.dirty = true;
      this.flush(); // Keep press and release in order, even within one video frame.
    }
    return true;
  }
  virtualKey(token:string, down:boolean):boolean {
    const trigger = token === 'gt:1' ? 1 : token === 'gt:2' ? 2 : 0;
    const mask = trigger ? 0 : (!token.startsWith('g:') ? 0 : Number(token.slice(2)));
    if (!(mask || trigger) || !Number.isInteger(mask) || mask < 0 || mask > 0xFFFF) { return false; }
    if (!this.selectVirtual()) { return false; }
    this.virtualButtons = down ? this.virtualButtons | mask : this.virtualButtons & ~mask;
    this.virtualTriggers = down ? this.virtualTriggers | trigger : this.virtualTriggers & ~trigger;
    this.dirty = true;
    this.flush();
    return true;
  }
  virtualAxis(token:string, down:boolean, strength:number=1):boolean {
    const match = AXIS_TOKEN.exec(token);
    if (!match || !this.selectVirtual()) { return false; }
    if (down) {
      this.virtualAxisTokens.set(token, clampStrength(strength));
    } else {
      this.virtualAxisTokens.delete(token);
    }
    this.recomputeVirtualAxes();
    this.dirty = true;
    this.flush();
    return true;
  }
  private recomputeVirtualAxes():void {
    this.virtualAxes.fill(0);
    this.virtualAxisTokens.forEach((strength:number, token:string) => {
      const match = AXIS_TOKEN.exec(token);
      if (!match) { return; }
      const index = axisIndex(match[1], match[2]);
      const contribution = Number(match[3]) * clampStrength(strength);
      this.virtualAxes[index] = Math.max(-1, Math.min(1, this.virtualAxes[index] + contribution));
    });
  }
  private selectVirtual():boolean {
    // A physical controller keeps its index; the virtual scheme only claims an idle pad.
    // The virtual pad never claims a physical device id.
    return true;
  }
  axis(id:number, index:number, value:number):void {
    if (!Number.isInteger(index) || index < 0 || index > 7 || !Number.isFinite(value) ||
        !this.select(id)) { return; }
    const normalized = Math.max(-1, Math.min(1, value));
    if (this.axes[index] !== normalized) { this.axes[index] = normalized; this.dirty = true; }
  }
  flush():void {
    if (!this.dirty) { return; }
    const hatX = this.axes[6], hatY = this.axes[7];
    const horizontal = hatX < -0.5 ? 4 : hatX > 0.5 ? 8 : 0;
    const vertical = hatY < -0.5 ? 1 : hatY > 0.5 ? 2 : 0;
    const packet:RemoteInput = {
      action:'gpd_update', index:0, buttons:this.buttons | this.virtualButtons | horizontal | vertical,
      left_thumb_x:stick(this.axes[0] + this.virtualAxes[0]), left_thumb_y:stick(-this.axes[1] - this.virtualAxes[1]),
      right_thumb_x:stick(this.axes[2] + this.virtualAxes[2]), right_thumb_y:stick(-this.axes[3] - this.virtualAxes[3]),
      left_trigger:((this.digitalTriggers | this.virtualTriggers) & 1) ? 255 : Math.round(255*Math.max(0,this.axes[5])),
      right_trigger:((this.digitalTriggers | this.virtualTriggers) & 2) ? 255 : Math.round(255*Math.max(0,this.axes[4]))
    };
    const events:RemoteInput[] = [];
    if (!this.attached) { events.push({action:'gpd_connect',index:0}); }
    events.push(packet);
    if (this.sink(events)) { this.attached = true; this.dirty = false; }
  }
}

// SPDX-License-Identifier: GPL-3.0-only
import { UiColor } from './UiFoundation';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TouchEventKind, TouchPoint } from './MobileTouch';
import { VirtualMouseControls, VirtualMousePanelArea, VirtualMousePanelLayout,
  VirtualMouseZone, virtualMousePanelLayout, virtualMousePlateOpacity, virtualMouseZoneAt } from './VirtualMouseControls';

const PLATE_COLOR: ResourceColor = UiColor.mousePlate;
const GLYPH_OUTLINE: ResourceColor = UiColor.mouseOutline;
const GLYPH_FILL: ResourceColor = UiColor.mouseFill;
const BUTTON_MARK: ResourceColor = UiColor.mouseMark;

export function traceVirtualMouseMiddle(down: boolean, queued: boolean): void {
  hilog.info(0x0303, 'UUVirtualMouse', 'middle button=4 phase=%{public}s queued=%{public}d',
    down ? 'press' : 'release', queued ? 1 : 0);
}

@Component
export struct VirtualMousePanel {
  @Prop panelLayout: VirtualMousePanelLayout = virtualMousePanelLayout(0, 0, 1, 20, 30);
  @Prop mouseOpacity: number = 0.8;
  runtime: VirtualMouseControls | undefined = undefined;
  observeContacts: (event: TouchEvent) => void = () => {};

  private panelScale(): number { return this.panelLayout.scale; }

  private hitRegions(): Rectangle[] {
    return this.panelLayout.areas.map((area: VirtualMousePanelArea): Rectangle => ({
      x: area.x, y: area.y, width: area.width, height: area.height
    }));
  }

  private isWheel(zone: VirtualMouseZone): boolean {
    return zone === VirtualMouseZone.ScrollUp || zone === VirtualMouseZone.ScrollDown;
  }

  @Builder
  private plate(wheel: boolean) {
    Rect().width((wheel ? 16 : 26) * this.panelScale()).height((wheel ? 14 : 30) * this.panelScale())
      .radius((wheel ? 5 : 10) * this.panelScale()).fill(PLATE_COLOR)
      .opacity(virtualMousePlateOpacity(this.mouseOpacity)).accessibilityLevel('no')
  }

  // ArkUI primitives size and position every part of the glyph in vp.
  @Builder
  private mouseGlyph(zone: VirtualMouseZone) {
    Stack({ alignContent: Alignment.TopStart }) {
      Rect().width(21 * this.panelScale()).height(25 * this.panelScale()).radius(8 * this.panelScale())
        .fill(GLYPH_FILL).stroke(GLYPH_OUTLINE).strokeWidth(1.5 * this.panelScale())
      Rect().width(19 * this.panelScale()).height(1.25 * this.panelScale()).fill(GLYPH_OUTLINE)
        .position({ left: this.panelScale(), top: 12 * this.panelScale() })
      if (zone === VirtualMouseZone.Middle) {
        Rect().width(4 * this.panelScale()).height(7.5 * this.panelScale()).radius(2 * this.panelScale())
          .fill(BUTTON_MARK).position({ left: 8.5 * this.panelScale(), top: 3 * this.panelScale() })
      } else {
        Rect().width(7 * this.panelScale()).height(6.5 * this.panelScale()).radius(2 * this.panelScale())
          .fill(BUTTON_MARK).position({ left: (zone === VirtualMouseZone.Left ? 3 : 11) * this.panelScale(),
            top: 4 * this.panelScale() })
      }
    }.width(21 * this.panelScale()).height(25 * this.panelScale()).accessibilityLevel('no')
  }

  @Builder
  private scrollGlyph(up: boolean) {
    Stack({ alignContent: Alignment.Center }) {
      Rect().width(8 * this.panelScale()).height(1.7 * this.panelScale()).radius(this.panelScale())
        .fill(GLYPH_OUTLINE).rotate({ angle: up ? -45 : 45 }).translate({ x: -2.5 * this.panelScale() })
      Rect().width(8 * this.panelScale()).height(1.7 * this.panelScale()).radius(this.panelScale())
        .fill(GLYPH_OUTLINE).rotate({ angle: up ? 45 : -45 }).translate({ x: 2.5 * this.panelScale() })
    }.width(16 * this.panelScale()).height(12 * this.panelScale()).accessibilityLevel('no')
  }

  @Builder
  private glyph(zone: VirtualMouseZone) {
    if (this.isWheel(zone)) {
      this.scrollGlyph(zone === VirtualMouseZone.ScrollUp)
    } else {
      this.mouseGlyph(zone)
    }
  }

  private touch(event: TouchEvent): void {
    event.stopPropagation();
    const runtime = this.runtime;
    if (!runtime) { return; }
    this.observeContacts(event);
    if (event.type === TouchType.Cancel) { runtime.cancel(); return; }
    const kind = event.type === TouchType.Down ? TouchEventKind.Down :
      event.type === TouchType.Up ? TouchEventKind.Up : TouchEventKind.Move;
    const areas = this.panelLayout.areas;
    const points: TouchPoint[] = [];
    for (const point of event.changedTouches) {
      points.push({ id: point.id, x: point.x, y: point.y });
      if (kind === TouchEventKind.Down && virtualMouseZoneAt(point.x, point.y, areas) === VirtualMouseZone.Middle) {
        hilog.info(0x0303, 'UUVirtualMouse', 'middle touch hit');
      }
    }
    runtime.panelTouch(kind, points, areas);
  }

  aboutToDisappear(): void { this.runtime?.cancel(); }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(this.panelLayout.areas, (area: VirtualMousePanelArea, index: number) => {
        Stack({ alignContent: Alignment.Center }) {
          this.plate(this.isWheel(area.zone))
          this.glyph(area.zone)
        }
          .id(area.id).accessibilityLevel('yes').accessibilityText(area.label)
          .width(this.panelLayout.areas[index].width).height(this.panelLayout.areas[index].height)
          .position({ left: this.panelLayout.areas[index].x, top: this.panelLayout.areas[index].y })
          .hitTestBehavior(HitTestMode.None)
      }, (area: VirtualMousePanelArea) => area.id)
    }
    .id('virtualMousePanel').width(this.panelLayout.width).height(this.panelLayout.height)
    .position({ left: this.panelLayout.left, top: this.panelLayout.top })
    .responseRegion(this.hitRegions())
    .focusable(false).focusOnTouch(false).hitTestBehavior(HitTestMode.Block)
    .onTouch((event: TouchEvent) => this.touch(event))
  }
}

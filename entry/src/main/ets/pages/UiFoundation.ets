// UI-1 foundation. Semantic resources include a dark appearance; text follows system scaling.
export class UiSpace {
  static readonly page: number = 24;
  static readonly pageInset: number = 18;
  static readonly compactPage: number = 10;
  static readonly panel: number = 16;
  static readonly card: number = 20;
  static readonly gap: number = 12;
  static readonly gapSm: number = 8;
  // Surface cards and clipped list groups share one outline. Only selected cards add a stroke.
  static readonly radius: number = 18;
  static readonly buttonRadius: number = 14;
  static readonly controlRadius: number = 12;
  static readonly chipRadius: number = 10;
  static readonly keyRadius: number = 8;
  static readonly sheetRadius: number = 18;
}
export class UiOpacity {
  static readonly disabled: number = 0.5;
}
export class UiFont {
  static readonly icon: number = 24;
  static readonly micro: number = 10;
  static readonly title: number = 28;
  static readonly titleSm: number = 22;
  static readonly section: number = 20;
  static readonly heading: number = 18;
  static readonly body: number = 16;
  static readonly item: number = 15;
  static readonly bodySm: number = 14;
  static readonly caption: number = 13;
  static readonly captionSm: number = 12;
  static readonly action: number = 16;
  static readonly label: number = 11;
}
export class UiColor {
  static readonly tabShadow: ResourceColor = $r('app.color.ui_tab_shadow');
  static readonly remotePanel: ResourceColor = $r('app.color.ui_remote_panel');
  static readonly remoteGroup: ResourceColor = $r('app.color.ui_remote_group');
  static readonly terminalBackground: ResourceColor = $r('app.color.ui_terminal_background');
  static readonly terminalText: ResourceColor = $r('app.color.ui_terminal_text');
  static readonly scrim: ResourceColor = $r('app.color.ui_scrim');
  // These colors sit on top of arbitrary video or artwork in both themes.
  static readonly onMedia: ResourceColor = $r('app.color.ui_on_media');
  static readonly mediaCaption: ResourceColor = $r('app.color.ui_media_caption');
  static readonly mediaScrim: ResourceColor = $r('app.color.ui_media_scrim');
  static readonly privacyBackground: ResourceColor = $r('app.color.ui_privacy_background');
  static readonly railFill: ResourceColor = $r('app.color.ui_rail_fill');
  static readonly railStroke: ResourceColor = $r('app.color.ui_rail_stroke');
  static readonly keyFill: ResourceColor = $r('app.color.ui_key_fill');
  static readonly keyStroke: ResourceColor = $r('app.color.ui_key_stroke');
  static readonly planCanvas: ResourceColor = $r('app.color.ui_plan_canvas');
  static readonly planKeyFill: ResourceColor = $r('app.color.ui_plan_key_fill');
  static readonly planKeyDisabled: ResourceColor = $r('app.color.ui_plan_key_disabled');
  static readonly planKeyStroke: ResourceColor = $r('app.color.ui_plan_key_stroke');
  static readonly mousePlate: ResourceColor = $r('app.color.ui_mouse_plate');
  static readonly mouseOutline: ResourceColor = $r('app.color.ui_mouse_outline');
  static readonly mouseFill: ResourceColor = $r('app.color.ui_mouse_fill');
  static readonly mouseMark: ResourceColor = $r('app.color.ui_mouse_mark');
  static readonly background: ResourceColor = $r('app.color.ui_background');
  static readonly divider: ResourceColor = $r('app.color.ui_divider');
  static readonly surface: ResourceColor = $r('app.color.ui_surface');
  static readonly text: ResourceColor = $r('app.color.ui_text');
  static readonly secondary: ResourceColor = $r('app.color.ui_secondary');
  static readonly primary: ResourceColor = $r('app.color.ui_primary');
  static readonly onPrimary: ResourceColor = $r('app.color.ui_on_primary');
  static readonly primarySoft: ResourceColor = $r('app.color.ui_primary_soft');
  static readonly neutralSoft: ResourceColor = $r('app.color.ui_neutral_soft');
  static readonly success: ResourceColor = $r('app.color.ui_success');
  static readonly successSoft: ResourceColor = $r('app.color.ui_success_soft');
  static readonly warning: ResourceColor = $r('app.color.ui_warning');
  static readonly warningSoft: ResourceColor = $r('app.color.ui_warning_soft');
  static readonly error: ResourceColor = $r('app.color.ui_error');
  static readonly errorSoft: ResourceColor = $r('app.color.ui_error_soft');
}

// Library and remote controls share semantic resources and application appearance.
export class UiPalette {
  background: ResourceColor = UiColor.background;
  divider: ResourceColor = UiColor.divider;
  surface: ResourceColor = UiColor.surface;
  text: ResourceColor = UiColor.text;
  secondary: ResourceColor = UiColor.secondary;
  primary: ResourceColor = UiColor.primary;
  onPrimary: ResourceColor = UiColor.onPrimary;
  primarySoft: ResourceColor = UiColor.primarySoft;
  neutralSoft: ResourceColor = UiColor.neutralSoft;
  success: ResourceColor = UiColor.success;
  successSoft: ResourceColor = UiColor.successSoft;
  warning: ResourceColor = UiColor.warning;
  warningSoft: ResourceColor = UiColor.warningSoft;
  error: ResourceColor = UiColor.error;
  errorSoft: ResourceColor = UiColor.errorSoft;
  constructor(remote: boolean = false) {
    if (remote) {
      this.background = UiColor.remotePanel;
      this.surface = UiColor.remoteGroup;
    }
  }
}
const systemPalette: UiPalette = new UiPalette();
const remotePalette: UiPalette = new UiPalette(true);
export function uiPalette(remote: boolean = false): UiPalette { return remote ? remotePalette : systemPalette; }

@Component
export struct UiStatusBadge {
  @Prop label: string = '';
  @Prop tone: string = 'unknown';
  private ink(): ResourceColor { return this.tone === 'online' ? UiColor.success : UiColor.secondary; }
  build() {
    Row({ space: 6 }) {
      Circle().width(6).height(6).fill(this.ink()).accessibilityLevel('no')
      Text(this.label).fontSize(UiFont.caption).fontWeight(FontWeight.Medium).fontColor(this.ink())
    }.padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor(this.tone === 'online' ? UiColor.successSoft : UiColor.neutralSoft).borderRadius(UiSpace.chipRadius)
  }
}

@Component
export struct UiActionButton {
  @Prop label: string = '';
  @Prop available: boolean = true;
  onAction: () => void = () => {};
  build() {
    Button({ type: ButtonType.Normal }) {
      Text(this.label).fontSize(UiFont.action).fontWeight(FontWeight.Medium).fontColor(UiColor.onPrimary)
        .textAlign(TextAlign.Center).width('100%')
    }.width('100%').height('auto').constraintSize({ minHeight: 48 }).padding({ left: UiSpace.panel, right: UiSpace.panel, top: 13, bottom: 13 })
      .borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.primary).enabled(this.available)
      .accessibilityText(this.label).onClick(() => this.onAction())
  }
}

@Component
export struct UiNotice {
  @Prop text: string = '';
  @Prop tone: string = 'warning';
  onClose: () => void = () => {};
  @State private dismissedText: string = '';
  private visible(): boolean { return this.text.length > 0 && this.dismissedText !== this.text; }
  private close(): void {
    if (this.text.length === 0) { return; }
    this.dismissedText = this.text;
    this.onClose();
  }
  build() {
    if (this.visible()) {
      Row({ space: UiSpace.gapSm }) {
        Text(this.text).fontSize(UiFont.body).fontColor(this.tone === 'error' ? UiColor.error : UiColor.warning)
          .layoutWeight(1)
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize('16vp').accessibilityLevel('no')
            .fontColor([this.tone === 'error' ? UiColor.error : UiColor.warning])
        }.focusOnTouch(false).width(28).height(28).padding(0)
          .backgroundColor(Color.Transparent).borderRadius(UiSpace.buttonRadius)
          .accessibilityText('关闭提示').onClick(() => this.close())
      }.width('100%').padding({ left: 14, right: UiSpace.gapSm, top: UiSpace.gapSm, bottom: UiSpace.gapSm }).borderRadius(UiSpace.buttonRadius)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.tone === 'error' ? UiColor.errorSoft : UiColor.warningSoft)
    }
  }
}

@Component
export struct UiSecondaryButton {
  @Prop label: string = '';
  @Prop danger: boolean = false;
  @Prop available: boolean = true;
  onAction: () => void = () => {};
  build() {
    Button({ type: ButtonType.Normal }) {
      Text(this.label).fontSize(UiFont.action).fontWeight(FontWeight.Medium).fontColor(this.danger ? UiColor.error : UiColor.primary)
        .textAlign(TextAlign.Center).width('100%')
    }.width('100%').height('auto').constraintSize({ minHeight: 48 }).padding({ left: UiSpace.panel, right: UiSpace.panel, top: 13, bottom: 13 })
      .borderRadius(UiSpace.buttonRadius).backgroundColor(this.danger ? UiColor.errorSoft : UiColor.primarySoft).enabled(this.available)
      .accessibilityText(this.label).onClick(() => this.onAction())
  }
}

// Stateless layout defaults keep the page header and any navigation outside the scroll body.
// Each Scroll declares BarState.Off locally so nested and horizontal scrollers stay explicit.
export class UiPageScaffold {
  static readonly scrollAlign: Alignment = Alignment.Top;

  static padding(safeTop: number, safeBottom: number, horizontal: number = UiSpace.pageInset,
    top: number = UiSpace.gap, bottom: number = UiSpace.gap): Padding {
    return { left: horizontal, right: horizontal, top: safeTop + top, bottom: safeBottom + bottom };
  }

  static content(maxWidth: number = 720): ConstraintSizeOptions {
    return { maxWidth: maxWidth };
  }
}

// Unified page header: optional back button, parent breadcrumb, title, trailing text and close button.
@Component
export struct UiPageHeader {
  @Prop title: string = '';
  @Prop crumb: string = '';
  @Prop showBack: boolean = true;
  @Prop backEnabled: boolean = true;
  @Prop titleLines: number = 1;
  @Prop showClose: boolean = false;
  @Prop backId: string = '';
  @Prop closeId: string = '';
  @Prop trailingText: string = '';
  @Prop trailingId: string = '';
  @Prop backText: string = '返回';
  @Prop closeText: string = '关闭';
  onBack: () => void = () => {};
  onClose: () => void = () => {};
  build() {
    Row({ space: UiSpace.gapSm }) {
      if (this.showBack) {
        Button({ type: ButtonType.Normal }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.chevron_left')).fontSize('22vp').fontColor([UiColor.text]).accessibilityLevel('no')
          }.width('100%').height('100%')
        }.id(this.backId).width(44).height(44).padding(0).enabled(this.backEnabled)
          .backgroundColor(UiColor.surface).borderRadius(UiSpace.buttonRadius)
          .accessibilityText(this.backText).onClick(() => this.onBack())
      }
      if (this.crumb.length > 0) {
        Text(this.crumb).fontSize(UiFont.titleSm).fontWeight(FontWeight.Bold).fontColor(UiColor.secondary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('14vp').fontColor([UiColor.secondary]).accessibilityLevel('no')
      }
      Text(this.title).fontSize(UiFont.titleSm).fontWeight(FontWeight.Bold).fontColor(UiColor.text)
        .layoutWeight(1).maxLines(this.titleLines).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.trailingText.length > 0) {
        Text(this.trailingText).id(this.trailingId).fontSize(UiFont.caption).fontColor(UiColor.secondary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.showClose) {
        Button({ type: ButtonType.Normal }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize('20vp').fontColor([UiColor.text]).accessibilityLevel('no')
          }.width('100%').height('100%')
        }.id(this.closeId).width(44).height(44).padding(0)
          .backgroundColor(UiColor.surface).borderRadius(UiSpace.buttonRadius)
          .accessibilityText(this.closeText).onClick(() => this.onClose())
      }
    }.width('100%').alignItems(VerticalAlign.Center)
  }
}

// Unified switch row using the native Toggle with consistent disabled styling.
@Component
export struct UiToggleRow {
  @Prop title: string = '';
  @Prop hint: string = '';
  @Prop controlId: string = '';
  @Prop checked: boolean = false;
  @Prop available: boolean = true;
  onToggle: () => void = () => {};
  build() {
    Row({ space: UiSpace.gap }) {
      Column({ space: 4 }) {
        Text(this.title).fontSize(UiFont.item).fontColor(this.available ? UiColor.text : UiColor.secondary).width('100%')
        if (this.hint.length > 0) {
          Text(this.hint).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        }
      }.layoutWeight(1).accessibilityLevel('no-hide-descendants')
        .enabled(this.available)
        .onClick(() => { if (this.available) { this.onToggle(); } })
      Toggle({ type: ToggleType.Switch, isOn: this.checked })
        .id(this.controlId)
        .enabled(this.available)
        .accessibilityRole(AccessibilityRoleType.SWITCH).accessibilityChecked(this.checked)
        .accessibilityText(this.title)
        .accessibilityDescription(this.hint)
        .onChange((on: boolean) => {
          if (this.available && on !== this.checked) { this.onToggle(); }
        })
    }.width('100%').height('auto').constraintSize({ minHeight: 50 }).padding(UiSpace.gap)
      .borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft)
  }
}

// Unified single-select row: selected uses solid primary fill with onPrimary text and no icon.
@Component
export struct UiOptionRow {
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop accessibilityLabel: string = '';
  @Prop controlId: string = '';
  @Prop selected: boolean = false;
  @Prop available: boolean = true;
  @Prop minHeight: number = 52;
  onSelect: () => void = () => {};
  build() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 4 }) {
        Text(this.title).fontSize(UiFont.item).fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.selected ? UiColor.onPrimary : UiColor.text).width('100%')
        if (this.detail.length > 0) {
          Text(this.detail).fontSize(UiFont.captionSm).fontColor(this.selected ? UiColor.onPrimary : UiColor.secondary).width('100%')
        }
      }.width('100%')
    }.id(this.controlId).width('100%').height('auto').constraintSize({ minHeight: this.minHeight })
      .padding(UiSpace.gap).borderRadius(UiSpace.controlRadius)
      .backgroundColor(this.selected ? UiColor.primary : UiColor.neutralSoft)
      .accessibilityText(this.accessibilityLabel || this.title + (this.detail.length > 0 ? '，' + this.detail : ''))
      .accessibilitySelected(this.selected).enabled(this.available)
      .onClick(() => { if (this.available) { this.onSelect(); } })
  }
}

// Unified segmented selector used by simple two-to-five item groups.
@Component
export struct UiSegmentControl {
  @Prop keys: string[] = [];
  @Prop labels: string[] = [];
  @Prop selectedKey: string = '';
  @Prop available: boolean = true;
  @Prop segmentId: string = '';
  @Prop itemIdPrefix: string = '';
  onSelect: (key: string) => void = () => {};
  private labelAt(index: number): string { return index < this.labels.length ? this.labels[index] : ''; }
  build() {
    Row({ space: 4 }) {
      ForEach(this.keys, (key: string, index: number) => {
        Button({ type: ButtonType.Normal }) {
          Text(this.labelAt(index)).fontSize(UiFont.bodySm).fontWeight(FontWeight.Medium)
            .fontColor(this.selectedKey === key ? UiColor.onPrimary : UiColor.text)
            .width('100%').textAlign(TextAlign.Center)
        }.id(this.itemIdPrefix + key).layoutWeight(1).height(40).padding({ left: UiSpace.gapSm, right: UiSpace.gapSm })
          .borderRadius(UiSpace.chipRadius)
          .backgroundColor(this.selectedKey === key ? UiColor.primary : Color.Transparent)
          .accessibilityText(this.labelAt(index)).accessibilitySelected(this.selectedKey === key)
          .enabled(this.available)
          .onClick(() => { if (this.available) { this.onSelect(key); } })
      }, (key: string, index: number) => key + '|' + index)
    }.id(this.segmentId.length > 0 ? this.segmentId : 'uiSegment').width('100%').padding(4)
      .borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft)
  }
}

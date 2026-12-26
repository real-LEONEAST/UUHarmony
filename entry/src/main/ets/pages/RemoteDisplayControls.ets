import { FPS_TIERS } from './FrameRate';
import { UiColor, UiSpace, UiFont } from './UiFoundation';

// Selection changes the palette and accessibility state only. Row owns the width.
@Component
export struct DisplayOption {
  @Prop controlId: string = '';
  @Prop label: string = '';
  @Prop detail: string = '';
  @Prop selected: boolean = false;
  @Prop available: boolean = true;
  onSelect: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 2 }) {
        Text(this.label).fontSize(UiFont.bodySm).fontColor(this.selected ? UiColor.onPrimary : UiColor.text)
          .width('100%').textAlign(TextAlign.Center)
        if (this.detail.length > 0) {
          Text(this.detail).fontSize(UiFont.label).fontColor(this.selected ? UiColor.onPrimary : UiColor.secondary)
            .width('100%').textAlign(TextAlign.Center)
        }
      }.width('100%')
    }.id(this.controlId).layoutWeight(1).height('auto').constraintSize({ minHeight: this.detail.length ? 52 : 44 })
      .padding({ left: 3, right: 3, top: 6, bottom: 6 }).borderRadius(UiSpace.chipRadius)
      .backgroundColor(this.selected ? UiColor.primary : UiColor.neutralSoft)
      .accessibilityText(this.label + (this.detail.length ? '，' + this.detail : ''))
      .accessibilitySelected(this.selected).enabled(this.available).onClick(this.onSelect)
  }
}

@Component
export struct RemoteDisplayControls {
  @Prop quality: number = 5;
  @Prop bitrateMbps: number = 0;
  @Prop fps: number = 0;
  @Prop maxFps: number = 0;
  @Prop available: boolean = false;
  @Prop center: boolean = false;
  onQuality: (value: number, label: string) => void = () => {};
  onFps: (rate: number) => void = () => {};
  onCustom: () => void = () => {};

  @Builder
  qualityChoice(label: string, value: number, detail: string, centerId: string) {
    DisplayOption({ controlId: this.center ? centerId : 'qualityChoice' + value, label: label, detail: detail,
      selected: this.quality === value, available: this.available, onSelect: () => this.onQuality(value, label) })
  }

  build() {
    Column({ space: 8 }) {
      Text('目标帧率').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
      Row({ space: 5 }) {
        ForEach(FPS_TIERS, (rate: number) => {
          DisplayOption({ controlId: 'fps' + rate, label: rate + ' 帧', selected: this.fps === rate,
            available: this.available && this.maxFps >= rate, onSelect: () => this.onFps(rate) })
        }, (rate: number) => String(rate))
      }.width('100%')
      Text('画质').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
      Row({ space: 5 }) {
        this.qualityChoice('自动', 5, '动态', 'qualityAuto')
        this.qualityChoice('高清', 2, '2 Mbps', 'quality2M')
        this.qualityChoice('超清', 3, '8 Mbps', 'quality8M')
        this.qualityChoice('高码率', 4, '20 Mbps', 'quality20M')
      }.width('100%')
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text('自定义码率').fontSize(UiFont.bodySm).fontColor(this.quality === 6 ? UiColor.onPrimary : UiColor.text).layoutWeight(1)
          Text(this.quality === 6 ? this.bitrateMbps + ' Mbps' : '').fontSize(UiFont.caption)
            .fontColor(UiColor.onPrimary).width('40%').textAlign(TextAlign.End)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(UiFont.bodySm).accessibilityLevel('no')
            .fontColor([this.quality === 6 ? UiColor.onPrimary : UiColor.secondary])
        }.width('100%')
      }.id('openCustomBitrate').width('100%').height('auto').constraintSize({ minHeight: 46 })
        .padding(12).borderRadius(UiSpace.chipRadius).backgroundColor(this.quality === 6 ? UiColor.primary : UiColor.neutralSoft)
        .accessibilityText(this.quality === 6 ? '自定义码率，' + this.bitrateMbps + ' Mbps' : '自定义码率')
        .accessibilitySelected(this.quality === 6).enabled(this.available).onClick(this.onCustom)
    }.width('100%')
  }
}

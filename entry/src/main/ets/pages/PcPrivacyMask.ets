import { UiColor, UiFont, UiSpace } from './UiFoundation';

@Entry
@Component
struct PcPrivacyMask {
  @StorageLink('uuPrivacyImage') imageUrl: string = '';
  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.imageUrl.length > 0) {
        Image(this.imageUrl).width('100%').height('100%').objectFit(ImageFit.Contain)
          .alt('').draggable(false).accessibilityLevel('no')
      }
      Text('Ctrl + Alt + Shift + Esc 退出隐私屏保')
        .fontSize(UiFont.body).fontColor(UiColor.onMedia).backgroundColor(UiColor.mediaScrim)
        .padding(8).borderRadius(UiSpace.chipRadius).margin({ bottom: 48 })
    }.width('100%').height('100%').backgroundColor(UiColor.privacyBackground)
  }
}

@Entry
@Component
struct PcPrivacyMask {
  @StorageLink('uuPrivacyImage') imageUrl: string = '';
  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.imageUrl.length > 0) {
        Image(this.imageUrl).width('100%').height('100%').objectFit(ImageFit.Contain)
          .alt('').draggable(false)
      }
      Text('Ctrl + Alt + Shift + Esc 退出隐私屏保')
        .fontSize(16).fontColor('#EEEEEE').backgroundColor('#B3000000')
        .padding(8).borderRadius(6).margin({ bottom: 48 })
    }.width('100%').height('100%').backgroundColor(Color.Black)
  }
}

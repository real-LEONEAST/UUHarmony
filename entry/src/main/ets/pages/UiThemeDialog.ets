import { UIContext } from '@kit.ArkUI';
import { UiColor, UiFont, UiPalette, UiSpace, uiPalette } from './UiFoundation';

export interface UiDialogButton {
  value: string;
  tone: 'primary' | 'danger' | 'cancel';
  enabled?: boolean;
  action: () => void;
}

export interface UiDialogOptions {
  title: string;
  message: string;
  cancel?: () => void;
  buttons: UiDialogButton[];
}

function buttonInk(button: UiDialogButton, colors: UiPalette): ResourceColor {
  if (button.tone === 'danger') { return colors.error; }
  return button.tone === 'cancel' ? colors.text : colors.onPrimary;
}

function buttonFill(button: UiDialogButton, colors: UiPalette): ResourceColor {
  if (button.tone === 'danger') { return colors.errorSoft; }
  return button.tone === 'cancel' ? colors.neutralSoft : colors.primary;
}

// Keep native focus, dismissal and callback ordering for page confirmations.
export function showUiThemeDialog(context: UIContext, options: UiDialogOptions): void {
  const colors = uiPalette();
  const buttons: AlertDialogButtonOptions[] = options.buttons.map((button: UiDialogButton): AlertDialogButtonOptions => ({
    value: button.value,
    action: button.action,
    enabled: button.enabled !== false,
    defaultFocus: button.tone === 'cancel',
    fontColor: buttonInk(button, colors),
    backgroundColor: buttonFill(button, colors)
  }));
  context.showAlertDialog({
    title: options.title, message: options.message, cancel: options.cancel, buttons: buttons,
    backgroundBlurStyle: BlurStyle.NONE, backgroundColor: UiColor.surface, cornerRadius: UiSpace.sheetRadius
  });
}

// Session-bound dialogs can also be dismissed explicitly when the owner changes.
@CustomDialog
export struct UiThemeDialog {
  controller?: CustomDialogController;
  remote: boolean = false;
  options: UiDialogOptions = { title: '', message: '', buttons: [] };
  private handled: boolean = false;
  private colors(): UiPalette { return uiPalette(this.remote); }
  private choose(button: UiDialogButton): void {
    if (this.handled || button.enabled === false) { return; }
    this.handled = true;
    this.controller?.close();
    button.action();
  }
  build() {
    Scroll() {
      Column({ space: UiSpace.gap }) {
        Text(this.options.title).fontSize(UiFont.titleSm).fontWeight(FontWeight.Bold).fontColor(this.colors().text).width('100%')
        Text(this.options.message).fontSize(UiFont.body).fontColor(this.colors().secondary).width('100%')
        ForEach(this.options.buttons, (button: UiDialogButton) => {
          Button(button.value, { type: ButtonType.Normal }).fontSize(UiFont.action)
            .fontColor(buttonInk(button, this.colors())).backgroundColor(buttonFill(button, this.colors()))
            .width('100%').height('auto').constraintSize({ minHeight: 48 }).padding(12).borderRadius(UiSpace.buttonRadius)
            .enabled(button.enabled !== false).defaultFocus(button.tone === 'cancel')
            .accessibilityText(button.value).onClick(() => this.choose(button))
        }, (button: UiDialogButton) => button.value)
      }.padding(UiSpace.page).width('100%')
    }.width('90%').constraintSize({ maxWidth: 480, maxHeight: '90%' }).scrollBar(BarState.Off)
      .borderRadius(UiSpace.sheetRadius).clip(true).backgroundColor(this.colors().surface)
  }
}

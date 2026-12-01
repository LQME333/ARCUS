@Component
export struct ChatButton {
  @Prop diameter: number = 44;
  @Prop iconSize: number = 20;
  @Prop buttonFill: Resource = $r('app.color.card_background');
  @Prop unread: boolean = false;
  open: () => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.arcus_chat_message')).width(this.iconSize).height(this.iconSize)
          .fillColor($r('app.color.accent')).accessibilityLevel('no')
      }
      .width(this.diameter).height(this.diameter).backgroundColor(this.buttonFill)
      .accessibilityText(this.unread ? $r('app.string.chat_open_unread') : $r('app.string.chat_open'))
      .onClick(this.open)
      if (this.unread) {
        Circle({ width: 8, height: 8 }).fill('#1ABD6B').stroke('#FFFFFF').strokeWidth(1)
          .margin({ left: 1, top: 1 }).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      }
    }
    .width(this.diameter).height(this.diameter)
  }

}

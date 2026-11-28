@Component
export struct AutoMarqueeText {
  @Prop text: string = '';
  @Prop fontSize: number = 15;
  @Prop fontColor: ResourceColor = Color.Black;
  @Prop fontWeight: FontWeight = FontWeight.Regular;
  @Prop secondaryText: string = '';
  @Prop secondaryFontSize: number = 11;
  @Prop secondaryFontColor: ResourceColor = Color.Black;
  @Prop secondaryFontWeight: FontWeight = FontWeight.Regular;
  @Prop secondaryGapVp: number = 6;
  @Prop marqueeEnabled: boolean = true;

  @Builder
  private buildTitle() {
    if (this.secondaryText.length > 0) {
      Text() {
        Span(this.text)
          .fontSize(this.fontSize)
          .fontWeight(this.fontWeight)
          .fontColor(this.fontColor)
        Span(' ')
          .fontSize(this.fontSize)
          .letterSpacing(this.secondaryGapVp)
        Span(this.secondaryText)
          .fontSize(this.secondaryFontSize)
          .fontWeight(this.secondaryFontWeight)
          .fontColor(this.secondaryFontColor)
      }
      .width('100%')
      .maxLines(1)
      .textOverflow({ overflow: this.marqueeEnabled ? TextOverflow.MARQUEE : TextOverflow.Ellipsis })
      .marqueeOptions({ start: this.marqueeEnabled, fadeout: true })
      .textAlign(TextAlign.Start)
      .clip(true)
    } else {
      Text(this.text)
        .fontSize(this.fontSize)
        .fontWeight(this.fontWeight)
        .fontColor(this.fontColor)
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: this.marqueeEnabled ? TextOverflow.MARQUEE : TextOverflow.Ellipsis })
        .marqueeOptions({ start: this.marqueeEnabled, fadeout: true })
        .textAlign(TextAlign.Start)
        .clip(true)
    }
  }

  build() {
    Column() {
      this.buildTitle()
    }
    .width('100%')
    .height('100%')
    .clip(true)
  }
}

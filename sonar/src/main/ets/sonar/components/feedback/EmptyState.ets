import { UiTokens } from '../../ui/tokens/UiTokens';
import { AppButton } from '../buttons/AppButton';

@Component
export struct EmptyState {
  @Prop icon: string = '🎵';
  @Prop title: string = '暂无数据';
  @Prop subtitle: string = '';
  @Prop contentPaddingTop: number = 0;
  @Prop actionText: string = '';
  onAction: () => void = () => {};

  build() {
    Column() {
      if (this.icon.length > 0) {
        Text(this.icon)
          .fontSize(64)
          .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
      }
      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
        .margin({ top: this.icon.length > 0 ? 16 : 0 })
      if (this.subtitle.length > 0) {
        Text(this.subtitle)
          .fontSize(13)
          .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
          .textAlign(TextAlign.Center)
          .margin({ top: 8 })
      }
      if (this.actionText.length > 0) {
        AppButton({
          text: this.actionText,
          variant: 'secondary',
          buttonSize: 'content',
          onPressed: this.onAction
        })
          .margin({ top: UiTokens.SECTION_GAP })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ top: this.contentPaddingTop })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }
}

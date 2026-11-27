import { UiTokens } from '../../ui/tokens/UiTokens';
import { PrimaryButton } from '../buttons/PrimaryButton';

@Component
export struct ListPaginationFooter {
  @Prop failed: boolean = false;
  onRetry: () => void = () => {};

  build() {
    Row() {
      if (this.failed) {
        Column() {
          PrimaryButton({ text: '加载失败，点击重试', onPressed: (): void => this.onRetry() })
        }
        .width(180)
      } else {
        LoadingProgress()
          .width(22)
          .height(22)
          .color(UiTokens.COLOR_TEXT_SECONDARY)
        Text('加载中…')
          .fontSize(13)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          .margin({ left: 8 })
      }
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: 8, bottom: 8 })
  }
}

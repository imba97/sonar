import { UiTokens } from '../../ui/tokens/UiTokens';
import { LoadMoreAction } from '../../viewmodel/ResultPager';
import { AppButton } from '../buttons/AppButton';

@Component
export struct ListPaginationFooter {
  @Prop action: LoadMoreAction = 'none';
  onAction: () => void = () => {};

  build() {
    Row() {
      if (this.action !== 'none') {
        Column() {
          AppButton({
            text: this.action === 'retry' ? '加载失败，点击重试' : '继续加载',
            fullWidth: true,
            variant: 'text',
            buttonSize: 'content',
            onPressed: this.onAction
          })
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

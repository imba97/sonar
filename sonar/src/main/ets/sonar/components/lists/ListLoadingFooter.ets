import { UiTokens } from '../../ui/tokens/UiTokens';

@Component
export struct ListLoadingFooter {
  build() {
    Row() {
      LoadingProgress()
        .width(22)
        .height(22)
        .color(UiTokens.COLOR_TEXT_SECONDARY)
      Text('加载中…')
        .fontSize(13)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
        .margin({ left: 8 })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: 8, bottom: 8 })
  }
}

import { UiTokens } from '../../ui/tokens/UiTokens';
import { GlassSurfaceHelper } from '../../ui/material/GlassSurfaceHelper';

@Component
export struct GlassSearchBar {
  @Prop keyword: string = '';
  @Prop placeholder: string = '搜索';
  onKeywordChange: (value: string) => void = (_value: string) => {};
  onSubmit: (value: string) => void = (_value: string) => {};

  build() {
    Search({ value: this.keyword, placeholder: this.placeholder })
      .width('100%')
      .height(UiTokens.LIBRARY_SEARCH_HEIGHT)
      .borderRadius(UiTokens.LIBRARY_SEARCH_HEIGHT / 2)
      .backgroundBlurStyle(GlassSurfaceHelper.BLUR_STYLE, GlassSurfaceHelper.BLUR_OPTIONS)
      .backgroundColor(UiTokens.COLOR_GLASS_BAR_BG)
      .border({ width: 1, color: UiTokens.COLOR_GLASS_BAR_BORDER })
      .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
      .placeholderColor(UiTokens.COLOR_TEXT_SECONDARY)
      .caretStyle({ color: UiTokens.COLOR_PRIMARY })
      .searchButton('搜索', { fontColor: UiTokens.COLOR_PRIMARY, fontSize: 14, autoDisable: true })
      .cancelButton({ style: CancelButtonStyle.INPUT })
      .enterKeyType(EnterKeyType.Search)
      .onChange((value: string, previewText?: PreviewText): void => {
        if (!previewText?.value) {
          this.onKeywordChange(value);
        }
      })
      .onSubmit((value: string): void => this.onSubmit(value))
  }
}

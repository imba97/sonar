import { FrameCallback } from '@kit.ArkUI';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { GlassSurfaceHelper } from '../../ui/material/GlassSurfaceHelper';

class SearchFocusRequest extends FrameCallback {
  private readonly request: () => void;

  constructor(request: () => void) {
    super();
    this.request = request;
  }

  onFrame(_frameTimeNanos: number): void {
    this.request();
  }
}

@Component
export struct GlassSearchBar {
  @Prop keyword: string = '';
  @Prop placeholder: string = '搜索';
  @Prop focusKey: string = '';
  onKeywordChange: (value: string) => void = (_value: string) => {};
  onSubmit: (value: string) => void = (_value: string) => {};
  private readonly controller: SearchController = new SearchController();
  private appeared: boolean = false;

  private onSearchAppear(): void {
    this.appeared = true;
    if (this.focusKey.length === 0) {
      return;
    }
    const context = this.getUIContext();
    context.postFrameCallback(new SearchFocusRequest((): void => {
      if (this.appeared) {
        try {
          context.getFocusController().requestFocus(this.focusKey);
        } catch (_err) {
          // The input can still be focused by tapping it if the page is transitioning.
        }
      }
    }));
  }

  build() {
    Search({ value: this.keyword, placeholder: this.placeholder, controller: this.controller })
      .id(this.focusKey)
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
      .enableKeyboardOnFocus(true)
      .onAppear((): void => this.onSearchAppear())
      .onDisAppear((): void => { this.appeared = false; })
      .onChange((value: string, previewText?: PreviewText): void => {
        if (!previewText?.value) {
          this.onKeywordChange(value);
        }
      })
      .onSubmit((value: string): void => {
        this.controller.stopEditing();
        this.onSubmit(value);
      })
  }
}

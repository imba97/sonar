import { UiTokens } from '../../ui/tokens/UiTokens';
import { AppButton } from '../buttons/AppButton';

export type BrowseSearchScope = 'songs' | 'albums';

@Component
export struct GlassSearchBar {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @Prop scope: BrowseSearchScope = 'songs';

  build() {
    Row({ space: 8 }) {
      Text(this.scope === 'albums' ? '专辑' : '音乐')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
      Blank()
      AppButton({
        text: this.scope === 'albums' ? '搜索专辑' : '搜索歌曲',
        variant: 'text',
        buttonSize: 'tool',
        symbolIcon: $r('sys.symbol.magnifyingglass'),
        controlId: 'browse-search-open',
        onPressed: (): void => this.appPathStack.pushPathByName('SearchPage', this.scope)
      })
    }
    .width('100%')
    .height(UiTokens.LIBRARY_SEARCH_HEIGHT)
  }
}

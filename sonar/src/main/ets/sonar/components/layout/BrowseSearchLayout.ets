import { ImmersivePageOffsets } from '../../ui/layout/ImmersivePageOffsets';
import { SonarPageRole, SonarScrollMode } from '../../ui/layout/SonarPageLayoutOptions';
import { INLINE_SEARCH_TAB_KEY, NO_INLINE_SEARCH_TAB } from '../../ui/layout/TabScrollerBridge';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { AppButton } from '../buttons/AppButton';
import { GlassSearchBar } from '../forms/GlassSearchBar';
import { SonarPageLayout } from './SonarPageLayout';

@Builder
function emptyBrowseContent() {
}

@Component
export struct BrowseSearchLayout {
  @Prop title: string = '';
  @Prop placeholder: string = '搜索';
  @Prop rootTab: number = 0;
  @Prop showsSearch: boolean = true;
  @StorageProp('topRectHeight') private topInset: number = 0;
  @StorageLink(INLINE_SEARCH_TAB_KEY) @Watch('onSearchTabChange') private searchTab: number = NO_INLINE_SEARCH_TAB;
  @State private draft: string = '';
  @BuilderParam browseContent: () => void = emptyBrowseContent;
  @BuilderParam searchContent: () => void = emptyBrowseContent;
  @BuilderParam searchControls: () => void = emptyBrowseContent;
  onKeywordChange: (keyword: string) => void = (_keyword: string) => {};
  onCloseSearch: () => void = () => {};

  private isOpen(): boolean {
    return this.showsSearch && this.searchTab === this.rootTab;
  }

  private onSearchTabChange(): void {
    if (this.showsSearch && !this.isOpen()) {
      this.draft = '';
      this.onCloseSearch();
    }
  }

  aboutToDisappear(): void {
    if (this.isOpen()) {
      this.searchTab = NO_INLINE_SEARCH_TAB;
    }
  }

  private updateDraft(value: string): void {
    this.draft = value;
    this.onKeywordChange(value.trim());
  }

  @Builder
  private buildHeader() {
    Column({ space: UiTokens.CONTENT_TOP_GAP }) {
      Row() {
        Text(this.title)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
        if (this.showsSearch) {
          AppButton({
            text: this.isOpen() ? '收起' : '搜索',
            variant: 'text',
            buttonSize: 'tool',
            symbolIcon: this.isOpen() ? $r('sys.symbol.chevron_up') : $r('sys.symbol.magnifyingglass'),
            controlId: `browse-search-toggle-${this.rootTab}`,
            accessibilityLabel: this.isOpen() ? '收起搜索' : '搜索列表',
            onPressed: (): void => { this.searchTab = this.isOpen() ? NO_INLINE_SEARCH_TAB : this.rootTab; }
          })
        }
      }
      .width('100%')
      .constraintSize({ minHeight: UiTokens.BUTTON_TOUCH_SIZE })
      .justifyContent(FlexAlign.SpaceBetween)
      if (this.isOpen()) {
        GlassSearchBar({
          keyword: this.draft,
          placeholder: this.placeholder,
          focusKey: `browse-search-field-${this.rootTab}`,
          onKeywordChange: (value: string): void => this.updateDraft(value)
        })
        this.searchControls()
      }
    }
    .width('100%')
    .padding({
      left: UiTokens.PAGE_HORIZONTAL_PADDING,
      right: UiTokens.PAGE_HORIZONTAL_PADDING,
      top: ImmersivePageOffsets.contentTopPadding(SonarPageRole.TAB_ROOT, this.topInset),
      bottom: UiTokens.CONTENT_TOP_GAP
    })
  }

  @LocalBuilder
  buildBody() {
    Column() {
      this.buildHeader()
      Stack() {
        // Keep the browsing list mounted so its scroller and loaded rows survive search.
        Column() {
          this.browseContent()
        }
        .width('100%')
        .height('100%')
        .visibility(this.isOpen() ? Visibility.Hidden : Visibility.Visible)

        if (this.isOpen()) {
          this.searchContent()
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    SonarPageLayout({
      options: { role: SonarPageRole.TAB_ROOT, scrollMode: SonarScrollMode.CUSTOM_BODY, barToneTabIndex: this.rootTab },
      content: this.buildBody
    })
  }
}

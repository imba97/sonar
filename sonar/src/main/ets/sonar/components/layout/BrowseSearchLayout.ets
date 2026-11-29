import { ImmersivePageOffsets } from '../../ui/layout/ImmersivePageOffsets';
import { SonarPageRole, SonarScrollMode } from '../../ui/layout/SonarPageLayoutOptions';
import { INLINE_SEARCH_TAB_KEY, NO_INLINE_SEARCH_TAB } from '../../ui/layout/TabScrollerBridge';
import { UiTokens } from '../../ui/tokens/UiTokens';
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
  @Prop submittedKeyword: string = '';
  @Prop searchFailed: boolean = false;
  @StorageProp('topRectHeight') private topInset: number = 0;
  @StorageLink(INLINE_SEARCH_TAB_KEY) @Watch('onSearchTabChange') private searchTab: number = NO_INLINE_SEARCH_TAB;
  @State private draft: string = '';
  @BuilderParam browseContent: () => void = emptyBrowseContent;
  @BuilderParam searchContent: () => void = emptyBrowseContent;
  onSubmit: (keyword: string) => void = (_keyword: string) => {};
  onClearSearch: () => void = () => {};

  private isOpen(): boolean {
    return this.searchTab === this.rootTab;
  }

  private onSearchTabChange(): void {
    if (!this.isOpen()) {
      this.draft = '';
      this.onClearSearch();
    }
  }

  aboutToDisappear(): void {
    if (this.isOpen()) {
      this.searchTab = NO_INLINE_SEARCH_TAB;
    }
  }

  private updateDraft(value: string): void {
    this.draft = value;
    if (value.length === 0 && this.submittedKeyword.length > 0) {
      this.onClearSearch();
    }
  }

  private submitDraft(value: string): void {
    const keyword: string = value.trim();
    this.updateDraft(keyword);
    if (keyword.length > 0 && (keyword !== this.submittedKeyword || this.searchFailed)) {
      this.onSubmit(keyword);
    }
  }

  @Builder
  private buildHeader() {
    Column({ space: UiTokens.CONTENT_TOP_GAP }) {
      Row() {
        Text(this.title)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Row({ space: 6 }) {
            SymbolGlyph(this.isOpen() ? $r('sys.symbol.chevron_up') : $r('sys.symbol.magnifyingglass'))
              .fontSize(16)
              .fontColor([$r('app.color.sonar_button_secondary_fg')])
            Text(this.isOpen() ? '收起' : '搜索')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.sonar_button_secondary_fg'))
          }
        }
        .constraintSize({ minWidth: 44, minHeight: 44 })
        .padding({ left: 12, right: 12 })
        .backgroundColor($r('app.color.sonar_button_secondary_bg'))
        .borderRadius(UiTokens.RADIUS_BUTTON)
        .id(`browse-search-toggle-${this.rootTab}`)
        .accessibilityText(this.isOpen() ? '收起搜索' : this.placeholder)
        .onClick((): void => { this.searchTab = this.isOpen() ? NO_INLINE_SEARCH_TAB : this.rootTab; })
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      if (this.isOpen()) {
        GlassSearchBar({
          keyword: this.draft,
          placeholder: this.placeholder,
          focusKey: `browse-search-field-${this.rootTab}`,
          onKeywordChange: (value: string): void => this.updateDraft(value),
          onSubmit: (value: string): void => this.submitDraft(value)
        })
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

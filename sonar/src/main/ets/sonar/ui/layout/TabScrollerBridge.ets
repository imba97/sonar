export const INLINE_SEARCH_TAB_KEY: string = 'inlineSearchTab';
export const NO_INLINE_SEARCH_TAB: number = -1;

/** Tab 根页 Scroller 注册表，供 HdsNavigation.bindToScrollable 绑定当前列表 */
@Observed
export class TabScrollerBridge {
  private static readonly DOUBLE_TAP_INTERVAL_MS: number = 350;

  private scrollers: Scroller[] = [new Scroller(), new Scroller(), new Scroller()];
  private readonly searchScrollers: Scroller[] = [new Scroller(), new Scroller()];
  activeTabIndex: number = 0;
  private lastTabBarTapIndex: number = -1;
  private lastTabBarTapAt: number = 0;

  scrollerForTab(tabIndex: number): Scroller {
    if (tabIndex >= 0 && tabIndex < this.scrollers.length) {
      return this.scrollers[tabIndex];
    }
    return this.scrollers[0];
  }

  searchScrollerForTab(tabIndex: number): Scroller {
    return this.searchScrollers[tabIndex] ?? this.scrollerForTab(tabIndex);
  }

  visibleScrollerForTab(tabIndex: number, searchTab: number): Scroller {
    return searchTab === tabIndex ? this.searchScrollerForTab(tabIndex) : this.scrollerForTab(tabIndex);
  }

  setActiveTab(tabIndex: number): void {
    if (tabIndex >= 0 && tabIndex < this.scrollers.length) {
      this.activeTabIndex = tabIndex;
    }
  }

  activeScroller(): Scroller {
    return this.scrollers[this.activeTabIndex];
  }

  /** 音乐(0) / 专辑(1) Tab 已选中时双击 TabBar 图标回到列表顶部 */
  handleTabBarClick(clickedIndex: number, currentIndex: number): void {
    if (!TabScrollerBridge.supportsScrollToTop(clickedIndex)) {
      return;
    }
    if (clickedIndex !== currentIndex) {
      this.lastTabBarTapIndex = clickedIndex;
      this.lastTabBarTapAt = Date.now();
      return;
    }
    const now: number = Date.now();
    if (this.lastTabBarTapIndex === clickedIndex &&
      now - this.lastTabBarTapAt <= TabScrollerBridge.DOUBLE_TAP_INTERVAL_MS) {
      this.scrollTabToTop(clickedIndex);
      this.lastTabBarTapIndex = -1;
      this.lastTabBarTapAt = 0;
      return;
    }
    this.lastTabBarTapIndex = clickedIndex;
    this.lastTabBarTapAt = now;
  }

  scrollTabToTop(tabIndex: number): void {
    if (!TabScrollerBridge.supportsScrollToTop(tabIndex)) {
      return;
    }
    const searchTab: number = AppStorage.get<number>(INLINE_SEARCH_TAB_KEY) ?? NO_INLINE_SEARCH_TAB;
    const scroller: Scroller = this.visibleScrollerForTab(tabIndex, searchTab);
    scroller.scrollTo({
      xOffset: 0,
      yOffset: 0,
      animation: { duration: 280, curve: Curve.EaseOut }
    });
  }

  private static supportsScrollToTop(tabIndex: number): boolean {
    return tabIndex === 0 || tabIndex === 1;
  }
}

import {
  HdsBarStyle,
  HdsTabs,
  HdsTabsController,
  HdsTabsFloatingStyle,
  HdsTabsMiniBar
} from '@kit.UIDesignKit';
import {
  BAR_TONE_FOREGROUND_KEY,
  BarToneForegroundColors,
  DEFAULT_BAR_TONE
} from '../../ui/color/BarToneStore';
import { TabScrollerBridge } from '../../ui/layout/TabScrollerBridge';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { buildHdsFloatingBarStyle, hdsSideMargin, HDS_WIDE_LAYOUT_VP } from './HdsFloatingBarStyle';
import { MiniBarRow } from './MiniBarRow';
import { MINI_BAR_COMPACT_KEY } from './MiniBarStateKeys';
import { buildLibraryTabPage, buildMusicTabPage, buildProfileTabPage } from './RootTabPages';

// HDS includes label height in collapsed icon alignment, even with a transparent label.
const COLLAPSED_LABEL_SIZE: number = 0.1;

@Component
export struct HdsTabsShell {
  @Consume('tabScrollerBridge') tabScrollerBridge: TabScrollerBridge = new TabScrollerBridge();
  @StorageLink('rootTabIndex') rootTabIndex: number = 0;
  @StorageProp('bottomRectHeight') @Watch('refreshLayout') private bottomInset: number = 0;
  @StorageProp(BAR_TONE_FOREGROUND_KEY) private colors: BarToneForegroundColors = DEFAULT_BAR_TONE;
  @Prop @Watch('refreshLayout') containerWidth: number = 360;
  @State private collapsed: boolean = false;
  @State private floatingStyle: HdsTabsFloatingStyle | undefined = undefined;

  private readonly controller: HdsTabsController = new HdsTabsController();
  private lastSideMargin: number = -1;
  private lastBottomMargin: number = -1;
  private wide: boolean | undefined = undefined;

  aboutToAppear(): void {
    this.refreshLayout();
  }

  private refreshLayout(): void {
    const wide: boolean = this.containerWidth >= HDS_WIDE_LAYOUT_VP;
    if (wide !== this.wide) {
      this.wide = wide;
      this.updateMiniBarState(!wide);
    }
    const sideMargin: number = hdsSideMargin(this.containerWidth);
    const bottomMargin: number = UiTokens.FLOATING_TAB_BAR_BOTTOM_MARGIN + this.bottomInset;
    if (sideMargin !== this.lastSideMargin || bottomMargin !== this.lastBottomMargin) {
      this.lastSideMargin = sideMargin;
      this.lastBottomMargin = bottomMargin;
      const miniBar: HdsTabsMiniBar = {
        miniBarBuilder: () => {
          this.buildMiniBar();
        },
        onBarStyleChange: (miniBarStyle: HdsBarStyle, tabBarStyle: HdsBarStyle): void => {
          this.updateMiniBarState(miniBarStyle === HdsBarStyle.COLLAPSE);
          this.collapsed = tabBarStyle === HdsBarStyle.COLLAPSE;
        }
      };
      this.floatingStyle = buildHdsFloatingBarStyle(sideMargin, bottomMargin, miniBar);
    }
  }

  private updateMiniBarState(compact: boolean): void {
    if (AppStorage.get<boolean>(MINI_BAR_COMPACT_KEY) !== compact) {
      AppStorage.setOrCreate<boolean>(MINI_BAR_COMPACT_KEY, compact);
    }
  }

  private tabStyle(icon: Resource, label: string): BottomTabBarStyle {
    return new BottomTabBarStyle(icon, label)
      .labelStyle({
        selectedColor: this.collapsed ? Color.Transparent : this.colors.tabSelected,
        unselectedColor: this.collapsed ? Color.Transparent : this.colors.tabInactive,
        font: {
          size: this.collapsed ? COLLAPSED_LABEL_SIZE : 10,
          weight: this.collapsed ? FontWeight.Normal : FontWeight.Medium
        }
      })
      .iconStyle({
        selectedColor: this.colors.tabSelected,
        unselectedColor: this.colors.tabInactive
      });
  }

  @Builder
  private buildMiniBar() {
    MiniBarRow()
  }

  build() {
    HdsTabs({ controller: this.controller, index: this.rootTabIndex }) {
      TabContent() {
        buildMusicTabPage()
      }
      .tabBar(this.tabStyle($r('app.media.tab_library'), '音乐'))

      TabContent() {
        buildLibraryTabPage()
      }
      .tabBar(this.tabStyle($r('app.media.tab_album'), '专辑'))

      TabContent() {
        buildProfileTabPage()
      }
      .tabBar(this.tabStyle($r('app.media.tab_profile'), '我的'))
    }
    .barOverlap(true)
    .barPosition(BarPosition.End)
    .barMode(BarMode.Fixed)
    .scrollable(false)
    .animationDuration(0)
    .barFloatingStyle(this.floatingStyle)
    .onTabBarClick((index: number) => {
      this.tabScrollerBridge.handleTabBarClick(index, this.rootTabIndex);
    })
    .onChange((index: number) => {
      this.rootTabIndex = index;
    })
    .width('100%')
    .height('100%')
  }
}

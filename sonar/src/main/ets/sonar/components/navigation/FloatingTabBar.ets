import {
  buildLibraryTabPage,
  buildMusicTabPage,
  buildProfileTabPage
} from './RootTabPages';
import { BarToneSampler } from '../../ui/color/BarToneSampler';
import { HdsTabsShell } from './HdsTabsShell';
import { PlaylistSheetHost } from '../playlist/PlaylistSheetHost';
import { TabScrollerBridge } from '../../ui/layout/TabScrollerBridge';
import { resolveVpLength } from '../../ui/layout/UiLengths';
import deviceInfo from '@ohos.deviceInfo';

@Component
export struct FloatingTabBar {
  @Consume('tabScrollerBridge') tabScrollerBridge: TabScrollerBridge = new TabScrollerBridge();
  @StorageLink('rootTabIndex') @Watch('onTabChange') rootTabIndex: number = 0;
  @StorageProp('currentColorMode') @Watch('onTabChange') private colorMode: number = 0;
  @StorageProp('coverCacheRevision') @Watch('requestTone') private coverRevision: number = 0;
  @StorageProp('authPhase') @Watch('requestTone') private authPhase: string = 'booting';
  @State private containerWidth: number = 360;
  private samplerOwner: number = -1;
  private readonly hasHdsTabs: boolean = deviceInfo.distributionOSApiVersion >= 60100;

  aboutToAppear(): void {
    AppStorage.setOrCreate<boolean>('rootTabActive', this.hasHdsTabs);
    this.tabScrollerBridge.setActiveTab(this.rootTabIndex);
    this.samplerOwner = BarToneSampler.start(this.getUIContext(), this.rootTabIndex, this.hasHdsTabs);
  }

  aboutToDisappear(): void {
    if (BarToneSampler.stop(this.samplerOwner)) {
      AppStorage.setOrCreate<boolean>('rootTabActive', false);
    }
  }

  private onTabChange(): void {
    this.tabScrollerBridge.setActiveTab(this.rootTabIndex);
    BarToneSampler.selectTab(this.samplerOwner, this.rootTabIndex);
  }

  private requestTone(): void {
    BarToneSampler.request(this.rootTabIndex);
  }

  @Builder
  private buildFallbackTabs() {
    Tabs({ barPosition: BarPosition.End, index: this.rootTabIndex }) {
      TabContent() {
        buildMusicTabPage()
      }
      .tabBar($r('app.media.tab_library'))

      TabContent() {
        buildLibraryTabPage()
      }
      .tabBar($r('app.media.tab_album'))

      TabContent() {
        buildProfileTabPage()
      }
      .tabBar($r('app.media.tab_profile'))
    }
    .barOverlap(true)
    .scrollable(false)
    .animationDuration(0)
    .onTabBarClick((index: number) => {
      this.tabScrollerBridge.handleTabBarClick(index, this.rootTabIndex);
    })
    .onChange((index: number) => {
      this.rootTabIndex = index;
    })
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      if (this.hasHdsTabs) {
        HdsTabsShell({ containerWidth: this.containerWidth })
      } else {
        this.buildFallbackTabs()
      }
      PlaylistSheetHost()
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldValue, newValue) => {
      const widthVp: number = resolveVpLength(this.getUIContext(), newValue.width);
      if (widthVp > 0 && widthVp !== this.containerWidth) {
        this.containerWidth = widthVp;
      }
      this.requestTone();
    })
    .onVisibleAreaChange([0.0], (visible: boolean) => {
      BarToneSampler.setVisible(this.samplerOwner, visible);
    })
  }
}

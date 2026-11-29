import { AuthPhase } from '../auth/AuthSession';
import { LoadingState } from '../components/feedback/LoadingState';
import { BrowseSearchLayout } from '../components/layout/BrowseSearchLayout';
import { SonarPageLayout } from '../components/layout/SonarPageLayout';
import { LibraryAlbumList } from '../components/lists/LibraryAlbumList';
import { BarToneSampler } from '../ui/color/BarToneSampler';
import { SonarPageRole, SonarScrollMode } from '../ui/layout/SonarPageLayoutOptions';
import { TabScrollerBridge } from '../ui/layout/TabScrollerBridge';
import { LibraryViewModel } from '../viewmodel/LibraryViewModel';

@Component
export struct LibraryPage {
  @Consume('tabScrollerBridge') private tabScrollerBridge: TabScrollerBridge = new TabScrollerBridge();
  @StorageProp('authPhase') @Watch('onAuthSnapshotChanged') private authPhase: AuthPhase = 'booting';
  @State private model: LibraryViewModel = LibraryViewModel.getInstance();

  aboutToAppear(): void {
    this.onAuthSnapshotChanged();
  }

  private onAuthSnapshotChanged(): void {
    if (this.authPhase === 'authenticated') {
      this.requestToneAfter(this.model.ensureLoaded());
    } else {
      this.model.reset();
    }
  }

  private requestToneAfter(load: Promise<void>): void {
    void load.finally((): void => BarToneSampler.request(1));
  }

  @LocalBuilder
  buildBrowseContent() {
    LibraryAlbumList({ model: this.model, scroller: this.tabScrollerBridge.scrollerForTab(1) })
  }

  @LocalBuilder
  buildUnauthenticatedBody() {
    Column() {
      if (this.authPhase === 'booting') {
        LoadingState({ message: '正在恢复会话…' })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  build() {
    if (this.authPhase === 'authenticated') {
      BrowseSearchLayout({
        title: '专辑',
        rootTab: 1,
        showsSearch: false,
        browseContent: this.buildBrowseContent
      })
    } else {
      SonarPageLayout({
        options: { role: SonarPageRole.TAB_ROOT, barToneTabIndex: 1, scrollMode: SonarScrollMode.SCROLL },
        content: this.buildUnauthenticatedBody
      })
    }
  }
}

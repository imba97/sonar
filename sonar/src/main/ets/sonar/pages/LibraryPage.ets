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
  @State private model: LibraryViewModel = new LibraryViewModel();
  @State private searchModel: LibraryViewModel = new LibraryViewModel();

  aboutToAppear(): void {
    this.onAuthSnapshotChanged();
  }

  aboutToDisappear(): void {
    this.searchModel.reset();
  }

  private onAuthSnapshotChanged(): void {
    if (this.authPhase === 'authenticated') {
      this.requestToneAfter(this.model.ensureLoaded());
    } else {
      this.model.reset();
      this.searchModel.reset();
    }
  }

  private requestToneAfter(load: Promise<void>): void {
    void load.finally((): void => BarToneSampler.request(1));
  }

  private submitSearch(keyword: string): void {
    this.tabScrollerBridge.searchScrollerForTab(1).scrollToIndex(0, false);
    this.requestToneAfter(this.searchModel.searchAlbums(keyword));
  }

  @LocalBuilder
  buildBrowseContent() {
    LibraryAlbumList({ model: this.model, scroller: this.tabScrollerBridge.scrollerForTab(1) })
  }

  @LocalBuilder
  buildSearchContent() {
    LibraryAlbumList({
      model: this.searchModel,
      searching: true,
      scroller: this.tabScrollerBridge.searchScrollerForTab(1)
    })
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
        placeholder: '搜索专辑',
        rootTab: 1,
        submittedKeyword: this.searchModel.searchQuery,
        searchFailed: this.searchModel.errorMessage.length > 0,
        browseContent: this.buildBrowseContent,
        searchContent: this.buildSearchContent,
        onSubmit: (keyword: string): void => this.submitSearch(keyword),
        onClearSearch: (): void => this.searchModel.reset()
      })
    } else {
      SonarPageLayout({
        options: { role: SonarPageRole.TAB_ROOT, barToneTabIndex: 1, scrollMode: SonarScrollMode.SCROLL },
        content: this.buildUnauthenticatedBody
      })
    }
  }
}

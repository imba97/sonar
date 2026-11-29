import { LibraryViewModel } from '../../viewmodel/LibraryViewModel';
import { MusicViewModel } from '../../viewmodel/MusicViewModel';
import { LibraryAlbumList } from './LibraryAlbumList';
import { MusicTabList } from './MusicTabList';

export type MusicSearchScope = 'songs' | 'albums';

@Component
export struct MusicSearchResults {
  @ObjectLink music: MusicViewModel;
  @ObjectLink library: LibraryViewModel;
  @Link scope: MusicSearchScope;
  @Link keyword: string;
  scroller: Scroller = new Scroller();

  build() {
    if (this.scope === 'songs') {
      MusicTabList({ model: this.music, searching: true, filterKeyword: this.keyword, scroller: this.scroller })
    } else {
      LibraryAlbumList({
        model: this.library,
        searching: true,
        filterKeyword: this.keyword,
        toneTabIndex: 0,
        scroller: this.scroller
      })
    }
  }
}

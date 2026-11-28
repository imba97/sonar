import { PlaybackPhase } from '../../playback/PlaybackSnapshot';
import { PlaylistEntry, PlaylistSnapshot } from '../../playback/PlaylistSnapshot';
import { PlaylistSongRow } from './PlaylistSongRow';
import { ListDataSource } from '../../ui/layout/ListDataSource';

@Component
export struct PlaylistListView {
  @Prop @Watch('onPlaylistChanged') playlist: PlaylistSnapshot = PlaylistSnapshot.empty();
  @Prop activeIndex: number = -1;
  @Prop playbackPhase: PlaybackPhase = 'idle';
  scroller: ListScroller = new ListScroller();

  private readonly dataSource: ListDataSource<PlaylistEntry> = new ListDataSource<PlaylistEntry>();

  aboutToAppear(): void {
    this.syncDataSource();
  }

  private onPlaylistChanged(): void {
    this.syncDataSource();
  }

  private syncDataSource(): void {
    this.dataSource.updateWithSplice(this.playlist.entries,
      (left: PlaylistEntry, right: PlaylistEntry): boolean => left.id === right.id);
  }

  private positionOnAttach(): void {
    if (this.activeIndex >= 0) {
      this.scroller.scrollToIndex(this.activeIndex, false, ScrollAlign.START);
    }
  }

  build() {
    List({ scroller: this.scroller, space: 0, initialIndex: Math.max(0, this.activeIndex) }) {
      LazyForEach(this.dataSource, (entry: PlaylistEntry) => {
        PlaylistSongRow({
          song: entry.song,
          entryId: entry.id,
          highlighted: entry.id === this.playlist.entries[this.activeIndex]?.id,
          playbackPhase: this.playbackPhase,
          showArtist: true,
          isLast: entry.id === this.playlist.entries[this.playlist.entries.length - 1]?.id
        })
      }, (entry: PlaylistEntry) => String(entry.id))
    }
    .width('100%')
    .layoutWeight(1)
    .cachedCount(8)
    .maintainVisibleContentPosition(true)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onAttach((): void => this.positionOnAttach())
  }
}

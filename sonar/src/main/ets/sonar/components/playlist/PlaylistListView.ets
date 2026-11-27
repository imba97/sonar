import { PlaybackPhase } from '../../playback/PlaybackSnapshot';
import { PlaylistEntry, PlaylistSnapshot } from '../../playback/PlaylistSnapshot';
import { PlaylistSongRow } from './PlaylistSongRow';
import { PLAYLIST_SHEET_SCROLL_SEQ_KEY } from './PlaylistSheetController';
import { ListDataSource } from '../../ui/layout/ListDataSource';

@Component
export struct PlaylistListView {
  @Prop @Watch('onPlaylistChanged') playlist: PlaylistSnapshot = PlaylistSnapshot.empty();
  @Prop playingTrackId: string = '';
  @Prop playbackPhase: PlaybackPhase = 'idle';
  @StorageProp(PLAYLIST_SHEET_SCROLL_SEQ_KEY) @Watch('onScrollRequest') private scrollSeq: number = 0;

  private scroller: ListScroller = new ListScroller();
  private readonly dataSource: ListDataSource<PlaylistEntry> = new ListDataSource<PlaylistEntry>();
  private scrollTimer: number = -1;

  aboutToAppear(): void {
    this.syncDataSource();
    this.scrollToCurrent();
  }

  aboutToDisappear(): void {
    this.cancelScroll();
  }

  private onPlaylistChanged(): void {
    this.syncDataSource();
  }

  private onScrollRequest(): void {
    if (this.scrollSeq <= 0) {
      return;
    }
    this.scrollToCurrent();
  }

  private syncDataSource(): void {
    this.dataSource.update(this.playlist.entries);
  }

  private activeEntryId(): number {
    const current: PlaylistEntry | undefined = this.playlist.entries[this.playlist.currentIndex];
    return current !== undefined && current.song.id === this.playingTrackId ? current.id : -1;
  }

  private cancelScroll(): void {
    if (this.scrollTimer >= 0) {
      clearTimeout(this.scrollTimer);
      this.scrollTimer = -1;
    }
  }

  private scrollToCurrent(): void {
    this.cancelScroll();
    if (this.activeEntryId() < 0) {
      return;
    }
    this.scrollTimer = setTimeout((): void => {
      this.scrollTimer = -1;
      if (this.activeEntryId() >= 0) {
        this.scroller.scrollToIndex(this.playlist.currentIndex, true, ScrollAlign.CENTER);
      }
    }, 120);
  }

  build() {
    List({ scroller: this.scroller, space: 0 }) {
      LazyForEach(this.dataSource, (entry: PlaylistEntry) => {
        PlaylistSongRow({
          song: entry.song,
          entryId: entry.id,
          highlighted: entry.id === this.activeEntryId(),
          playbackPhase: this.playbackPhase,
          showArtist: true,
          isLast: entry.id === this.playlist.entries[this.playlist.entries.length - 1]?.id
        })
      }, (entry: PlaylistEntry) => String(entry.id))
    }
    .width('100%')
    .layoutWeight(1)
    .cachedCount(8)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}

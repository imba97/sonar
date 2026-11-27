import { AlbumDetailContainer, Song } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { ListDataSource } from '../ui/layout/ListDataSource';
import { ViewRequest, ViewRequestError, ViewRequestGate } from './ViewRequestGate';

@Observed
export class AlbumDetailViewModel {
  album: AlbumDetailContainer | null = null;
  songs: Song[] = [];
  readonly songRows: ListDataSource<Song> = new ListDataSource<Song>();
  isLoading: boolean = false;
  errorMessage: string = '';
  private readonly requests: ViewRequestGate = new ViewRequestGate();

  async load(albumId: string): Promise<void> {
    const request: ViewRequest = this.requests.begin();
    this.isLoading = true;
    this.clearResult();
    try {
      const resp = await SubsonicApi.getAlbum(albumId, request.token);
      if (this.requests.isCurrent(request)) {
        this.album = resp.album;
        this.songs = resp.album.song ?? [];
        this.songRows.update(this.songs);
      }
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        this.errorMessage = failure.message;
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoading = false;
      }
    }
  }

  reset(): void {
    this.cancelLoad();
    this.clearResult();
  }

  cancelLoad(): void {
    this.requests.cancel();
    this.isLoading = false;
  }

  private clearResult(): void {
    this.errorMessage = '';
    this.album = null;
    this.songs = [];
    this.songRows.update(this.songs);
  }
}

import { AlbumDetailContainer, Song } from '../api/SubsonicTypes';
import { CoverDisplayResolver } from '../cache/CoverDisplayResolver';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { ViewRequest, ViewRequestError, ViewRequestGate } from './ViewRequestGate';

@Observed
export class AlbumDetailViewModel {
  album: AlbumDetailContainer | null = null;
  songs: Song[] = [];
  isLoading: boolean = false;
  errorMessage: string = '';
  authExpired: boolean = false;
  private readonly requests: ViewRequestGate = new ViewRequestGate();

  async load(albumId: string): Promise<void> {
    const request: ViewRequest = this.requests.begin();
    this.isLoading = true;
    this.errorMessage = '';
    this.authExpired = false;
    this.album = null;
    this.songs = [];
    try {
      const resp = await SubsonicApi.getAlbum(albumId, request.token);
      if (this.requests.isCurrent(request)) {
        this.album = resp.album;
        this.songs = resp.album.song ?? [];
      }
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        this.authExpired = failure.expired;
        this.errorMessage = failure.message;
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoading = false;
      }
    }
  }

  cancelLoad(): void {
    this.requests.cancel();
    this.isLoading = false;
  }

  coverUrl(coverArt: string | undefined): string | undefined {
    if (coverArt === undefined || coverArt.length === 0) {
      return undefined;
    }
    return CoverDisplayResolver.resolve(coverArt, 480);
  }
}

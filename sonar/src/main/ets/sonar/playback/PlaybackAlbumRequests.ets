import { AlbumDetailContainer } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { CancelToken } from '../network/transport/CancelToken';
import { PlaylistAppendResult } from './PlaylistResults';

export class PlaybackAlbumRequests {
  private readonly lifetime: CancelToken;
  private readonly isCurrent: () => boolean;
  private pendingPlay: CancelToken | null = null;
  private appends: Promise<void> = Promise.resolve();

  constructor(lifetime: CancelToken, isCurrent: () => boolean) {
    this.lifetime = lifetime;
    this.isCurrent = isCurrent;
    this.lifetime.onCancel((): void => this.cancelPlay());
  }

  cancelPlay(): void {
    this.pendingPlay?.cancel();
    this.pendingPlay = null;
  }

  async play(id: string, prepare: (token: CancelToken) => Promise<void>,
    apply: (album: AlbumDetailContainer, token: CancelToken) => Promise<void>): Promise<void> {
    if (this.lifetime.isCancelled) {
      return;
    }
    this.cancelPlay();
    const token: CancelToken = new CancelToken();
    this.pendingPlay = token;
    try {
      await prepare(token);
      const album: AlbumDetailContainer | null = await this.load(id, token);
      if (album !== null) {
        await apply(album, token);
      }
    } finally {
      if (this.pendingPlay === token) {
        this.pendingPlay = null;
      }
    }
  }

  append(id: string, apply: (album: AlbumDetailContainer) => Promise<PlaylistAppendResult>): Promise<PlaylistAppendResult> {
    // Album appends keep their arrival order independently of the player's command queue.
    const task: Promise<PlaylistAppendResult> = this.appends.then(async (): Promise<PlaylistAppendResult> => {
      const album: AlbumDetailContainer | null = await this.load(id, this.lifetime);
      return album === null ? 'unavailable' : apply(album);
    });
    this.appends = task.then((): void => {}, (): void => {});
    return task;
  }

  private async load(id: string, token: CancelToken): Promise<AlbumDetailContainer | null> {
    if (this.isCurrent() && !token.isCancelled) {
      try {
        const response = await SubsonicApi.getAlbum(id, token);
        return this.isCurrent() && !token.isCancelled ? response.album : null;
      } catch (err) {
        if (this.isCurrent() && !token.isCancelled) {
          throw err as Error;
        }
      }
    }
    return null;
  }
}

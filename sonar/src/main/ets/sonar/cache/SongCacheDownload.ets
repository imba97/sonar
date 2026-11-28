import { SavedAuth } from '../auth/AuthStore';
import { CancelToken } from '../network/transport/CancelToken';
import { ManualDownload, ManualDownloadTransfer } from './ManualSongDownloads';
import { SongDownloadOutcome } from './SongCacheTypes';
import { SongCacheTransferControl, SongCacheWriter } from './SongCacheWriter';

export class SongCacheDownload implements ManualDownloadTransfer {
  readonly id: string;
  readonly token: CancelToken = new CancelToken();
  manual: ManualDownload | null;
  committing: boolean = false;
  private readonly control: SongCacheTransferControl;

  constructor(id: string, manual: ManualDownload | null, available: number) {
    this.id = id;
    this.manual = manual;
    this.control = new SongCacheTransferControl(available);
  }

  updateLimit(available: number): void {
    this.control.updateLimit(available);
  }

  fetch(auth: SavedAuth, path: string, canContinue: () => boolean): Promise<number | SongDownloadOutcome> {
    return SongCacheWriter.download(auth, this.id, path, this.token, this.control, canContinue);
  }
}

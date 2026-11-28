import { OfflineSongCatalog } from './MediaCacheSnapshot';

const SCAN_TTL_MS: number = 3000;

interface OfflineAudioScan {
  readonly catalog: OfflineSongCatalog;
  readonly revision: number;
  readonly paths: string[];
  readonly result: Promise<boolean[]>;
  expiresAt: number;
}

/** Share one recent scan for the same ordered paths in the current offline library. */
export class OfflineAudioChecks {
  private cached: OfflineAudioScan | null = null;
  private readonly scan: (paths: string[]) => Promise<boolean[]>;

  constructor(scan: (paths: string[]) => Promise<boolean[]>) {
    this.scan = scan;
  }

  check(catalog: OfflineSongCatalog, paths: string[]): Promise<boolean[]> {
    const revision: number = catalog.getOfflineRevision();
    const cached: OfflineAudioScan | null = this.cached;
    if (cached !== null && cached.catalog === catalog && cached.revision === revision &&
      cached.expiresAt > Date.now() && paths.length === cached.paths.length &&
      paths.every((path: string, index: number): boolean => path === cached.paths[index])) {
      return cached.result;
    }

    const scan: OfflineAudioScan = {
      catalog, revision, paths, result: this.scan(paths), expiresAt: Number.POSITIVE_INFINITY
    };
    this.cached = scan;
    void scan.result.then((): void => {
      scan.expiresAt = Date.now() + SCAN_TTL_MS;
    }, (): void => {
      if (this.cached === scan) {
        this.clear();
      }
    });
    return scan.result;
  }

  clear(): void {
    this.cached = null;
  }
}

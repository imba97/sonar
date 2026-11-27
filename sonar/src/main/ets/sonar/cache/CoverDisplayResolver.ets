import { CoverCache } from '../playback/CoverCache';

export class CoverDisplayResolver {
  static resolve(coverArt: string | undefined, displaySize: number): string | undefined {
    if (coverArt === undefined || coverArt.length === 0) {
      return undefined;
    }
    return CoverCache.resolveDisplayUrl(coverArt, displaySize);
  }

  static resolveWhenVisible(id: string, displaySize: number): string | undefined {
    if (id.length === 0) {
      return undefined;
    }
    const cached: string | undefined = CoverCache.resolveCachedUrl(id);
    if (cached !== undefined || CoverCache.maybeEnqueue(id)) {
      return cached;
    }
    return CoverCache.resolveRemoteUrl(id, displaySize);
  }
}

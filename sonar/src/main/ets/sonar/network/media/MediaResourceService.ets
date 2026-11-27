import { AuthContext } from '../auth/AuthContext';

export class MediaResourceService {
  static buildCoverDisplayUrl(coverArtId: string, size: number = 300): string {
    return AuthContext.buildMediaUrl('getCoverArt', ['id', coverArtId, 'size', String(size)]);
  }

  static buildStreamDisplayUrl(songId: string, maxBitRate: number = 0): string {
    const params: string[] = ['id', songId];
    if (maxBitRate > 0) {
      params.push('maxBitRate', String(maxBitRate));
    }
    return AuthContext.buildMediaUrl('stream', params);
  }
}

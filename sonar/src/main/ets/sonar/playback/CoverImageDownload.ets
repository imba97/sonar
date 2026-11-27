import { image } from '@kit.ImageKit';
import { EndpointType, SavedAuth } from '../auth/AuthStore';
import { AuthContext } from '../network/auth/AuthContext';
import { CancelToken } from '../network/transport/CancelToken';
import { HttpTransport } from '../network/transport/HttpTransport';

const COVER_REQUEST_SIZE: number = 480;

export function downloadCoverImage(id: string, auth: SavedAuth, token: CancelToken): Promise<ArrayBuffer> {
  return HttpTransport.requestBufferWithFallback({
    buildUrl: (endpoint: EndpointType): string =>
      AuthContext.buildMediaUrl('getCoverArt', ['id', id, 'size', String(COVER_REQUEST_SIZE)], auth, endpoint),
    profile: 'binarySmall',
    cancelToken: token
  });
}

export async function hasCoverImageSize(content: ArrayBuffer): Promise<boolean> {
  const source: image.ImageSource = image.createImageSource(content);
  try {
    const info: image.ImageInfo = await source.getImageInfo();
    return info.size.width > 0 && info.size.height > 0;
  } finally {
    await source.release();
  }
}

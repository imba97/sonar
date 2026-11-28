import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { EndpointType, SavedAuth } from '../auth/AuthStore';
import { AuthContext } from '../network/auth/AuthContext';
import { CancelToken } from '../network/transport/CancelToken';
import { HttpTransport } from '../network/transport/HttpTransport';

export const COVER_REQUEST_SIZE: number = 480;

export function downloadCoverImage(id: string, auth: SavedAuth, token: CancelToken,
  size: number = COVER_REQUEST_SIZE): Promise<ArrayBuffer> {
  return HttpTransport.requestBufferWithFallback({
    buildUrl: (endpoint: EndpointType): string =>
      AuthContext.buildMediaUrl('getCoverArt', ['id', id, 'size', String(size)], auth, endpoint),
    profile: 'binarySmall',
    cancelToken: token
  });
}

export async function readCoverMimeType(content: ArrayBuffer): Promise<string | null> {
  const source: image.ImageSource = image.createImageSource(content);
  try {
    const info: image.ImageInfo = await source.getImageInfo();
    return info.size.width > 0 && info.size.height > 0 ? info.mimeType : null;
  } finally {
    await source.release();
  }
}

export async function encodeCoverSource(content: ArrayBuffer, mimeType: string): Promise<string | undefined> {
  if (!mimeType.startsWith('image/') || mimeType === 'image/svg+xml') {
    return undefined;
  }
  const encoded: string = await new util.Base64Helper().encodeToString(new Uint8Array(content));
  return `data:${mimeType};base64,${encoded}`;
}

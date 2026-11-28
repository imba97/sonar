import { image } from '@kit.ImageKit';
import { Logger } from '../common/Logger';
import { CancelToken } from '../network/transport/CancelToken';

interface DecodeJob {
  input: string | ArrayBuffer;
  token: CancelToken;
  resolve: (pixelMap: image.PixelMap | null) => void;
}

const PIXEL_SIZE: number = 320;
const MAX_CONCURRENT: number = 2;

export class CoverDecodeScheduler {
  private static readonly jobs: DecodeJob[] = [];
  private static running: number = 0;

  static schedule(input: string | ArrayBuffer, token: CancelToken): Promise<image.PixelMap | null> {
    const promise: Promise<image.PixelMap | null> = new Promise((resolve) => {
      CoverDecodeScheduler.jobs.push({ input, token, resolve });
    });
    void CoverDecodeScheduler.pump();
    return promise;
  }

  private static async pump(): Promise<void> {
    while (CoverDecodeScheduler.running < MAX_CONCURRENT && CoverDecodeScheduler.jobs.length > 0) {
      const job: DecodeJob | undefined = CoverDecodeScheduler.jobs.shift();
      if (job === undefined) {
        return;
      }
      if (job.token.isCancelled) {
        job.resolve(null);
        continue;
      }
      CoverDecodeScheduler.running++;
      const pixel: image.PixelMap | null = await CoverDecodeScheduler.decode(job.input);
      CoverDecodeScheduler.running--;
      job.resolve(pixel);
    }
  }

  private static async decode(input: string | ArrayBuffer): Promise<image.PixelMap | null> {
    try {
      const source: image.ImageSource = typeof input === 'string' ?
        image.createImageSource(input) : image.createImageSource(input);
      try {
        return await source.createPixelMap({ desiredSize: { width: PIXEL_SIZE, height: PIXEL_SIZE } });
      } finally {
        try {
          await source.release();
        } catch (err) {
          Logger.warn('CoverDecodeScheduler', `release image source failed: ${(err as Error).message}`);
        }
      }
    } catch (err) {
      Logger.warn('CoverDecodeScheduler', `decode failed: ${(err as Error).message}`);
      return null;
    }
  }
}

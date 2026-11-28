import { image } from '@kit.ImageKit';
import { Logger } from '../common/Logger';

const MAX_MEMORY_ENTRIES: number = 32;

export class CoverPixelCache {
  private readonly pixels: Map<string, image.PixelMap> = new Map();

  get(id: string): image.PixelMap | null {
    const pixel: image.PixelMap | undefined = this.pixels.get(id);
    if (pixel === undefined) {
      return null;
    }
    this.pixels.delete(id);
    this.pixels.set(id, pixel);
    return pixel;
  }

  put(id: string, pixel: image.PixelMap): void {
    this.pixels.set(id, pixel);
    if (this.pixels.size > MAX_MEMORY_ENTRIES) {
      const oldest: IteratorResult<string> = this.pixels.keys().next();
      if (!oldest.done) {
        this.remove(oldest.value);
      }
    }
  }

  remove(id: string): void {
    const pixel: image.PixelMap | undefined = this.pixels.get(id);
    if (pixel !== undefined) {
      this.pixels.delete(id);
      void CoverPixelCache.release(pixel);
    }
  }

  async clear(): Promise<void> {
    const pixels: image.PixelMap[] = Array.from(this.pixels.values());
    this.pixels.clear();
    for (const pixel of pixels) {
      await CoverPixelCache.release(pixel);
    }
  }

  static async release(pixel: image.PixelMap): Promise<void> {
    try {
      await pixel.release();
    } catch (err) {
      Logger.warn('CoverCache', `release pixel map failed: ${(err as Error).message}`);
    }
  }
}

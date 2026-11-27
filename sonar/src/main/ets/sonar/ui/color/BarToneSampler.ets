import { image } from '@kit.ImageKit';
import { BarToneStore } from './BarToneStore';
import { ColorUtil } from './ColorUtil';

const MIN_INTERVAL_MS: number = 450;
const RENDER_DELAY_MS: number = 60;
const SNAPSHOT_SCALE: number = 0.25;
const BOTTOM_BAND_FRACTION: number = 0.14;

export class BarToneSampler {
  private static context: UIContext | null = null;
  private static owner: number = 0;
  private static epoch: number = 0;
  private static tabIndex: number = 0;
  private static enabled: boolean = false;
  private static visible: boolean = true;
  private static dirty: boolean = false;
  private static busy: boolean = false;
  private static timer: number = -1;
  private static lastStartedAt: number = 0;

  static start(context: UIContext, tabIndex: number, enabled: boolean): number {
    BarToneSampler.context = context;
    BarToneSampler.enabled = enabled;
    BarToneSampler.visible = true;
    const owner: number = ++BarToneSampler.owner;
    BarToneSampler.selectTab(owner, tabIndex);
    return owner;
  }

  static stop(owner: number): boolean {
    if (owner !== BarToneSampler.owner) {
      return false;
    }
    BarToneSampler.context = null;
    BarToneSampler.invalidate();
    return true;
  }

  static selectTab(owner: number, tabIndex: number): void {
    if (owner !== BarToneSampler.owner || BarToneSampler.context === null) {
      return;
    }
    BarToneSampler.tabIndex = tabIndex;
    BarToneSampler.invalidate();
    BarToneStore.resetBaseline();
    BarToneSampler.request(tabIndex);
  }

  static setVisible(owner: number, visible: boolean): void {
    if (owner !== BarToneSampler.owner || BarToneSampler.visible === visible) {
      return;
    }
    BarToneSampler.visible = visible;
    BarToneSampler.invalidate();
    if (visible) {
      BarToneSampler.request(BarToneSampler.tabIndex);
    }
  }

  static request(tabIndex: number): void {
    if (BarToneSampler.context !== null && BarToneSampler.enabled && BarToneSampler.visible &&
      tabIndex === BarToneSampler.tabIndex) {
      BarToneSampler.dirty = true;
      BarToneSampler.schedule();
    }
  }

  private static invalidate(): void {
    BarToneSampler.epoch++;
    BarToneSampler.dirty = false;
    if (BarToneSampler.timer >= 0) {
      clearTimeout(BarToneSampler.timer);
      BarToneSampler.timer = -1;
    }
  }

  private static schedule(): void {
    if (!BarToneSampler.dirty || BarToneSampler.busy || BarToneSampler.timer >= 0) {
      return;
    }
    const untilNext: number = MIN_INTERVAL_MS - (Date.now() - BarToneSampler.lastStartedAt);
    BarToneSampler.timer = setTimeout((): void => {
      BarToneSampler.timer = -1;
      void BarToneSampler.sample();
    }, Math.max(RENDER_DELAY_MS, untilNext));
  }

  private static async sample(): Promise<void> {
    const context: UIContext | null = BarToneSampler.context;
    if (context === null || !BarToneSampler.dirty || BarToneSampler.busy) {
      return;
    }
    const epoch: number = BarToneSampler.epoch;
    const id: string = `bar-tone-probe-${BarToneSampler.tabIndex}`;
    BarToneSampler.dirty = false;
    BarToneSampler.busy = true;
    BarToneSampler.lastStartedAt = Date.now();
    let pixels: image.PixelMap | null = null;
    try {
      const bounds = context.getComponentUtils().getRectangleById(id).size;
      const width: number = Math.floor(bounds.width);
      const height: number = Math.floor(bounds.height);
      if (width > 0 && height > 0) {
        pixels = await context.getComponentSnapshot().get(id, {
          scale: SNAPSHOT_SCALE,
          waitUntilRenderFinished: true,
          region: { left: 0, right: width, top: Math.floor(height * (1 - BOTTOM_BAND_FRACTION)), bottom: height }
        });
        if (epoch === BarToneSampler.epoch) {
          const hex: string = await ColorUtil.averageBottomBandFromPixelMap(pixels, 1);
          if (epoch === BarToneSampler.epoch) {
            BarToneStore.reportBottomSample(hex);
          }
        }
      }
    } catch (_err) {
      // The active tab may not have a rendered probe yet. Keep its current palette.
    } finally {
      await pixels?.release().catch((): void => {});
      BarToneSampler.busy = false;
      BarToneSampler.schedule();
    }
  }
}

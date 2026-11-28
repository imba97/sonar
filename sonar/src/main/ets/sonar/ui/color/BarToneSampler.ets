import { systemDateTime } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { BarToneStore } from './BarToneStore';
import { ColorUtil } from './ColorUtil';

const MIN_INTERVAL_MS: number = 450;
const RENDER_DELAY_MS: number = 60;
const SCROLL_SETTLE_MS: number = 120;
const SNAPSHOT_SCALE: number = 0.125;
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
  private static scrollSettlesAt: number = 0;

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
    if (BarToneSampler.accepts(tabIndex)) {
      BarToneSampler.markDirty();
    }
  }

  static requestAfterScroll(tabIndex: number): void {
    if (!BarToneSampler.accepts(tabIndex)) {
      return;
    }
    BarToneSampler.scrollSettlesAt = BarToneSampler.now() + SCROLL_SETTLE_MS;
    if (BarToneSampler.busy) {
      // A capture started before the movement cannot color the new viewport.
      BarToneSampler.epoch++;
    }
    BarToneSampler.markDirty();
  }

  private static accepts(tabIndex: number): boolean {
    return BarToneSampler.context !== null && BarToneSampler.enabled && BarToneSampler.visible &&
      tabIndex === BarToneSampler.tabIndex;
  }

  private static markDirty(): void {
    BarToneSampler.dirty = true;
    BarToneSampler.schedule();
  }

  private static invalidate(): void {
    BarToneSampler.epoch++;
    BarToneSampler.dirty = false;
    BarToneSampler.scrollSettlesAt = 0;
    if (BarToneSampler.timer >= 0) {
      clearTimeout(BarToneSampler.timer);
      BarToneSampler.timer = -1;
    }
  }

  private static schedule(): void {
    if (!BarToneSampler.dirty || BarToneSampler.busy || BarToneSampler.timer >= 0) {
      return;
    }
    const nextSampleAt: number = Math.max(BarToneSampler.lastStartedAt + MIN_INTERVAL_MS,
      BarToneSampler.scrollSettlesAt);
    BarToneSampler.timer = setTimeout((): void => {
      BarToneSampler.timer = -1;
      if (BarToneSampler.now() < BarToneSampler.scrollSettlesAt) {
        BarToneSampler.schedule();
      } else {
        void BarToneSampler.sample();
      }
    }, Math.max(RENDER_DELAY_MS, nextSampleAt - BarToneSampler.now()));
  }

  private static now(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE);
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
    BarToneSampler.lastStartedAt = BarToneSampler.now();
    let pixels: image.PixelMap | null = null;
    try {
      // Combining an offset region with scaling can produce transparent pixels.
      pixels = await context.getComponentSnapshot().get(id, {
        scale: SNAPSHOT_SCALE,
        waitUntilRenderFinished: true
      });
      if (epoch === BarToneSampler.epoch) {
        const hex: string = await ColorUtil.averageBottomBandFromPixelMap(pixels, BOTTOM_BAND_FRACTION);
        if (epoch === BarToneSampler.epoch) {
          BarToneStore.reportBottomSample(hex);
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

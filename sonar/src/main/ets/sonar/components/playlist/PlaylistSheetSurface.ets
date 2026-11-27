import { ComponentContent, UIContext } from '@kit.ArkUI';
import { Logger } from '../../common/Logger';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { PlaylistSheet } from './PlaylistSheet';

export const SHEET_MEDIUM_VP: number = 480;
export const SHEET_LARGE_VP: number = 720;
const DETENTS_VP: [number, number] = [SHEET_MEDIUM_VP, SHEET_LARGE_VP];

@Builder
function buildSheet() {
  PlaylistSheet()
}

/** Owns the native sheet and its content for one UIContext attachment. */
export class PlaylistSheetSurface {
  private readonly context: UIContext;
  private readonly content: ComponentContent<Object>;
  private closed: boolean = false;
  private visible: boolean = false;
  private bound: boolean = false;
  private closing: boolean = false;
  private height: number = 0;
  private generation: number = 0;
  private updates: Promise<void> = Promise.resolve();
  private pendingHeight: number | null = null;
  private layoutScheduled: boolean = false;

  constructor(context: UIContext) {
    this.context = context;
    this.content = new ComponentContent(context, wrapBuilder(buildSheet));
  }

  isOpen(): boolean {
    return this.visible;
  }

  isClosing(): boolean {
    return this.closing;
  }

  heightVp(): number {
    return this.pendingHeight ?? this.height;
  }

  open(height: number, onOpened: () => void): void {
    if (this.closed || this.visible) {
      return;
    }
    this.visible = true;
    this.height = height;
    const generation: number = ++this.generation;
    void this.enqueue(async (): Promise<void> => {
      if (this.closed || generation !== this.generation) {
        return;
      }
      try {
        await this.context.openBindSheet(this.content, this.options(height, generation));
        if (generation === this.generation) {
          this.bound = true;
          if (!this.closing && !this.closed) {
            onOpened();
          }
        }
      } catch (err) {
        this.didClose(generation);
        throw err as Error;
      }
    });
  }

  updateHeight(height: number): void {
    if (this.visible && !this.closing && !this.closed && Math.abs(height - this.heightVp()) >= 0.5) {
      this.pendingHeight = height;
      this.scheduleLayout();
    }
  }

  close(): void {
    if (!this.visible || this.closing || this.closed) {
      return;
    }
    this.closing = true;
    this.pendingHeight = null;
    const generation: number = this.generation;
    void this.enqueue(async (): Promise<void> => {
      if (generation === this.generation && this.visible) {
        if (!this.bound) {
          this.didClose(generation);
          return;
        }
        try {
          await this.context.closeBindSheet(this.content);
        } catch (err) {
          this.didClose(generation);
          throw err as Error;
        }
      }
    });
  }

  dispose(): void {
    this.close();
    this.closed = true;
    void this.enqueue(async (): Promise<void> => {
      this.content.dispose();
    });
  }

  private scheduleLayout(): void {
    if (this.pendingHeight === null || this.layoutScheduled || this.closed) {
      return;
    }
    this.layoutScheduled = true;
    void this.enqueue(async (): Promise<void> => {
      try {
        const height: number | null = this.pendingHeight;
        this.pendingHeight = null;
        if (height !== null && this.visible && !this.closing && !this.closed) {
          this.height = height;
          await this.context.updateBindSheet(this.content, { height, detents: DETENTS_VP }, true);
        }
      } finally {
        this.layoutScheduled = false;
        this.scheduleLayout();
      }
    });
  }

  private options(height: number, generation: number): SheetOptions {
    return {
      height,
      detents: DETENTS_VP,
      preferType: SheetType.BOTTOM,
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      dragBar: true,
      showClose: false,
      backgroundColor: UiTokens.COLOR_PAGE_BG,
      onHeightDidChange: (heightPx: number): void => {
        if (generation === this.generation && this.visible) {
          this.height = this.context.px2vp(heightPx);
        }
      },
      onDisappear: (): void => this.didClose(generation)
    };
  }

  private didClose(generation: number): void {
    if (generation === this.generation) {
      this.visible = false;
      this.bound = false;
      this.closing = false;
      this.pendingHeight = null;
      this.height = 0;
      this.generation++;
    }
  }

  private enqueue(work: () => Promise<void>): Promise<void> {
    this.updates = this.updates.then(work).catch((err: Error): void => {
      Logger.warn('PlaylistSheetSurface', `sheet operation failed: ${err.message}`);
    });
    return this.updates;
  }
}

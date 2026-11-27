import { UIContext } from '@kit.ArkUI';
import { PlaylistSheetSurface, SHEET_LARGE_VP, SHEET_MEDIUM_VP } from './PlaylistSheetSurface';

export const PLAYLIST_SHEET_SCROLL_SEQ_KEY: string = 'playlistSheetScrollSeq';

const CLOSE_THRESHOLD_VP: number = 120;
const MIN_DRAG_OPEN_VP: number = 12;
const SNAP_VELOCITY_VP: number = 500;

export class PlaylistSheetController {
  private static readonly instance: PlaylistSheetController = new PlaylistSheetController();
  private surface: PlaylistSheetSurface | null = null;
  private owner: number = 0;
  private dragAnchor: number = 0;

  static getInstance(): PlaylistSheetController {
    return PlaylistSheetController.instance;
  }

  attach(context: UIContext): number {
    this.surface?.dispose();
    this.surface = new PlaylistSheetSurface(context);
    return ++this.owner;
  }

  detach(owner: number): void {
    if (this.owner === owner) {
      this.surface?.dispose();
      this.surface = null;
    }
  }

  isSheetOpen(): boolean {
    return this.surface?.isOpen() ?? false;
  }

  beginDrag(): void {
    this.dragAnchor = this.surface?.heightVp() ?? 0;
  }

  updateDragHeight(offsetY: number): void {
    const surface: PlaylistSheetSurface | null = this.surface;
    if (surface === null || surface.isClosing()) {
      return;
    }
    const height: number = this.clampHeight(this.dragAnchor - offsetY);
    if (surface.isOpen()) {
      surface.updateHeight(height);
    } else if (height >= MIN_DRAG_OPEN_VP) {
      surface.open(height, (): void => this.requestScrollToCurrent());
    }
  }

  endDrag(offsetY: number, velocityY: number): void {
    if (!this.isSheetOpen()) {
      return;
    }
    const height: number = this.clampHeight(this.dragAnchor - offsetY);
    if (height < CLOSE_THRESHOLD_VP) {
      this.close();
    } else {
      this.surface?.updateHeight(this.snapHeight(height, velocityY));
    }
  }

  openAtDetent(): void {
    const surface: PlaylistSheetSurface | null = this.surface;
    if (surface === null || surface.isClosing()) {
      return;
    }
    if (surface.isOpen()) {
      surface.updateHeight(SHEET_MEDIUM_VP);
      this.requestScrollToCurrent();
    } else {
      surface.open(SHEET_MEDIUM_VP, (): void => this.requestScrollToCurrent());
    }
  }

  close(): void {
    this.surface?.close();
  }

  private requestScrollToCurrent(): void {
    const sequence: number = AppStorage.get<number>(PLAYLIST_SHEET_SCROLL_SEQ_KEY) ?? 0;
    AppStorage.setOrCreate<number>(PLAYLIST_SHEET_SCROLL_SEQ_KEY, sequence + 1);
  }

  private clampHeight(height: number): number {
    return Math.max(0, Math.min(SHEET_LARGE_VP, height));
  }

  private snapHeight(height: number, velocityY: number): number {
    if (velocityY < -SNAP_VELOCITY_VP) {
      return SHEET_LARGE_VP;
    }
    if (velocityY > SNAP_VELOCITY_VP) {
      return SHEET_MEDIUM_VP;
    }
    return height >= (SHEET_MEDIUM_VP + SHEET_LARGE_VP) / 2 ? SHEET_LARGE_VP : SHEET_MEDIUM_VP;
  }
}

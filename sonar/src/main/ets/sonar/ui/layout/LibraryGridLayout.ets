import { UiTokens } from '../tokens/UiTokens';
import { resolveVpLength } from './UiLengths';

export class LibraryGridLayout {
  static resolveColumns(contentWidthVp: number): number {
    const safeWidthVp: number = Math.max(0, contentWidthVp);
    const columnsByWidth: number = Math.floor(
      (safeWidthVp + UiTokens.LIBRARY_GRID_GAP) /
      (UiTokens.LIBRARY_CARD_MIN_WIDTH + UiTokens.LIBRARY_GRID_GAP)
    );
    return Math.max(
      UiTokens.LIBRARY_GRID_MIN_COLUMNS,
      Math.min(UiTokens.LIBRARY_GRID_MAX_COLUMNS, columnsByWidth)
    );
  }

  static lanesGap(): number {
    return UiTokens.LIBRARY_GRID_GAP;
  }

  /** List.space 不作用于 ListItemGroup 内部项，行间距须由 ListItem margin 承担 */
  static mainAxisItemGap(): number {
    return UiTokens.LIBRARY_GRID_GAP;
  }

  static contentWidthFromListArea(context: UIContext, listWidth: Length): number {
    const widthVp: number = resolveVpLength(context, listWidth);
    return Math.max(0, widthVp - UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING * 2);
  }
}

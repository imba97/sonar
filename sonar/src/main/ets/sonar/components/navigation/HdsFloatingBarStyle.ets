import { HdsTabsFloatingStyle, HdsTabsMiniBar } from '@kit.UIDesignKit';
import { ImmersiveMaterialHelper } from '../../ui/material/ImmersiveMaterialHelper';
import { UiTokens } from '../../ui/tokens/UiTokens';

export const HDS_WIDE_LAYOUT_VP: number = 600;

export function hdsSideMargin(widthVp: number): number {
  if (widthVp >= 840) {
    return 32;
  }
  return widthVp >= HDS_WIDE_LAYOUT_VP ? 24 : 16;
}

export function buildHdsFloatingBarStyle(
  sideMargin: number, bottomMargin: number, miniBar: HdsTabsMiniBar
): HdsTabsFloatingStyle {
  return {
    barWidth: {
      smallWidth: UiTokens.FLOATING_TAB_BAR_EXPANDED_WIDTH_SMALL,
      mediumWidth: UiTokens.FLOATING_TAB_BAR_EXPANDED_WIDTH_MEDIUM,
      largeWidth: UiTokens.FLOATING_TAB_BAR_EXPANDED_WIDTH_LARGE
    },
    barBottomMargin: bottomMargin,
    barSideMargin: sideMargin,
    gradientMask: {
      maskColor: UiTokens.COLOR_OVERLAY_SCRIM,
      maskHeight: UiTokens.FLOATING_TAB_BAR_HEIGHT + UiTokens.FLOATING_TAB_GRADIENT_MASK_EXTRA
    },
    systemMaterialEffect: ImmersiveMaterialHelper.buildNavigationEffect(),
    miniBar
  };
}

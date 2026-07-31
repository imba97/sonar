import {
  HdsNavigationTitleBarOptions,
  ScrollEffectType,
  TitleBarStyleOptions
} from '@kit.UIDesignKit';
import { ImmersiveMaterialHelper } from './ImmersiveMaterialHelper';
import { TitleBarColorHelper, TitleBarSystemBarStyle } from './TitleBarColorHelper';
import { BarToneStore, BarToneForegroundColors } from '../color/BarToneStore';

/** 全站 HDS 标题栏：对齐官方 IMMERSIVE_GRADIENT_BLUR + systemMaterialEffect */
export class HdsPageTitleBar {
  static buildTitleBarStyle(): TitleBarStyleOptions {
    return {
      scrollEffectOpts: {
        scrollEffectType: ScrollEffectType.IMMERSIVE_GRADIENT_BLUR
      },
      systemMaterialEffect: ImmersiveMaterialHelper.buildTitleBarEffect()
    };
  }

  /** 状态栏前景色（静止态） */
  static buildSystemBarOriginalStyle(): TitleBarSystemBarStyle {
    return TitleBarColorHelper.buildSystemBarStyle();
  }

  /** 状态栏前景色（滚动模糊态） */
  static buildSystemBarScrollStyle(): TitleBarSystemBarStyle {
    return TitleBarColorHelper.buildSystemBarStyle();
  }

  /** 二级页状态栏前景色（静止态，固定深色以匹配浅色页面背景） */
  static buildSecondarySystemBarOriginalStyle(): TitleBarSystemBarStyle {
    return TitleBarColorHelper.buildSecondarySystemBarStyle();
  }

  /** 二级页状态栏前景色（滚动模糊态，固定深色） */
  static buildSecondarySystemBarScrollStyle(): TitleBarSystemBarStyle {
    return TitleBarColorHelper.buildSecondarySystemBarStyle();
  }

  /** Tab 根页：空标题栏（无返回、无标题） */
  static buildPrimary(): HdsNavigationTitleBarOptions {
    return {
      style: HdsPageTitleBar.buildTitleBarStyle()
    };
  }

  /**
   * 二级页：返回 + 标题（ignoreLayoutSafeArea 下须避让状态栏）。
   * 显式注入 originalStyle / scrollEffectStyle 的深色 contentStyle，
   * 强制 HDS 在白底渐变上使用黑色前景（不受系统 colorMode 与背景采样影响）。
   */
  static buildSecondary(mainTitle: string): HdsNavigationTitleBarOptions {
    return {
      avoidLayoutSafeArea: true,
      style: {
        scrollEffectOpts: {
          scrollEffectType: ScrollEffectType.IMMERSIVE_GRADIENT_BLUR
        },
        systemMaterialEffect: ImmersiveMaterialHelper.buildTitleBarEffect(),
        originalStyle: {
          contentStyle: {
            titleStyle: {
              mainTitleColor: '#000000'
            },
            backIconStyle: {
              backgroundColor: Color.Transparent,
              iconColor: '#000000'
            },
            menuStyle: {
              iconColor: '#000000'
            }
          }
        },
        scrollEffectStyle: {
          contentStyle: {
            titleStyle: {
              mainTitleColor: '#000000'
            },
            backIconStyle: {
              backgroundColor: Color.Transparent,
              iconColor: '#000000'
            },
            menuStyle: {
              iconColor: '#000000'
            }
          }
        }
      },
      content: {
        title: {
          mainTitle: mainTitle
        },
        backIcon: {
          icon: $r('sys.symbol.chevron_left'),
          isEnabled: true
        }
      }
    };
  }
}

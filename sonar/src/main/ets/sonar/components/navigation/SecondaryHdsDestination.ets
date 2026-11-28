import { ConfigurationConstant } from '@kit.AbilityKit';
import { HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit';
import { SonarScrollContent } from '../layout/SonarScrollContent';
import { HdsPageTitleBar } from '../../ui/material/HdsPageTitleBar';
import { TitleBarColorHelper } from '../../ui/material/TitleBarColorHelper';
import { SonarContentVariant, SonarPageRole } from '../../ui/layout/SonarPageLayoutOptions';

@Builder
function emptySecondaryContent() {
}

@Builder
function emptySecondaryFloatingLayer() {
}

/** 二级页：HdsNavDestination 直包 Scroll + IMMERSIVE_GRADIENT_BLUR + bindToScrollable（官方骨架） */
@Component
export struct SecondaryHdsDestination {
  @Prop title: string = '';
  @Prop contentVariant: SonarContentVariant = 'form';
  @Prop contentOwnsScroll: boolean = false;
  @StorageLink('currentColorMode') currentColorMode: number = 0;
  scroller: Scroller = new Scroller();
  onDestinationReady: (context: NavDestinationContext) => void = (_context: NavDestinationContext) => {};
  @BuilderParam content: () => void = emptySecondaryContent;
  @BuilderParam floatingLayer: () => void = emptySecondaryFloatingLayer;

  private useLightForeground(): boolean {
    return this.currentColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  @LocalBuilder
  invokeDestinationContent() {
    this.content();
  }

  @LocalBuilder
  buildScrollContent() {
    SonarScrollContent({
      role: SonarPageRole.NAV_STACK,
      variant: this.contentVariant,
      content: this.invokeDestinationContent
    });
  }

  build() {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.Top }) {
        if (this.contentOwnsScroll) {
          this.content();
        } else {
          Scroll(this.scroller) {
            this.buildScrollContent();
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }

        this.floatingLayer();
      }
      .width('100%')
      .height('100%')
    }
    .id(`hds-dest-cm-${this.currentColorMode}`)
    .width('100%')
    .hideTitleBar(false)
    .hideBackButton(false)
    .titleMode(HdsNavDestinationTitleMode.MINI)
    .titleBar(HdsPageTitleBar.buildSecondary(this.title, this.useLightForeground()))
    .onReady(this.onDestinationReady)
    .systemBarStyle(
      TitleBarColorHelper.buildSystemBarStyle(this.useLightForeground()),
      TitleBarColorHelper.buildSystemBarStyle(this.useLightForeground())
    )
    .bindToScrollable([this.scroller])
    .backgroundColor(Color.Transparent)
    .systemTransition(NavigationSystemTransitionType.CONTENT)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}

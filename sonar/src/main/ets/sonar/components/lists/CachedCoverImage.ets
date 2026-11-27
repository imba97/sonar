import { CoverCacheStore } from '../../cache/CoverCacheStore';
import { CoverDisplayResolver } from '../../cache/CoverDisplayResolver';
import { UiTokens } from '../../ui/tokens/UiTokens';

const IMAGE_DECODED: number = 1;

@Component
export struct CachedCoverImage {
  @Prop @Watch('bindCover') coverArtId: string = '';
  @Prop displaySize: number = 300;
  @Prop tileSize: Length = '100%';
  @Prop radius: number = 0;
  @StorageProp('coverCacheRevision') @Watch('loadVisibleCover') private cacheRevision: number = 0;
  @State private source: string = '';
  onImageReady: () => void = () => {};
  private visible: boolean = false;
  private unsubscribe: (() => void) | null = null;

  aboutToAppear(): void {
    this.bindCover();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.unsubscribe?.();
    this.unsubscribe = null;
  }

  private bindCover(): void {
    this.unsubscribe?.();
    this.source = '';
    this.unsubscribe = this.coverArtId.length === 0 ? null :
      CoverCacheStore.subscribeCover(this.coverArtId, (): void => {
        if (this.visible) {
          this.source = CoverDisplayResolver.resolve(this.coverArtId, this.displaySize) ?? '';
        }
      });
    this.loadVisibleCover();
  }

  private loadVisibleCover(): void {
    if (this.visible) {
      this.source = CoverDisplayResolver.resolveWhenVisible(this.coverArtId, this.displaySize) ?? '';
    }
  }

  build() {
    Stack() {
      if (this.source.length > 0) {
        Image(this.source)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .onComplete((event): void => {
            if (this.visible && event?.loadingStatus === IMAGE_DECODED) {
              this.onImageReady();
            }
          })
      }
    }
    .width(this.tileSize)
    .height(this.tileSize)
    .borderRadius(this.radius)
    .clip(true)
    .backgroundColor(UiTokens.COLOR_PLACEHOLDER_BG)
    .onVisibleAreaApproximateChange({ ratios: [0.0], expectedUpdateInterval: 100 },
      (_expanding: boolean, ratio: number): void => {
        this.visible = ratio > 0;
        this.loadVisibleCover();
      })
  }
}

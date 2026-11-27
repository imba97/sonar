import { AuthStore, SavedAuth } from '../../auth/AuthStore';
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
  private owner: SavedAuth | null = null;
  private unsubscribe: (() => void) | null = null;

  aboutToAppear(): void {
    this.bindCover();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving();
  }

  private bindCover(): void {
    this.stopObserving();
    this.owner = AuthStore.getInstance().getCredentials();
    this.source = '';
    this.loadVisibleCover();
  }

  private loadVisibleCover(): void {
    if (!this.hasCurrentOwner()) {
      this.stopObserving();
      this.source = '';
      return;
    }
    if (!this.visible || this.coverArtId.length === 0) {
      return;
    }
    if (this.unsubscribe === null) {
      this.unsubscribe = CoverDisplayResolver.observe(this.coverArtId, (): void => {
        if (this.visible && this.hasCurrentOwner()) {
          this.source = CoverDisplayResolver.resolve(this.coverArtId, this.displaySize) ?? '';
        }
      });
    }
    this.source = CoverDisplayResolver.resolveWhenVisible(this.coverArtId, this.displaySize) ?? '';
  }

  private hasCurrentOwner(): boolean {
    return this.owner !== null && this.owner === AuthStore.getInstance().getCredentials();
  }

  private stopObserving(): void {
    this.unsubscribe?.();
    this.unsubscribe = null;
  }

  build() {
    Stack() {
      if (this.source.length > 0) {
        Image(this.source)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .onComplete((event): void => {
            if (this.visible && this.hasCurrentOwner() && event?.loadingStatus === IMAGE_DECODED) {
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
        if (this.visible) {
          this.loadVisibleCover();
        } else {
          this.stopObserving();
        }
      })
  }
}

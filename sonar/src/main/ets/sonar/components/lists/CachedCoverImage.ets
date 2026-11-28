import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { CoverCache } from '../../playback/CoverCache';
import { UiTokens } from '../../ui/tokens/UiTokens';

const IMAGE_DECODED: number = 1;

@Builder
function emptyCoverPlaceholder() {
}

@Component
export struct CachedCoverImage {
  @Prop @Watch('bindCover') coverArtId: string = '';
  @Prop @Watch('resetObservation') displaySize: number = 300;
  @Prop @Watch('resetObservation') cacheOnly: boolean = false;
  @Prop tileSize: Length = '100%';
  @Prop radius: number = 0;
  @StorageProp('coverCacheRevision') @Watch('resetObservation') private cacheRevision: number = 0;
  @State private source: string = '';
  @BuilderParam placeholder: () => void = emptyCoverPlaceholder;
  onImageReady: () => void = () => {};
  private visible: boolean = false;
  private owner: SavedAuth | null = null;
  private unsubscribe: (() => void) | null = null;

  aboutToAppear(): void {
    this.bindCover();
  }

  aboutToDisappear(): void {
    this.hideCover();
  }

  private bindCover(): void {
    this.stopObserving();
    this.owner = AuthStore.getInstance().getCredentials();
    this.source = '';
    this.loadVisibleCover();
  }

  private resetObservation(): void {
    this.stopObserving();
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
      this.unsubscribe = CoverCache.observeDisplay(this.coverArtId, this.displaySize, (): void => {
        if (this.visible && this.hasCurrentOwner()) {
          this.refreshSource();
        }
      }, this.cacheOnly);
    }
    this.refreshSource();
  }

  private refreshSource(): void {
    this.source = CoverCache.resolveVisibleSource(this.coverArtId, this.displaySize, this.cacheOnly) ?? '';
  }

  private hasCurrentOwner(): boolean {
    return this.owner !== null && this.owner === AuthStore.getInstance().getCredentials();
  }

  private stopObserving(): void {
    this.unsubscribe?.();
    this.unsubscribe = null;
  }

  private hideCover(): void {
    this.visible = false;
    if (this.source.startsWith('data:')) {
      this.source = '';
    }
    this.stopObserving();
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
      } else {
        this.placeholder()
      }
    }
    .width(this.tileSize)
    .height(this.tileSize)
    .borderRadius(this.radius)
    .clip(true)
    .backgroundColor(UiTokens.COLOR_PLACEHOLDER_BG)
    .onVisibleAreaApproximateChange({ ratios: [0.0], expectedUpdateInterval: 100 },
      (_expanding: boolean, ratio: number): void => {
        if (ratio > 0) {
          this.visible = true;
          this.loadVisibleCover();
        } else {
          this.hideCover();
        }
      })
  }
}

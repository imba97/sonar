import { systemDateTime } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { CoverCache } from '../../playback/CoverCache';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { LoadingIcon } from '../feedback/LoadingIcon';

/** 迷你栏和外屏重建时保留当前曲目的封面朝向。 */
let persistedTrackId: string = '';
let persistedCoverRotateDeg: number = 0;

@Component
export struct PlaybackCoverDisc {
  @Prop discSize: number = 44;
  @Prop @Watch('onCoverInputsChange') coverArtId: string = '';
  @Prop @Watch('onCoverInputsChange') coverRevision: number = 0;
  @Prop @Watch('onCoverInputsChange') trackId: string = '';
  @Prop @Watch('syncSpinMotion') loading: boolean = false;
  @Prop @Watch('syncSpinMotion') spinning: boolean = false;
  @Prop @Watch('onCoverInputsChange') showCover: boolean = false;
  @Prop idleIconColor: ResourceColor = UiTokens.COLOR_TAB_ICON_INACTIVE_ON_LIGHT_BG;

  @State private coverRotateDeg: number = 0;
  @State private coverPixelMap: image.PixelMap | null = null;
  @State private boundCoverArtId: string = '';
  private lastCoverRevision: number = -1;
  private lastTrackId: string = '';
  private artworkMounted: boolean = false;
  private restingAngle: number = 0;
  private spinStartedAt: number = -1;

  aboutToAppear(): void {
    this.restingAngle = this.trackId === persistedTrackId ? persistedCoverRotateDeg : 0;
    this.coverRotateDeg = this.restingAngle;
    this.lastCoverRevision = this.coverRevision;
    this.lastTrackId = this.trackId;
    this.syncCoverPixelMap(true);
  }

  aboutToDisappear(): void {
    persistedTrackId = this.trackId;
    persistedCoverRotateDeg = this.currentAngle();
    this.artworkMounted = false;
    this.spinStartedAt = -1;
  }

  private onCoverInputsChange(): void {
    const revisionChanged: boolean = this.coverRevision !== this.lastCoverRevision;
    if (revisionChanged) {
      this.lastCoverRevision = this.coverRevision;
    }
    const trackIdChanged: boolean = this.trackId !== this.lastTrackId;
    if (trackIdChanged) {
      this.lastTrackId = this.trackId;
      this.setRestingAngle(0);
    }
    const artId: string = this.showCover ? this.coverArtId : '';
    const artIdChanged: boolean = artId !== this.boundCoverArtId;
    this.syncCoverPixelMap(revisionChanged || artIdChanged);
    this.syncSpinMotion();
  }

  private currentAngle(): number {
    if (this.spinStartedAt < 0) {
      return this.restingAngle;
    }
    const elapsed: number = systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE) - this.spinStartedAt;
    return (this.restingAngle + 360 * elapsed / UiTokens.DOCK_COVER_ROTATION_DURATION) % 360;
  }

  private setRestingAngle(angle: number): void {
    this.restingAngle = angle;
    this.spinStartedAt = -1;
    if (this.artworkMounted) {
      this.getUIContext().animateTo({ duration: 0 }, () => {
        this.coverRotateDeg = angle;
      });
    } else {
      this.coverRotateDeg = angle;
    }
  }

  private syncSpinMotion(): void {
    const shouldSpin: boolean = this.artworkMounted && this.showCover && this.coverPixelMap !== null &&
      this.spinning && !this.loading;
    if (shouldSpin && this.spinStartedAt < 0) {
      this.spinStartedAt = systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE);
      this.getUIContext().animateTo({
        duration: UiTokens.DOCK_COVER_ROTATION_DURATION,
        curve: Curve.Linear,
        iterations: -1
      }, () => {
        this.coverRotateDeg = this.restingAngle + 360;
      });
    } else if (!shouldSpin && this.spinStartedAt >= 0) {
      this.setRestingAngle(this.currentAngle());
    }
  }

  private syncCoverPixelMap(force: boolean): void {
    const artId: string = this.showCover ? this.coverArtId : '';
    const nextMap: image.PixelMap | null = CoverCache.getDisplaySource(artId).pixelMap;
    if (!force && artId === this.boundCoverArtId && nextMap === this.coverPixelMap) {
      return;
    }
    this.boundCoverArtId = artId;
    this.coverPixelMap = nextMap;
    if (nextMap === null && artId.length > 0) {
      void CoverCache.load(artId).then((loaded: image.PixelMap | null) => {
        const currentArtId: string = this.showCover ? this.coverArtId : '';
        if (currentArtId !== artId || loaded === null) {
          return;
        }
        this.boundCoverArtId = artId;
        this.coverPixelMap = loaded;
      });
    }
  }

  private idleIconSize(): number {
    return this.discSize > 0 ? Math.floor(this.discSize * 0.52) : 22;
  }

  private loadingIconSize(): number {
    return this.discSize > 0 ? Math.floor(this.discSize * 0.5) : 22;
  }

  @Builder
  private placeholderIcon() {
    Image($r('app.media.dock_music_note'))
      .width(this.idleIconSize())
      .height(this.idleIconSize())
      .fillColor(this.idleIconColor)
      .objectFit(ImageFit.Contain)
      .animation({ duration: 280, curve: Curve.EaseInOut })
  }

  @Builder
  private loadingOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width(this.discSize)
        .height(this.discSize)
        .borderRadius(this.discSize / 2)
        .backgroundColor(UiTokens.COLOR_OVERLAY_SCRIM)
      LoadingIcon({
        iconSize: this.loadingIconSize(),
        color: UiTokens.COLOR_TEXT_ON_BRAND
      })
    }
    .width(this.discSize)
    .height(this.discSize)
    .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.showCover && this.coverPixelMap !== null) {
        Image(this.coverPixelMap)
          .width(this.discSize)
          .height(this.discSize)
          .borderRadius(this.discSize / 2)
          .objectFit(ImageFit.Cover)
          .backgroundColor(UiTokens.COLOR_PLACEHOLDER_BG)
          .clip(true)
          .rotate({
            x: 0,
            y: 0,
            z: 1,
            angle: this.coverRotateDeg,
            centerX: '50%',
            centerY: '50%'
          })
          .onAppear(() => {
            this.artworkMounted = true;
            this.syncSpinMotion();
          })
          .onDisAppear(() => {
            this.artworkMounted = false;
            this.syncSpinMotion();
          })
      } else {
        this.placeholderIcon()
      }

      if (this.loading) {
        this.loadingOverlay()
      }
    }
    .width(this.discSize)
    .height(this.discSize)
    .borderRadius(this.discSize / 2)
    .clip(true)
  }
}

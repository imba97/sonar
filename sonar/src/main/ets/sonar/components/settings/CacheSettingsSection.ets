import { SongCacheStore } from '../../cache/SongCacheStore';
import { AutoCacheMode, CacheLimitGb } from '../../cache/SongCacheTypes';
import { ToastUtil } from '../../common/ToastUtil';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { ErrorState } from '../feedback/ErrorState';
import { LoadingState } from '../feedback/LoadingState';
import { CardContainer } from '../layout/CardContainer';

const CACHE_MODES: AutoCacheMode[] = ['off', 'always', 'wifi_only'];
const CACHE_LIMITS: CacheLimitGb[] = [1, 2, 5, 10];
const MODE_OPTIONS: SelectOption[] = [{ value: '关闭' }, { value: '开启' }, { value: '仅在 WiFi 下开启' }];
const LIMIT_OPTIONS: SelectOption[] = CACHE_LIMITS.map((limit: CacheLimitGb): SelectOption => ({ value: `${limit} GB` }));

export type CacheSettingsLoadState = 'loading' | 'ready' | 'error';

interface CacheRowLabel {
  title: string;
  description: string;
}

@Component
export struct CacheSettingsSection {
  @Prop title: string = '';
  @Prop modeTitle: string = '';
  @Prop modeDescription: string = '';
  @Prop @Watch('syncMode') mode: AutoCacheMode = 'wifi_only';
  @Prop @Watch('syncLimit') limitGb: CacheLimitGb = 2;
  @Prop usedBytes: number = 0;
  @Prop offlineBytes: number = 0;
  @Prop showUsage: boolean = false;
  @Prop loadState: CacheSettingsLoadState = 'loading';
  onRetryLoad: () => void = () => {};
  onSaveMode: (mode: AutoCacheMode) => Promise<void> = async (_mode: AutoCacheMode): Promise<void> => {};
  onSaveLimit: (limit: CacheLimitGb) => Promise<void> = async (_limit: CacheLimitGb): Promise<void> => {};

  @State private modeIndex: number = 2;
  @State private modeLabel: ResourceStr = '';
  @State private limitIndex: number = 1;
  @State private limitLabel: ResourceStr = '';
  @State private savingMode: boolean = false;
  @State private savingLimit: boolean = false;

  aboutToAppear(): void {
    this.syncMode();
    this.syncLimit();
  }

  private syncMode(): void {
    this.modeIndex = CACHE_MODES.indexOf(this.mode);
    this.modeLabel = MODE_OPTIONS[this.modeIndex].value;
  }

  private syncLimit(): void {
    this.limitIndex = CACHE_LIMITS.indexOf(this.limitGb);
    this.limitLabel = LIMIT_OPTIONS[this.limitIndex].value;
  }

  private usageDescription(): string {
    if (!this.showUsage) {
      return '登录后查看当前账号用量';
    }
    const usage: string = `已用 ${SongCacheStore.formatBytes(this.usedBytes)} / ${this.limitGb} GB`;
    return this.offlineBytes > 0 ?
      usage + `\n已保留离线 ${SongCacheStore.formatBytes(this.offlineBytes)}` : usage;
  }

  private async saveMode(index: number): Promise<void> {
    if (this.savingMode) {
      return;
    }
    this.savingMode = true;
    try {
      await this.onSaveMode(CACHE_MODES[index]);
    } catch (_err) {
      this.syncMode();
      ToastUtil.show(this, '缓存设置保存失败，请重试');
    } finally {
      this.savingMode = false;
    }
  }

  private async saveLimit(index: number): Promise<void> {
    if (this.savingLimit) {
      return;
    }
    this.savingLimit = true;
    try {
      await this.onSaveLimit(CACHE_LIMITS[index]);
    } catch (_err) {
      this.syncLimit();
      ToastUtil.show(this, '缓存设置保存失败，请重试');
    } finally {
      this.savingLimit = false;
    }
  }

  @Builder
  private rowLabel($$: CacheRowLabel) {
    Column({ space: 4 }) {
      Text($$.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
      Text($$.description)
        .fontSize(12)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }

  @LocalBuilder
  private buildControls() {
    Column({ space: 16 }) {
      Row() {
        this.rowLabel({ title: this.modeTitle, description: this.modeDescription })
        Select(MODE_OPTIONS)
          .selected($$this.modeIndex)
          .value($$this.modeLabel)
          .font({ size: 14 })
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          .selectedOptionFont({ size: 14, weight: FontWeight.Medium })
          .optionFont({ size: 14 })
          .enabled(!this.savingMode)
          .onSelect((index: number) => { void this.saveMode(index); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        this.rowLabel({
          title: '缓存上限',
          description: this.usageDescription()
        })
        Select(LIMIT_OPTIONS)
          .selected($$this.limitIndex)
          .value($$this.limitLabel)
          .font({ size: 14 })
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          .selectedOptionFont({ size: 14, weight: FontWeight.Medium })
          .optionFont({ size: 14 })
          .enabled(!this.savingLimit)
          .onSelect((index: number) => { void this.saveLimit(index); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: UiTokens.SECTION_GAP }) {
      Text(this.title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
        .width('100%')
        .alignSelf(ItemAlign.Start)

      CardContainer() {
        if (this.loadState === 'ready') {
          this.buildControls()
        } else {
          Stack() {
            if (this.loadState === 'loading') {
              LoadingState({ message: '正在读取缓存设置…' })
            } else {
              ErrorState({ message: '缓存设置读取失败', onRetryPress: () => this.onRetryLoad() })
            }
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

import { UiTokens } from '../../ui/tokens/UiTokens';

type AppButtonVariant = 'primary' | 'secondary' | 'success' | 'warning' | 'danger' | 'text' | 'dangerText';

interface ButtonColors {
  background: ResourceColor;
  foreground: ResourceColor;
}

function buttonColors(variant: AppButtonVariant, enabled: boolean): ButtonColors {
  if (!enabled) {
    return { background: $r('app.color.sonar_button_disabled_bg'), foreground: $r('app.color.sonar_button_disabled_fg') };
  }
  switch (variant) {
    case 'secondary':
      return { background: $r('app.color.sonar_button_secondary_bg'), foreground: $r('app.color.sonar_button_secondary_fg') };
    case 'success':
      return { background: $r('app.color.sonar_button_success_bg'), foreground: $r('app.color.sonar_button_success_fg') };
    case 'warning':
      return { background: $r('app.color.sonar_button_warning_bg'), foreground: $r('app.color.sonar_button_warning_fg') };
    case 'danger':
      return { background: $r('app.color.sonar_button_danger_bg'), foreground: $r('app.color.sonar_button_danger_fg') };
    case 'text':
      return { background: Color.Transparent, foreground: $r('app.color.sonar_button_secondary_fg') };
    case 'dangerText':
      return { background: Color.Transparent, foreground: $r('app.color.sonar_button_danger_fg') };
    default:
      return { background: $r('app.color.sonar_button_primary_bg'), foreground: $r('app.color.sonar_button_primary_fg') };
  }
}

class AppButtonContent implements ContentModifier<ButtonConfiguration> {
  readonly colors: ButtonColors;
  readonly compact: boolean;
  readonly fullWidth: boolean;

  constructor(colors: ButtonColors, compact: boolean, fullWidth: boolean) {
    this.colors = colors;
    this.compact = compact;
    this.fullWidth = fullWidth;
  }

  applyContent(): WrappedBuilder<[ButtonConfiguration]> {
    return wrapBuilder(buildAppButtonContent);
  }
}

@Builder
function buildAppButtonContent(config: ButtonConfiguration) {
  buildAppButtonSurface(config, config.contentModifier as AppButtonContent)
}

@Builder
function buildAppButtonSurface(config: ButtonConfiguration, content: AppButtonContent) {
  Row() {
    Text(config.label)
      .fontSize(content.compact ? 14 : 16)
      .fontWeight(FontWeight.Medium)
      .fontColor(content.colors.foreground)
      .textAlign(TextAlign.Center)
  }
  .width(content.fullWidth ? '100%' : 'auto')
  .constraintSize({ minHeight: content.compact ? 36 : 48 })
  .padding({ left: content.compact ? 12 : 16, right: content.compact ? 12 : 16, top: 6, bottom: 6 })
  .justifyContent(FlexAlign.Center)
  .backgroundColor(content.colors.background)
  .borderRadius(UiTokens.RADIUS_BUTTON)
  .opacity(config.enabled && config.pressed ? 0.86 : 1)
  .gesture(TapGesture().onAction((event: GestureEvent): void => {
    if (config.enabled && event.fingerList.length > 0) {
      config.triggerClick(event.fingerList[0].localX, event.fingerList[0].localY);
    }
  }))
}

@Component
export struct AppButton {
  @Prop text: string = '';
  @Prop variant: AppButtonVariant = 'primary';
  @Prop fullWidth: boolean = false;
  @Prop compact: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop loading: boolean = false;
  @Prop loadingText: string = '处理中…';
  @Prop accessibilityLabel: string = '';
  onPressed: () => void = () => {};

  private canPress(): boolean {
    return this.isEnabled && !this.loading;
  }

  private label(): string {
    return this.loading ? this.loadingText : this.text;
  }

  build() {
    Button(this.label(), { type: ButtonType.Normal })
      .width(this.fullWidth ? '100%' : 'auto')
      .padding(0)
      .backgroundColor(Color.Transparent)
      // Custom content keeps the disabled palette while the native button controls interaction.
      .contentModifier(new AppButtonContent(buttonColors(this.variant, this.canPress()), this.compact, this.fullWidth))
      .enabled(this.canPress())
      .accessibilityText(this.loading || !this.accessibilityLabel ? this.label() : this.accessibilityLabel)
      .onClick((): void => {
        if (this.canPress()) {
          this.onPressed();
        }
      })
  }
}

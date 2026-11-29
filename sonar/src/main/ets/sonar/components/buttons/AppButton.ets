import { UiTokens } from '../../ui/tokens/UiTokens';

type AppButtonVariant = 'primary' | 'secondary' | 'success' | 'warning' | 'danger' | 'text' | 'dangerText';
type AppButtonSize = 'form' | 'content' | 'tool';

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
      return { background: Color.Transparent, foreground: UiTokens.COLOR_TEXT_PRIMARY };
    case 'dangerText':
      return { background: Color.Transparent, foreground: $r('app.color.sonar_button_danger_fg') };
    default:
      return { background: $r('app.color.sonar_button_primary_bg'), foreground: $r('app.color.sonar_button_primary_fg') };
  }
}

interface AppButtonPresentation {
  colors: ButtonColors;
  buttonSize: AppButtonSize;
  fullWidth: boolean;
  textButton: boolean;
  reservedLabel: string;
  symbolIcon?: Resource;
}

class AppButtonContent implements ContentModifier<ButtonConfiguration> {
  readonly presentation: AppButtonPresentation;

  constructor(presentation: AppButtonPresentation) {
    this.presentation = presentation;
  }

  applyContent(): WrappedBuilder<[ButtonConfiguration]> {
    return wrapBuilder(buildAppButtonContent);
  }
}

@Builder
function buildAppButtonContent(config: ButtonConfiguration) {
  buildAppButtonTouchArea(config, (config.contentModifier as AppButtonContent).presentation)
}

@Builder
function buildAppButtonLabel(label: string, presentation: AppButtonPresentation, hidden: boolean) {
  Text(label)
    .fontSize(presentation.buttonSize === 'form' ? 16 : 14)
    .fontWeight(FontWeight.Medium)
    .fontColor(presentation.colors.foreground)
    .textAlign(TextAlign.Center)
    .visibility(hidden ? Visibility.Hidden : Visibility.Visible)
    .accessibilityLevel('no')
}

function buttonSurfaceHeight(buttonSize: AppButtonSize): number {
  switch (buttonSize) {
    case 'tool': return 32;
    case 'content': return 40;
    default: return 48;
  }
}

function buttonHorizontalPadding(buttonSize: AppButtonSize): number {
  switch (buttonSize) {
    case 'tool': return 8;
    case 'content': return 12;
    default: return 16;
  }
}

@Builder
function buildAppButtonSurface(config: ButtonConfiguration, presentation: AppButtonPresentation) {
  Row({ space: 6 }) {
    if (presentation.symbolIcon !== undefined) {
      SymbolGlyph(presentation.symbolIcon)
        .fontSize(18)
        .fontColor([presentation.colors.foreground])
        .accessibilityLevel('no')
    }
    Stack({ alignContent: Alignment.Center }) {
      buildAppButtonLabel(config.label, presentation, false)
      if (presentation.reservedLabel.length > 0) {
        buildAppButtonLabel(presentation.reservedLabel, presentation, true)
      }
    }
  }
  .width(presentation.fullWidth ? '100%' : 'auto')
  .constraintSize({ minHeight: buttonSurfaceHeight(presentation.buttonSize) })
  .padding({
    left: buttonHorizontalPadding(presentation.buttonSize),
    right: buttonHorizontalPadding(presentation.buttonSize),
    top: 4,
    bottom: 4
  })
  .justifyContent(FlexAlign.Center)
  .backgroundColor(config.enabled && config.pressed && presentation.textButton ?
    $r('app.color.sonar_button_secondary_bg') : presentation.colors.background)
  .borderRadius(UiTokens.RADIUS_BUTTON)
  .opacity(config.enabled && config.pressed && !presentation.textButton ? 0.86 : 1)
}

@Builder
function buildAppButtonTouchArea(config: ButtonConfiguration, presentation: AppButtonPresentation) {
  Column() {
    buildAppButtonSurface(config, presentation)
  }
  .width(presentation.fullWidth ? '100%' : 'auto')
  .constraintSize({ minWidth: UiTokens.BUTTON_TOUCH_SIZE, minHeight: UiTokens.BUTTON_TOUCH_SIZE })
  .justifyContent(FlexAlign.Center)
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
  @Prop buttonSize: AppButtonSize = 'form';
  @Prop symbolIcon?: Resource;
  @Prop isEnabled: boolean = true;
  @Prop loading: boolean = false;
  @Prop loadingText: string = '处理中…';
  @Prop reserveLoadingWidth: boolean = false;
  @Prop accessibilityLabel: string = '';
  @Prop controlId: string = '';
  onPressed: () => void = () => {};

  private canPress(): boolean {
    return this.isEnabled && !this.loading;
  }

  private label(): string {
    return this.loading ? this.loadingText : this.text;
  }

  private presentation(): AppButtonPresentation {
    return {
      colors: buttonColors(this.variant, this.canPress()),
      buttonSize: this.buttonSize,
      fullWidth: this.fullWidth,
      textButton: this.variant === 'text' || this.variant === 'dangerText',
      reservedLabel: this.reserveLoadingWidth ? (this.loading ? this.text : this.loadingText) : '',
      symbolIcon: this.symbolIcon
    };
  }

  build() {
    Button(this.label(), { type: ButtonType.Normal })
      .width(this.fullWidth ? '100%' : 'auto')
      .constraintSize({ minWidth: UiTokens.BUTTON_TOUCH_SIZE, minHeight: UiTokens.BUTTON_TOUCH_SIZE })
      .padding(0)
      .backgroundColor(Color.Transparent)
      // Custom content keeps the disabled palette while the native button controls interaction.
      .contentModifier(new AppButtonContent(this.presentation()))
      .enabled(this.canPress())
      .id(this.controlId)
      .accessibilityText(this.loading || !this.accessibilityLabel ? this.label() : this.accessibilityLabel)
      .onClick((): void => {
        if (this.canPress()) {
          this.onPressed();
        }
      })
  }
}

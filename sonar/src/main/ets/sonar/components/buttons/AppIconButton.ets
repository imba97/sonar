import { UiTokens } from '../../ui/tokens/UiTokens';

@Component
export struct AppIconButton {
  @Prop icon: Resource;
  @Prop label: string = '';
  @Prop isEnabled: boolean = true;
  onPressed: () => void = () => {};

  build() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      Image(this.icon)
        .width(22)
        .height(22)
        .objectFit(ImageFit.Contain)
        .fillColor(UiTokens.COLOR_TEXT_PRIMARY)
    }
    .width(44)
    .height(44)
    .backgroundColor(Color.Transparent)
    .opacity(this.isEnabled ? 1 : 0.4)
    .enabled(this.isEnabled)
    .accessibilityText(this.label)
    .onClick((): void => this.onPressed())
  }
}

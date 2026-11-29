import { UiTokens } from '../../ui/tokens/UiTokens';
import { AppButton } from '../buttons/AppButton';
import { AppTextInput } from './AppTextInput';

@Component
export struct ServerAddressFields {
  @Prop addresses: string[] = [''];
  @Prop editing: boolean = true;
  @Prop isEnabled: boolean = true;
  onAddressesChange: (addresses: string[]) => void = () => {};

  private updateAddress(index: number, address: string): void {
    if (index < this.addresses.length && this.addresses[index] !== address) {
      const next: string[] = this.addresses.slice();
      next[index] = address;
      this.onAddressesChange(next);
    }
  }

  private removeAddress(index: number): void {
    if (this.addresses.length > 1) {
      this.onAddressesChange(this.addresses.filter((_address: string, row: number): boolean => row !== index));
    }
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Text('服务器地址')
          .fontSize(13)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          .layoutWeight(1)
        AppButton({
          text: '添加地址',
          variant: 'text',
          buttonSize: 'tool',
          accessibilityLabel: '添加服务器地址',
          isEnabled: this.isEnabled,
          onPressed: (): void => this.onAddressesChange(this.addresses.concat(['']))
        })
      }
      .width('100%')

      ForEach(this.addresses, (_address: string, index: number) => {
        if (this.editing) {
          Row({ space: 4 }) {
            Column() {
              AppTextInput({
                text: this.addresses[index],
                placeholder: 'https://navidrome.example.com',
                isEnabled: this.isEnabled,
                onValueChange: (value: string): void => this.updateAddress(index, value)
              })
            }
            .layoutWeight(1)
            if (this.addresses.length > 1) {
              AppButton({
                text: '−',
                variant: 'text',
                buttonSize: 'tool',
                accessibilityLabel: `移除第 ${index + 1} 个地址`,
                isEnabled: this.isEnabled,
                onPressed: (): void => this.removeAddress(index)
              })
            }
          }
          .width('100%')
        } else {
          Text(this.addresses[index])
            .width('100%')
            .fontSize(16)
            .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
            .wordBreak(WordBreak.BREAK_ALL)
        }
      }, (_address: string, index: number): string => String(index))

      if (this.editing && this.addresses.length > 1) {
        Text('可填写同一服务器的多个地址，Sonar 会自动选线。')
          .fontSize(12)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

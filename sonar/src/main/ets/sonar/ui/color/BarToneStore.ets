import { ConfigurationConstant } from '@kit.AbilityKit';
import { ColorUtil } from './ColorUtil';

export const BAR_TONE_FOREGROUND_KEY: string = 'barToneForeground';

export interface BarToneForegroundColors {
  tabInactive: string;
  tabSelected: string;
  barPrimary: string;
  barSecondary: string;
}

export const DEFAULT_BAR_TONE: BarToneForegroundColors = {
  tabInactive: '#282A32',
  tabSelected: '#7B6BA8',
  barPrimary: '#1B1D23',
  barSecondary: '#3C3F4A'
};

const LIGHT_ON_DARK: BarToneForegroundColors = {
  tabInactive: '#EBEBF5',
  tabSelected: '#B8AAD4',
  barPrimary: '#F2F3F5',
  barSecondary: '#EBEBF5'
};

const LIGHT_ON_LIGHT: BarToneForegroundColors = {
  tabInactive: '#FFFFFF',
  tabSelected: '#B8AAD4',
  barPrimary: '#F2F3F5',
  barSecondary: '#EBEBF5'
};

export class BarToneStore {
  private static usesLight: boolean = false;

  static isDarkMode(): boolean {
    return AppStorage.get<number>('currentColorMode') === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  static resolveForegroundColors(useLightForeground: boolean, isDarkMode: boolean = BarToneStore.isDarkMode()):
    BarToneForegroundColors {
    if (!useLightForeground) {
      return DEFAULT_BAR_TONE;
    }
    return isDarkMode ? LIGHT_ON_DARK : LIGHT_ON_LIGHT;
  }

  static resetBaseline(): void {
    const darkMode: boolean = BarToneStore.isDarkMode();
    BarToneStore.publish(darkMode, darkMode);
  }

  static reportBottomSample(hex: string): void {
    // Hysteresis avoids rapid palette changes when the background is near midtone.
    const threshold: number = BarToneStore.usesLight ? 0.55 : 0.45;
    BarToneStore.publish(ColorUtil.isDarkBackground(hex, threshold), BarToneStore.isDarkMode());
  }

  private static publish(usesLight: boolean, darkMode: boolean): void {
    BarToneStore.usesLight = usesLight;
    const next: BarToneForegroundColors = BarToneStore.resolveForegroundColors(usesLight, darkMode);
    const current: BarToneForegroundColors | undefined = AppStorage.get<BarToneForegroundColors>(
      BAR_TONE_FOREGROUND_KEY);
    if (current?.tabInactive !== next.tabInactive || current.tabSelected !== next.tabSelected ||
      current.barPrimary !== next.barPrimary || current.barSecondary !== next.barSecondary) {
      AppStorage.setOrCreate<BarToneForegroundColors>(BAR_TONE_FOREGROUND_KEY, next);
    }
  }
}

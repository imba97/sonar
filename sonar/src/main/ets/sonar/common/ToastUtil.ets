import { UIContext } from '@kit.ArkUI';

interface UiHostLike {
  getUIContext(): UIContext;
}

export class ToastUtil {
  static show(host: UiHostLike, message: string, duration: number = 1600): void {
    try {
      ToastUtil.showInContext(host.getUIContext(), message, duration);
    } catch (_err) {
    }
  }

  static showInContext(context: UIContext, message: string, duration: number = 1600): void {
    try {
      context.getPromptAction().showToast({ message, duration });
    } catch (_err) {
    }
  }
}

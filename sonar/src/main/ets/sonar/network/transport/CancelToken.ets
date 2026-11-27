export class CancelToken {
  private cancelled: boolean = false;
  private readonly listeners: Array<() => void> = [];

  get isCancelled(): boolean {
    return this.cancelled;
  }

  cancel(): void {
    if (this.cancelled) {
      return;
    }
    this.cancelled = true;
    const listeners: Array<() => void> = this.listeners.splice(0);
    for (let i: number = 0; i < listeners.length; i++) {
      try {
        listeners[i]();
      } catch (_err) {
      }
    }
  }

  onCancel(listener: () => void): void {
    if (this.cancelled) {
      listener();
      return;
    }
    this.listeners.push(listener);
  }

  /**
   * 移除通过 onCancel 注册的 listener。
   * 用于让 HttpTransport.bindCancel 等调用方在请求结束（finally）时显式反注册，
   * 避免长时间运行场景下 listener 数组无限增长。
   */
  offCancel(listener: () => void): void {
    const idx: number = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }
}

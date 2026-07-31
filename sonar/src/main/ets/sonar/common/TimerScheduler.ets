// filepath: sonar/src/main/ets/sonar/common/TimerScheduler.ets
/**
 * 集中式 Timer 调度器：在 ArkTS 严格模式下统一 setTimeout / clearTimeout / setInterval / clearInterval
 * 的包装点，集中管理 timer id 与生命周期。
 *
 * 设计要点：
 * - 持有 timerId 与回调的映射，clearXxx 时确保 id 正确释放
 * - 提供 cancelAll() 让 Ability / Session onDestroy 一次性清理所有未触发的 timer
 * - 在 setInterval 任务执行时若抛错，自动停止该 timer（避免静默持续触发）
 */
export class TimerScheduler {
  private static readonly timerIds: Set<number> = new Set<number>();
  private static readonly intervalCallbacks: Map<number, () => void> = new Map<number, () => void>();

  static setTimeout(handler: () => void, delayMs: number): number {
    const id: number = setTimeout((): void => {
      TimerScheduler.timerIds.delete(id);
      try {
        handler();
      } catch (err) {
        // 单次 timer 抛错不影响其他调度，仅记录日志。
        // 上层业务自行保证 timer 回调不抛错。
        if (err instanceof Error) {
          // eslint-disable-next-line no-console
          console.warn(`[TimerScheduler] setTimeout handler threw: ${err.message}`);
        }
      }
    }, delayMs);
    TimerScheduler.timerIds.add(id);
    return id;
  }

  static clearTimeout(id: number): void {
    if (!TimerScheduler.timerIds.has(id)) {
      // 已经触发/清理过，原生 clearTimeout 仍是 no-op，这里避免静默吞错。
      clearTimeout(id);
      return;
    }
    clearTimeout(id);
    TimerScheduler.timerIds.delete(id);
  }

  static setInterval(handler: () => void, periodMs: number): number {
    const id: number = setInterval((): void => {
      try {
        handler();
      } catch (err) {
        // interval 抛错时自动停止，避免静默持续触发同一个失败回调。
        TimerScheduler.clearInterval(id);
        if (err instanceof Error) {
          // eslint-disable-next-line no-console
          console.warn(`[TimerScheduler] setInterval handler threw, auto-stop: ${err.message}`);
        }
      }
    }, periodMs);
    TimerScheduler.timerIds.add(id);
    TimerScheduler.intervalCallbacks.set(id, handler);
    return id;
  }

  static clearInterval(id: number): void {
    if (!TimerScheduler.timerIds.has(id)) {
      clearInterval(id);
      return;
    }
    clearInterval(id);
    TimerScheduler.timerIds.delete(id);
    TimerScheduler.intervalCallbacks.delete(id);
  }

  /**
   * 一次性取消所有未触发的 timer。用于 Ability / Session onDestroy。
   * 调用后所有 setTimeout / setInterval 创建的 id 都会失效。
   */
  static cancelAll(): void {
    TimerScheduler.timerIds.forEach((id: number) => {
      clearTimeout(id);
      clearInterval(id);
    });
    TimerScheduler.timerIds.clear();
    TimerScheduler.intervalCallbacks.clear();
  }

  static getActiveCount(): number {
    return TimerScheduler.timerIds.size;
  }
}

import { PlaylistSnapshot } from './PlaylistSnapshot';

const STORAGE_KEY: string = 'playlist';

export class PlaylistStore {
  static init(snapshot: PlaylistSnapshot = PlaylistSnapshot.empty()): void {
    AppStorage.setOrCreate<PlaylistSnapshot>(STORAGE_KEY, snapshot);
  }

  static get(): PlaylistSnapshot {
    const value: PlaylistSnapshot | undefined = AppStorage.get<PlaylistSnapshot>(STORAGE_KEY);
    if (value === undefined) {
      return PlaylistSnapshot.empty();
    }
    return value;
  }

  /**
   * 发布新快照；revision 变化时写入 AppStorage，否则跳过以减少 @StorageLink 重渲染。
   * items 长度相同且 currentIndex 相同时仍可能内容不同（列表刷新），按 revision 一刀切是安全的：
   * 上游 PlaylistSession 已用 revision 字段做内容变更信号。
   */
  static publish(snapshot: PlaylistSnapshot): void {
    const prev: PlaylistSnapshot | undefined = AppStorage.get<PlaylistSnapshot>(STORAGE_KEY);
    if (prev !== undefined &&
      prev.revision === snapshot.revision &&
      prev.currentIndex === snapshot.currentIndex &&
      prev.items.length === snapshot.items.length) {
      return;
    }
    AppStorage.setOrCreate<PlaylistSnapshot>(STORAGE_KEY, snapshot);
  }
}

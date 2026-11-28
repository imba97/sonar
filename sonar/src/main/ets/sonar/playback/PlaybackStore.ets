import { PlaybackDisplayState, PlaybackMode, PlaybackPhase, PlaybackSnapshot } from './PlaybackSnapshot';

export const PLAYBACK_DISPLAY_KEY: string = 'playbackDisplay';
export const PLAYBACK_MODE_KEY: string = 'playbackMode';
export const PLAYBACK_SNAPSHOT_KEY: string = 'playback';

const TRACK_ID_KEY: string = 'playbackTrackId';
const PHASE_KEY: string = 'playbackPhase';
const SESSION_READY_KEY: string = 'playbackSessionReady';

type PlaybackListener = (snapshot: PlaybackSnapshot) => void;

export class PlaybackStore {
  private static readonly listeners: Set<PlaybackListener> = new Set<PlaybackListener>();

  static subscribe(listener: PlaybackListener): () => void {
    PlaybackStore.listeners.add(listener);
    return (): void => {
      PlaybackStore.listeners.delete(listener);
    };
  }

  static init(snapshot: PlaybackSnapshot = PlaybackSnapshot.idle()): void {
    PlaybackStore.setSessionReady(false);
    PlaybackStore.publish(snapshot);
  }

  static setSessionReady(ready: boolean): void {
    AppStorage.setOrCreate<boolean>(SESSION_READY_KEY, ready);
  }

  static isSessionReady(): boolean {
    const ready: boolean | undefined = AppStorage.get<boolean>(SESSION_READY_KEY);
    return ready === true;
  }

  static get(): PlaybackSnapshot {
    const value: PlaybackSnapshot | undefined = AppStorage.get<PlaybackSnapshot>(PLAYBACK_SNAPSHOT_KEY);
    if (value === undefined) {
      return PlaybackSnapshot.idle();
    }
    return value;
  }

  static publish(snapshot: PlaybackSnapshot): void {
    const previous: PlaybackSnapshot | undefined = AppStorage.get<PlaybackSnapshot>(PLAYBACK_SNAPSHOT_KEY);
    AppStorage.setOrCreate<PlaybackSnapshot>(PLAYBACK_SNAPSHOT_KEY, snapshot);
    const display: PlaybackDisplayState = snapshot.display;
    if (previous?.display !== display) {
      AppStorage.setOrCreate<PlaybackDisplayState>(PLAYBACK_DISPLAY_KEY, display);
      AppStorage.setOrCreate<string>(TRACK_ID_KEY, display.track?.id ?? '');
      AppStorage.setOrCreate<PlaybackPhase>(PHASE_KEY, display.phase);
    }
    if (previous?.mode !== snapshot.mode) {
      AppStorage.setOrCreate<PlaybackMode>(PLAYBACK_MODE_KEY, snapshot.mode);
    }
    PlaybackStore.notify(snapshot);
  }

  private static notify(snapshot: PlaybackSnapshot): void {
    for (const listener of PlaybackStore.listeners) {
      listener(snapshot);
    }
  }
}

export type PlaySinkPhase = 'idle' | 'loading' | 'buffering' | 'playing' | 'paused' | 'stopped' | 'completed' | 'error';

export interface HeldPlayback {
  positionMs: number;
  phase: 'paused' | 'error';
}

export interface AudioRenderSinkListener {
  onPhaseChanged: (phase: PlaySinkPhase) => void;
  onPositionChanged: (positionMs: number) => void;
  onSeekCompleted: (positionMs: number) => void;
  onDurationChanged: (durationMs: number) => void;
  onCompleted: () => void;
  onError: (error: Error) => void;
}

export interface PipelineOrchestratorCallbacks {
  onEnterBuffering(frozenPositionMs: number): void;
  onExitBuffering(): void;
  onPhaseChanged(phase: PlaySinkPhase): void;
  onPositionChanged(positionMs: number): void;
  onSeekCompleted(positionMs: number): void;
  onDurationChanged(durationMs: number): void;
  onCompleted(): void;
  onError(message: string): void;
}

export type SwitchReason = 'probe' | 'track_boundary' | 'request_failure' | 'stream_failure' | 'configuration';
export type ServerReachability = 'probing' | 'reachable' | 'unreachable';

export interface EndpointChangeEvent {
  from: string;
  to: string;
  reason: SwitchReason;
}

export type EndpointChangeListener = (event: EndpointChangeEvent) => void;

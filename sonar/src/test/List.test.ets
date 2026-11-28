import deferredWritesTest from './DeferredWrites.test';
import httpRetryTest from './HttpRetry.test';
import localUnitTest from './LocalUnit.test';
import mediaCacheSnapshotTest from './MediaCacheSnapshot.test';
import offlineAudioChecksTest from './OfflineAudioChecks.test';
import offlinePlaybackTest from './OfflinePlayback.test';
import playbackSelectionTest from './PlaybackSelection.test';
import scrobbleRequestsTest from './ScrobbleRequests.test';

export default function testsuite() {
  localUnitTest();
  deferredWritesTest();
  httpRetryTest();
  mediaCacheSnapshotTest();
  playbackSelectionTest();
  offlinePlaybackTest();
  offlineAudioChecksTest();
  scrobbleRequestsTest();
}

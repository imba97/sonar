import albumDetailsCacheTest from './AlbumDetailsCache.test';
import deferredWritesTest from './DeferredWrites.test';
import httpRetryTest from './HttpRetry.test';
import lanFailoverTest from './LanFailover.test';
import localUnitTest from './LocalUnit.test';
import mediaCacheSnapshotTest from './MediaCacheSnapshot.test';
import offlineAudioChecksTest from './OfflineAudioChecks.test';
import offlinePlaybackTest from './OfflinePlayback.test';
import playbackSelectionTest from './PlaybackSelection.test';
import playbackStallTest from './PlaybackStall.test';
import scrobbleRequestsTest from './ScrobbleRequests.test';

export default function testsuite() {
  localUnitTest();
  deferredWritesTest();
  httpRetryTest();
  lanFailoverTest();
  albumDetailsCacheTest();
  mediaCacheSnapshotTest();
  playbackSelectionTest();
  playbackStallTest();
  offlinePlaybackTest();
  offlineAudioChecksTest();
  scrobbleRequestsTest();
}

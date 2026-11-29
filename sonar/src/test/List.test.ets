import albumDetailsCacheTest from './AlbumDetailsCache.test';
import coverRequestsTest from './CoverRequests.test';
import deferredWritesTest from './DeferredWrites.test';
import httpRetryTest from './HttpRetry.test';
import endpointHealthTest from './EndpointHealth.test';
import localUnitTest from './LocalUnit.test';
import mediaCacheSnapshotTest from './MediaCacheSnapshot.test';
import musicAlbumPagerTest from './MusicAlbumPager.test';
import offlineAudioChecksTest from './OfflineAudioChecks.test';
import offlinePlaybackTest from './OfflinePlayback.test';
import playbackEndpointProbeTest from './PlaybackEndpointProbe.test';
import playbackReportingTest from './PlaybackReporting.test';
import playbackSelectionTest from './PlaybackSelection.test';
import playbackStallTest from './PlaybackStall.test';
import scrobbleRequestsTest from './ScrobbleRequests.test';
import serverConfigQrTest from './ServerConfigQr.test';

export default function testsuite() {
  localUnitTest();
  deferredWritesTest();
  httpRetryTest();
  endpointHealthTest();
  albumDetailsCacheTest();
  coverRequestsTest();
  mediaCacheSnapshotTest();
  musicAlbumPagerTest();
  playbackEndpointProbeTest();
  playbackSelectionTest();
  playbackReportingTest();
  playbackStallTest();
  offlinePlaybackTest();
  offlineAudioChecksTest();
  scrobbleRequestsTest();
  serverConfigQrTest();
}

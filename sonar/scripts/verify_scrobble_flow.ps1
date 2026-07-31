# verify_scrobble_flow.ps1
#
# 用法: pwsh ./scripts/verify_scrobble_flow.ps1 -LogPath <hilog 或 logcat 导出文件>
#
# 关联常量来源（修改后必须同步）:
#   HEARTBEAT_INTERVAL_MS            = 15000   sonar/src/main/ets/sonar/playback/PlaybackSession.ets
#   MIN_SCROBBLE_TRACK_LENGTH_MS     = 30000   sonar/src/main/ets/sonar/playback/PlaybackSession.ets
#   MAX_SCROBBLE_PROGRESS_THRESHOLD_MS = 240000 sonar/src/main/ets/sonar/playback/PlaybackSession.ets
#   HttpProfile.submit readTimeoutMs = 8000    sonar/src/main/ets/sonar/network/transport/HttpProfiles.ets
#
# 日志关键字来源:
#   "scrobble submission id="          SubsonicApi.submitScrobble
#   "scrobble nowPlaying id="          SubsonicApi.reportNowPlaying
#   "scrobble submission coalesced id=" SubsonicApi.submitScrobble (in-flight dedup)
#   "scrobble nowPlaying coalesced id=" SubsonicApi.reportNowPlaying (in-flight dedup)
#   "scrobble skip reason="            PlaybackSession.submitCurrentTrackCompletion
#   "skip submission reason="          SubsonicApi.submitScrobble (threshold)
#   "submission failed ["              SubsonicApi.submitScrobble error path
#   "nowPlaying failed ["              SubsonicApi.reportNowPlaying error path
#   "fallback standard call"           HttpTransport.executeTextRequest fallback

param(
  [Parameter(Mandatory = $true)]
  [string]$LogPath
)

if (-not (Test-Path -Path $LogPath)) {
  Write-Error "Log file not found: $LogPath"
  exit 1
}

$lines = Get-Content -Path $LogPath

$submissionLines = $lines | Where-Object { $_ -match "scrobble submission id=" }
$nowPlayingLines = $lines | Where-Object { $_ -match "scrobble nowPlaying id=" }
$coalescedSubmissionLines = $lines | Where-Object { $_ -match "scrobble submission coalesced id=" }
$coalescedNowPlayingLines = $lines | Where-Object { $_ -match "scrobble nowPlaying coalesced id=" }
$skipLines = $lines | Where-Object { $_ -match "skip submission reason=" }
$sessionSkipLines = $lines | Where-Object { $_ -match "scrobble skip reason=" }
$errorLines = $lines | Where-Object {
  $_ -match "submission failed \[" -or
  $_ -match "nowPlaying failed \[" -or
  $_ -match "fallback standard call"
}

Write-Host "==== SonicAPI Scrobble Verification ===="
Write-Host "Log file:" $LogPath
Write-Host "Now Playing count:" $nowPlayingLines.Count
Write-Host "Submission count:" $submissionLines.Count
Write-Host "Coalesced submission count (in-flight dedup hit):" $coalescedSubmissionLines.Count
Write-Host "Coalesced nowPlaying count (in-flight dedup hit):" $coalescedNowPlayingLines.Count
Write-Host "Threshold skip count:" $skipLines.Count
Write-Host "Session dedup skip count:" $sessionSkipLines.Count
Write-Host "Error count:" $errorLines.Count
Write-Host ""

Write-Host "---- Last 10 Now Playing ----"
$nowPlayingLines | Select-Object -Last 10 | ForEach-Object { Write-Host $_ }
Write-Host ""

Write-Host "---- Last 10 Submission ----"
$submissionLines | Select-Object -Last 10 | ForEach-Object { Write-Host $_ }
Write-Host ""

Write-Host "---- Last 10 Coalesced (In-flight Dedup) ----"
$combined = @($coalescedSubmissionLines) + @($coalescedNowPlayingLines)
$combined | Select-Object -Last 10 | ForEach-Object { Write-Host $_ }
Write-Host ""

Write-Host "---- Last 10 Skipped (Threshold) ----"
$skipLines | Select-Object -Last 10 | ForEach-Object { Write-Host $_ }
Write-Host ""

Write-Host "---- Last 10 Skipped (Session Dedup) ----"
$sessionSkipLines | Select-Object -Last 10 | ForEach-Object { Write-Host $_ }
Write-Host ""

if ($errorLines.Count -gt 0) {
  Write-Host "---- Last 20 Errors ----"
  $errorLines | Select-Object -Last 20 | ForEach-Object { Write-Host $_ }
  Write-Host ""
}

Write-Host "==== Expected checks ===="
Write-Host "1) submission log time should look like current epoch ms"
Write-Host "2) nowPlaying should include positionSec when progress > 0"
Write-Host "3) short/low-progress tracks should appear in skip submission logs"
Write-Host "4) no repeated auth/network/server errors in normal playback"
Write-Host "5) coalesced lines indicate the in-flight dedup is firing (expected during switch races)"
Write-Host "6) session dedup skip lines indicate PlaybackSession-level dedup is firing (expected when release/completed race)"

# AVMutableComposition Audio Dropout — iOS 26 Regression (Streaming Only)

## Summary

When a **streaming** `AVURLAsset` (progressive-download MP4) is wrapped in an `AVMutableComposition`
by inserting its video and audio tracks individually, the audio silently drops out
during playback on iOS 26. The video continues to play normally.

This does **NOT** occur with local/downloaded assets — only streaming ones.

All observable properties report healthy values during the dropout:

- `AVPlayer.rate` = 1.0
- `AVPlayer.timeControlStatus` = `.playing`
- `AVPlayerItem.tracks` audio track `isEnabled` = `true`
- `AVAudioSession.category` = `.playback`
- `AVAudioSession.isOtherAudioPlaying` = `false`
- `AVPlayerItem.errorLog()` = no errors
- No `AVAudioSession` interruption notifications

Playing the **same** streaming `AVURLAsset` directly (without wrapping in a
composition) works correctly with full audio.

## Steps to Reproduce

1. Open the project and run on an **iOS 26 device** (physical device recommended).
2. The default URL points to an Apple-hosted WWDC session video (progressive MP4).
   You can also paste any other progressive-download MP4 URL.
3. Leave the **"Use AVMutableComposition"** toggle **ON**.
4. Tap **"Load & Play"**.
5. Observe: **video plays but audio is silent** (or drops out shortly after starting).
6. Turn the toggle **OFF**.
7. Tap **"Load & Play"** again.
8. Observe: **video plays with audio working correctly**.

## What the Code Does

The composition path loads a streaming `AVURLAsset`, then creates an
`AVMutableComposition` and inserts one video track and one audio track from that
asset (using the full duration — no trimming). This is a standard pattern documented
by Apple for media editing workflows.

```swift
let asset = AVURLAsset(url: streamingURL)
let videoTrack = try await asset.loadTracks(withMediaType: .video).first!
let audioTrack = try await asset.loadTracks(withMediaType: .audio).first!
let duration = try await asset.load(.duration)

let composition = AVMutableComposition()
let fullRange = CMTimeRange(start: .zero, end: duration)

let compVideoTrack = composition.addMutableTrack(withMediaType: .video, ...)
try compVideoTrack.insertTimeRange(fullRange, of: videoTrack, at: .zero)

let compAudioTrack = composition.addMutableTrack(withMediaType: .audio, ...)
try compAudioTrack.insertTimeRange(fullRange, of: audioTrack, at: .zero)

let playerItem = AVPlayerItem(asset: composition.copy() as! AVComposition)
player.replaceCurrentItem(with: playerItem)
player.play()  // Video plays, audio is SILENT
```

The non-composition path plays the same streaming `AVURLAsset` directly:

```swift
let playerItem = AVPlayerItem(asset: asset)
player.replaceCurrentItem(with: playerItem)
player.play()  // Both video and audio work correctly
```

## Key Observation

The same `AVMutableComposition` pattern works correctly with local files. The bug
is specific to the combination of:

1. **Streaming** progressive-download MP4 asset (not local file)
2. Wrapping in `AVMutableComposition`

## Expected Results

Audio should play normally when using `AVMutableComposition` with a streaming
source, as it does on iOS 18.x.

## Actual Results

Audio silently fails. No errors are reported through any AVFoundation API.
Console `[HealthCheck]` logs confirm all observable properties report healthy values.

## Impact

Any app that uses `AVMutableComposition` for trimming, combining, or editing
streaming media will experience silent audio failures on iOS 26. This is a common
pattern for:

- Video players that trim streaming content
- Media players that overlay subtitles via composition
- Playlist players that combine streaming segments
- Any app that composes tracks from a streaming source

## Environment

- iOS 26.0 / 26.1 beta
- Xcode 26 beta
- Physical device (iPhone)
- This did NOT occur on iOS 18.x with the same code.

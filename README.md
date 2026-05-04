# AVMutableComposition + HTTP/2 Audio Dropout — iOS 26 Regression

## Summary

When a streaming `AVURLAsset` served over **HTTP/2** is wrapped in an
`AVMutableComposition`, the audio silently drops out on iOS 26. The same file
served over HTTP/1.1 works correctly. The video continues normally in all cases.

Playing the **same** HTTP/2 `AVURLAsset` directly (without wrapping in a
composition) works correctly with full audio. The bug is specific to
`AVMutableComposition`'s HTTP/2 data pipeline.

All observable properties report healthy values during the dropout:

- `AVPlayer.rate` = 1.0
- `AVPlayer.timeControlStatus` = `.playing`
- `AVPlayerItem.tracks` audio track `isEnabled` = `true`
- `AVAudioSession.category` = `.playback`
- `AVPlayerItem.errorLog()` = no errors
- No `AVAudioSession` interruption notifications

## Conditions

The trigger is **HTTP/2 + AVMutableComposition**. Tested across multiple CDN
vendors with the same result:

| URL | CDN | HTTP | Composition | Audio |
| --- | --- | --- | --- | --- |
| `cdn.plyr.io/...` | Cloudflare | **HTTP/2** | Yes | ❌ **Silent** |
| `devstreaming-cdn.apple.com/...` | Apple TS | HTTP/1.1 | Yes | ✅ Works |
| `cdn.plyr.io/...` | Cloudflare | HTTP/2 | No (direct) | ✅ Works |
| (download first, then compose) | Local file | N/A | Yes | ✅ Works |

CDN vendor does not matter — the trigger is HTTP/2. Any HTTP/2 source
reproduces the bug; any HTTP/1.1 source works correctly.

## Steps to Reproduce

1. Open attached project, run on an **iOS 26 physical device** (not Simulator).
2. Select **"Composition (streaming)"** mode, tap **"Load & Play"**.
3. Observe: **video plays for a while and then audio becomes silent** while the video keeps playing.
4. Select **"Direct"** mode, tap **"Load & Play"** — audio works.
5. Select **"Composition (download first)"** — audio works (same bytes, local file).
6. (Optional) Replace URL with an HTTP/1.1 URL — composition audio works.

## What the Code Does

```swift
// Load a streaming asset
let asset = AVURLAsset(url: cdnURL)
let videoTrack = try await asset.loadTracks(withMediaType: .video).first!
let audioTrack = try await asset.loadTracks(withMediaType: .audio).first!
let duration = try await asset.load(.duration)

// Create a no-op composition (identical content, full range)
let composition = AVMutableComposition()
let fullRange = CMTimeRange(start: .zero, end: duration)

let compVideoTrack = composition.addMutableTrack(withMediaType: .video, ...)
try compVideoTrack.insertTimeRange(fullRange, of: videoTrack, at: .zero)

let compAudioTrack = composition.addMutableTrack(withMediaType: .audio, ...)
try compAudioTrack.insertTimeRange(fullRange, of: audioTrack, at: .zero)

// Play — video works, audio is SILENT with certain CDNs
let playerItem = AVPlayerItem(asset: composition.copy() as! AVComposition)
player.replaceCurrentItem(with: playerItem)
player.play()
```

Playing the same asset directly works:

```swift
let playerItem = AVPlayerItem(asset: asset)
player.replaceCurrentItem(with: playerItem)
player.play()  // Both video and audio work correctly
```

## Expected Results

Audio should play normally when using `AVMutableComposition` with any streaming
source, as it does on iOS 18.x. The CDN serving the content should not matter.

## Actual Results

Audio silently fails after a while for any HTTP/2 streaming source when played
through `AVMutableComposition`. All observable properties (`rate`,
`timeControlStatus`, track `isEnabled`, `AVAudioSession`) report healthy values.
No errors logged.

The same code works correctly on iOS 18.x with both HTTP/1.1 and HTTP/2.

## Root Cause

The bug is triggered by `AVMutableComposition` + **HTTP/2** on iOS 26. The same
file served via HTTP/1.1 works correctly through a composition.
Served via HTTP/2, the composition's audio track silently fails.

Direct `AVPlayer` playback handles HTTP/2 correctly — the regression is specific
to `AVMutableComposition`'s internal HTTP data pipeline when multiplexing range
requests over HTTP/2.

## Impact

Any app that uses `AVMutableComposition` with streaming content served over
HTTP/2 will experience silent audio failures on iOS 26. As HTTP/2 is now the
default for most CDNs, this affects a wide range of apps. Common use cases:

- Video players that trim streaming content
- Media players with subtitle overlay via composition
- Playlist players that combine streaming segments
- Any app that composes tracks from a streaming source

## Environment

- iOS 26.0 / 26.1 / 26.4.2
- Xcode 26.4.1
- **Physical device only** — does not reproduce on Simulator
- iPhone 15 Pro, iPad M2 9.7"
- Works correctly on iOS 18.x with identical code and URLs

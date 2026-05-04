import AVFoundation
import Combine

/// Demonstrates the AVMutableComposition audio dropout bug on iOS 26.
///
/// When a **streaming** AVURLAsset (containing both audio and video tracks) is
/// wrapped in an AVMutableComposition by inserting its tracks individually, the
/// audio silently drops out during playback. All observable properties report
/// healthy values — the audio pipeline simply fails to produce output.
///
/// Playing the same streaming AVURLAsset directly (without wrapping it in a
/// composition) works correctly with no audio issues.
///
/// This bug does NOT occur with local/downloaded assets — only streaming ones.
@MainActor
final class CompositionPlayer: ObservableObject {

    let player = AVPlayer()

    @Published var statusText = "Idle"
    @Published var isPlaying = false
    @Published var useComposition = true
    @Published var usePreciseTiming = true
    @Published var useCustomHeaders = true
    /// Must be a progressive-download MP4 URL (not HLS .m3u8).
    /// HLS streams don't expose individual tracks via loadTracks(withMediaType:).
    /// The bug occurs when streaming a progressive-download MP4 via AVMutableComposition.
    @Published var videoURLString = "https://devstreaming-cdn.apple.com/videos/wwdc/2022/110379/3/072CE81E-54AA-400F-82CC-3667BB3549E1/downloads/wwdc2022-110379_sd.mp4"

    private var cancellables = Set<AnyCancellable>()
    private var timeObserver: Any?

    init() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                let statusName = switch status {
                case .paused: "paused"
                case .waitingToPlayAtSpecifiedRate: "waiting"
                case .playing: "playing"
                @unknown default: "unknown"
                }
                let reason = self.player.reasonForWaitingToPlay?.rawValue ?? "none"
                self.statusText = "Status: \(statusName) | Rate: \(self.player.rate) | Wait: \(reason)"
            }
            .store(in: &cancellables)
    }

    func loadAndPlay() async {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            statusText = "Audio session error: \(error.localizedDescription)"
            return
        }

        guard let url = URL(string: videoURLString) else {
            statusText = "Error: Invalid URL"
            return
        }

        statusText = "Loading streaming asset…"

        // Match the real-world app configuration:
        // 1. PreferPreciseDurationAndTiming forces precise duration loading
        // 2. Custom HTTP headers via the private AVURLAssetHTTPHeaderFieldsKey
        var options: [String: Any] = [:]
        if usePreciseTiming {
            options[AVURLAssetPreferPreciseDurationAndTimingKey] = true
        }
        if useCustomHeaders {
            options["AVURLAssetHTTPHeaderFieldsKey"] = ["User-Agent": "TestApp/1.0"]
        }
        let asset = AVURLAsset(url: url, options: options)

        do {
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let duration = try await asset.load(.duration)

            guard let videoTrack = videoTracks.first, let audioTrack = audioTracks.first else {
                statusText = "Error: Could not find video or audio tracks"
                return
            }

            statusText = "Tracks loaded (video: 1, audio: 1, duration: \(CMTimeGetSeconds(duration).formatted(.number.precision(.fractionLength(1))))s)"

            let assetToPlay: AVAsset

            if useComposition {
                // BUG PATH: Create an AVMutableComposition with the same audio + video tracks.
                // This is a no-op trim (0 to full duration) — identical content, but wrapped
                // in a composition. On iOS 26, this causes audio to silently drop out
                // for STREAMING assets.
                let composition = AVMutableComposition()
                let fullRange = CMTimeRange(start: .zero, end: duration)

                if let compVideoTrack = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) {
                    try compVideoTrack.insertTimeRange(fullRange, of: videoTrack, at: .zero)
                }

                if let compAudioTrack = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) {
                    try compAudioTrack.insertTimeRange(fullRange, of: audioTrack, at: .zero)
                }

                assetToPlay = composition.copy() as! AVComposition
                statusText = "▶ Streaming via AVMutableComposition (BUG — audio may drop)"
            } else {
                // WORKING PATH: Play the streaming asset directly.
                assetToPlay = asset
                statusText = "▶ Streaming original AVURLAsset directly (works correctly)"
            }

            let playerItem = AVPlayerItem(asset: assetToPlay)
            player.replaceCurrentItem(with: playerItem)
            player.play()
            isPlaying = true

            startHealthCheck()

        } catch {
            statusText = "Load error: \(error.localizedDescription)"
        }
    }

    func togglePlayPause() {
        if player.rate > 0 {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    // MARK: - Periodic health check (logs to console)

    private func startHealthCheck() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }

        var lastCheckTime = Date.distantPast

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1.0 / 30.0, preferredTimescale: CMTimeScale(NSEC_PER_SEC)),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }

            let now = Date()
            guard now.timeIntervalSince(lastCheckTime) >= 5.0 else { return }
            lastCheckTime = now

            let audioSession = AVAudioSession.sharedInstance()
            let tracks = self.player.currentItem?.tracks ?? []
            let audioTracks = tracks.filter { $0.assetTrack?.mediaType == .audio }
            let audioEnabled = audioTracks.map { "enabled=\($0.isEnabled)" }.joined(separator: ", ")

            let isComp = self.player.currentItem?.asset is AVComposition
            print("""
            [HealthCheck] time=\(CMTimeGetSeconds(time).formatted(.number.precision(.fractionLength(1))))s \
            rate=\(self.player.rate) \
            timeCtrl=\(self.player.timeControlStatus.rawValue) \
            isComposition=\(isComp) \
            audioTracks=[\(audioEnabled)] \
            volume=\(audioSession.outputVolume) \
            category=\(audioSession.category.rawValue)
            """)
        }
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
    }
}

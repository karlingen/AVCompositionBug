import AVFoundation
import Combine

/// Three playback modes to isolate the bug.
enum PlaybackMode: String, CaseIterable, Identifiable {
    /// Play the streaming URL directly — no composition. Audio works.
    case direct = "Direct (no composition)"
    /// Wrap the streaming URL in an AVMutableComposition. Audio drops on iOS 26.
    case streamingComposition = "Composition (streaming)"
    /// Download the file first, then wrap in an AVMutableComposition. Audio works.
    /// This proves the bytes are identical — the bug is in how AVMutableComposition
    /// handles the HTTP transport layer, not the file content.
    case downloadThenCompose = "Composition (download first)"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .direct: "Stream without composition — audio works ✅"
        case .streamingComposition: "Stream through composition — audio drops ❌"
        case .downloadThenCompose: "Same bytes + same composition, local file — audio works ✅"
        }
    }
}

/// Demonstrates the AVMutableComposition audio dropout bug on iOS 26.
///
/// When a streaming AVURLAsset served over HTTP/2 is wrapped in an
/// AVMutableComposition, the audio silently drops out. The same file served
/// over HTTP/1.1 works correctly. Three playback modes let you compare:
///
/// 1. **Direct** — stream without composition → audio works
/// 2. **Composition (streaming)** — stream through composition → audio drops ❌
/// 3. **Composition (download first)** — download same URL, compose locally → audio works ✅
///
/// Mode 3 is the key proof: same bytes, same composition code, but the file is
/// local instead of streaming. This proves the bug is in AVMutableComposition's
/// HTTP/2 data pipeline on iOS 26, not in the CDN or the file content.
@MainActor
final class CompositionPlayer: ObservableObject {

    let player = AVPlayer()

    @Published var statusText = "Idle"
    @Published var isPlaying = false
    @Published var isLoading = false
    @Published var playbackMode: PlaybackMode = .streamingComposition
    @Published var videoURLString = "https://cdn.plyr.io/static/demo/View_From_A_Blue_Moon_Trailer-1080p.mp4"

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
        isLoading = true
        defer { isLoading = false }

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

        do {
            let asset: AVURLAsset

            if playbackMode == .downloadThenCompose {
                // Download the remote file to a local temp file first.
                // Progress updates are yielded via AsyncStream so the main actor
                // can process them while the download is in flight.
                statusText = "Starting download…"
                var localURL: URL?
                for await progress in Self.downloadWithProgress(url) {
                    switch progress {
                    case .downloading(let bytes, let total):
                        let downloadedMB = String(format: "%.1f", Double(bytes) / 1_000_000)
                        if total > 0 {
                            let totalMB = String(format: "%.1f", Double(total) / 1_000_000)
                            let pct = Int(Double(bytes) / Double(total) * 100)
                            statusText = "Downloading… \(downloadedMB)/\(totalMB) MB (\(pct)%)"
                        } else {
                            statusText = "Downloading… \(downloadedMB) MB"
                        }
                    case .completed(let fileURL):
                        localURL = fileURL
                    case .failed(let error):
                        throw error
                    }
                }
                guard let localURL else {
                    statusText = "Error: Download produced no file"
                    return
                }
                statusText = "Downloaded. Loading local asset…"
                asset = AVURLAsset(url: localURL)
            } else {
                statusText = "Loading streaming asset…"
                asset = AVURLAsset(url: url)
            }

            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let duration = try await asset.load(.duration)

            guard let videoTrack = videoTracks.first, let audioTrack = audioTracks.first else {
                statusText = "Error: Could not find video or audio tracks"
                return
            }

            let durationStr = CMTimeGetSeconds(duration).formatted(.number.precision(.fractionLength(1)))
            let assetToPlay: AVAsset

            switch playbackMode {
            case .direct:
                // Play the streaming URL directly — no composition involved.
                assetToPlay = asset
                statusText = "▶ Direct streaming — no composition (\(durationStr)s)"

            case .streamingComposition:
                // BUG PATH: Wrap the streaming asset in an AVMutableComposition.
                // Even a no-op composition (full range, no trimming) causes audio
                // to silently drop for assets served by certain CDNs on iOS 26.
                assetToPlay = try buildComposition(videoTrack: videoTrack, audioTrack: audioTrack, duration: duration)
                statusText = "▶ Streaming composition — audio may drop (\(durationStr)s)"

            case .downloadThenCompose:
                // PROOF: Same bytes, same composition code, but from a local file.
                // Audio works — proving the bug is in the HTTP transport layer.
                assetToPlay = try buildComposition(videoTrack: videoTrack, audioTrack: audioTrack, duration: duration)
                statusText = "▶ Downloaded + composed locally — audio works (\(durationStr)s)"
            }

            let playerItem = AVPlayerItem(asset: assetToPlay)
            player.replaceCurrentItem(with: playerItem)
            player.play()
            isPlaying = true

            startHealthCheck()

        } catch {
            statusText = "Error: \(error.localizedDescription)"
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

    // MARK: - Composition builder

    private func buildComposition(videoTrack: AVAssetTrack, audioTrack: AVAssetTrack, duration: CMTime) throws -> AVComposition {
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

        return composition.copy() as! AVComposition
    }

    // MARK: - Download helper

    private enum DownloadProgress {
        case downloading(bytesWritten: Int64, totalBytes: Int64)
        case completed(URL)
        case failed(Error)
    }

    /// Downloads a remote URL and yields progress events via AsyncStream.
    /// This is nonisolated so the URLSession delegate callbacks can feed
    /// the stream without blocking the main actor.
    private nonisolated static func downloadWithProgress(_ remoteURL: URL) -> AsyncStream<DownloadProgress> {
        AsyncStream { continuation in
            let delegate = DownloadProgressDelegate(
                onProgress: { bytesWritten, totalBytes in
                    continuation.yield(.downloading(bytesWritten: bytesWritten, totalBytes: totalBytes))
                },
                onComplete: { result in
                    switch result {
                    case .success(let url):
                        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("downloaded_video.mp4")
                        try? FileManager.default.removeItem(at: destination)
                        do {
                            try FileManager.default.moveItem(at: url, to: destination)
                            continuation.yield(.completed(destination))
                        } catch {
                            continuation.yield(.failed(error))
                        }
                    case .failure(let error):
                        continuation.yield(.failed(error))
                    }
                    continuation.finish()
                }
            )
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            // Hold a strong reference to delegate via the continuation's onTermination
            continuation.onTermination = { _ in
                session.invalidateAndCancel()
                _ = delegate
            }
            session.downloadTask(with: remoteURL).resume()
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
            let isLocal = !(self.player.currentItem?.asset is AVURLAsset && !((self.player.currentItem?.asset as? AVURLAsset)?.url.isFileURL ?? true))
            print("""
            [HealthCheck] time=\(CMTimeGetSeconds(time).formatted(.number.precision(.fractionLength(1))))s \
            rate=\(self.player.rate) \
            timeCtrl=\(self.player.timeControlStatus.rawValue) \
            isComposition=\(isComp) \
            isLocal=\(isLocal) \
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

// MARK: - Download progress delegate

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate {
    let onProgress: (_ bytesWritten: Int64, _ totalBytes: Int64) -> Void
    let onComplete: (Result<URL, Error>) -> Void

    init(onProgress: @escaping (_ bytesWritten: Int64, _ totalBytes: Int64) -> Void,
         onComplete: @escaping (Result<URL, Error>) -> Void) {
        self.onProgress = onProgress
        self.onComplete = onComplete
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Copy to a safe location before the system deletes the temp file
        let safeCopy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        do {
            try FileManager.default.copyItem(at: location, to: safeCopy)
            onComplete(.success(safeCopy))
        } catch {
            onComplete(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            onComplete(.failure(error))
        }
    }
}

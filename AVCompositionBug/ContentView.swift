import SwiftUI
import AVKit

struct ContentView: View {
    @StateObject private var compositionPlayer = CompositionPlayer()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("AVMutableComposition Audio Bug")
                    .font(.headline)

                Text("iOS 26 regression: wrapping a **streaming** video in an AVMutableComposition causes audio to silently drop out. Local/downloaded videos are unaffected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                // Video player
                VideoPlayer(player: compositionPlayer.player)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                // Status
                Text(compositionPlayer.statusText)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                // Streaming URL
                VStack(alignment: .leading, spacing: 4) {
                    Text("Streaming URL")
                        .font(.caption.bold())
                    TextField("Enter streaming video URL", text: $compositionPlayer.videoURLString)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                .padding(.horizontal)

                // Toggles
                VStack(spacing: 12) {
                    Toggle(isOn: $compositionPlayer.useComposition) {
                        VStack(alignment: .leading) {
                            Text("Use AVMutableComposition")
                                .font(.subheadline.bold())
                            Text(compositionPlayer.useComposition
                                 ? "Tracks inserted into composition"
                                 : "Original AVURLAsset played directly")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: $compositionPlayer.usePreciseTiming) {
                        VStack(alignment: .leading) {
                            Text("PreferPreciseDurationAndTiming")
                                .font(.subheadline.bold())
                            Text("AVURLAssetPreferPreciseDurationAndTimingKey")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: $compositionPlayer.useCustomHeaders) {
                        VStack(alignment: .leading) {
                            Text("Custom HTTP Headers")
                                .font(.subheadline.bold())
                            Text("AVURLAssetHTTPHeaderFieldsKey (private API)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal)

                // Controls
                HStack(spacing: 16) {
                    Button {
                        Task {
                            await compositionPlayer.loadAndPlay()
                        }
                    } label: {
                        Label("Load & Play", systemImage: "play.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        compositionPlayer.togglePlayPause()
                    } label: {
                        Label(
                            compositionPlayer.isPlaying ? "Pause" : "Resume",
                            systemImage: compositionPlayer.isPlaying ? "pause.fill" : "play.fill"
                        )
                    }
                    .buttonStyle(.bordered)
                }

                Text("""
                Steps to reproduce:
                1. Enter a progressive-download MP4 URL (default: Apple WWDC video)
                2. Enable "Use AVMutableComposition" toggle
                3. Tap "Load & Play" — audio drops out
                4. Disable toggle, tap "Load & Play" again — audio works
                
                Note: Bug only occurs with streaming (remote) MP4 assets.
                Local/downloaded files play fine through a composition.
                HLS (.m3u8) URLs will not work — use progressive MP4.
                
                Check console for [HealthCheck] logs confirming all observable properties report healthy during the dropout.
                """)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding()
                    .background(.quaternary)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal)
            }
            .padding(.vertical)
        }
    }
}

#Preview {
    ContentView()
}

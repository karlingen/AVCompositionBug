import SwiftUI
import AVKit

struct ContentView: View {
    @StateObject private var compositionPlayer = CompositionPlayer()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("AVMutableComposition Audio Bug")
                    .font(.headline)

                Text("iOS 26 regression: wrapping a streaming video from certain CDNs in an AVMutableComposition causes audio to silently drop out.")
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

                // Playback mode picker
                VStack(alignment: .leading, spacing: 8) {
                    Text("Playback Mode")
                        .font(.caption.bold())
                    ForEach(PlaybackMode.allCases) { mode in
                        Button {
                            compositionPlayer.playbackMode = mode
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.rawValue)
                                        .font(.subheadline)
                                    Text(mode.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if compositionPlayer.playbackMode == mode {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.blue)
                                }
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(compositionPlayer.playbackMode == mode ? Color.blue.opacity(0.1) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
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
                        if compositionPlayer.isLoading {
                            ProgressView()
                                .controlSize(.small)
                            Text("Loading…")
                        } else {
                            Label("Load & Play", systemImage: "play.circle.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(compositionPlayer.isLoading)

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
                Test all three modes with "Load & Play":
                
                1. "Composition (streaming)" — audio drops ❌
                2. "Direct" — same URL, no composition — audio works ✅
                3. "Composition (download first)" — same bytes, same composition code, downloaded first — audio works ✅
                
                Mode 3 is the key proof: the file content is identical. The only difference is that the asset is loaded from a local file instead of a remote URL. This proves the bug is in AVMutableComposition's HTTP data pipeline.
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

import AppKit
import SwiftUI

let nowPlayingCoverSpace = "nowPlayingCoverSpace"

struct ContentSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

struct NowPlayingPageCoverFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// Invisible well in the split column. The actual cover is drawn by the root
/// `NowPlayingCoverLayer`, so it can fly above both containers without clipping.
struct NowPlayingPageCoverAnchor: View {
    var reportsFrame: Bool = true

    var body: some View {
        Color.clear
            .background {
                GeometryReader { proxy in
                    if reportsFrame {
                        Color.clear.preference(
                            key: NowPlayingPageCoverFrameKey.self,
                            value: proxy.frame(in: .named(nowPlayingCoverSpace))
                        )
                    }
                }
            }
    }
}

/// One cover, one animatable slot frame. Moving between the bar and split-page
/// rectangles is a normal SwiftUI frame/position animation, so the image stays
/// solid during the flight instead of crossfading between two matched views.
struct NowPlayingCoverLayer: View {
    let frame: CGRect

    @EnvironmentObject private var playbackManager: PlaybackManager

    @State private var image: NSImage?

    var body: some View {
        Group {
            if frame.width > 0, playbackManager.nowPlayingSource != nil {
                cover
            }
        }
        .onAppear {
            loadImage()
        }
        .onChange(of: playbackManager.nowPlayingSource?.id) { _, _ in
            loadImage()
        }
    }

    private var cover: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.18))
                    .overlay(
                        Image(systemName: Icons.musicNote)
                            .font(.system(size: frame.width * 0.28, weight: .light))
                            .foregroundColor(.secondary)
                    )
            }
        }
        .frame(width: frame.width, height: frame.height)
        .clipShape(RoundedRectangle(
            cornerRadius: min(12, frame.width * 0.07),
            style: .continuous
        ))
        .shadow(
            color: .black.opacity(0.4),
            radius: 24 * (frame.width / 460),
            x: 0,
            y: 12 * (frame.width / 460)
        )
        .position(x: frame.midX, y: frame.midY)
    }

    private func loadImage() {
        image = NowPlayingArtwork.image(for: playbackManager.nowPlayingSource)
    }
}

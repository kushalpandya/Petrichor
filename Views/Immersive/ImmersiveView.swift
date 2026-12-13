//
// ImmersiveView
//
// An immersive mode showing now playing view along with ability to show
// current playback queue or lyrics on the side.
// Presented as an in-window overlay (a ZStack layer in ContentView) that
// covers the entire main window edge-to-edge.
//

import SwiftUI
import AppKit

enum ImmersivePanel: String {
    case none
    case queue
    case lyrics
}

let immersivePanelStateKey = "immersivePanelState"

/// How the now-playing page arranges the artwork/controls and lyrics.
enum NowPlayingLyricsLayout: String, CaseIterable, Identifiable {
    /// Artwork and transport on the left, lyrics on the right. The page fills the
    /// window and the player bar is hidden while this mode is active.
    case split
    /// Lyrics take the full width; artwork and transport live in the player bar.
    case fullWidth

    var id: String { rawValue }
}

let immersiveLyricsLayoutStateKey = "immersiveLyricsLayout"

private struct ImmersiveLayout {
    let scale: CGFloat
    let padding: CGFloat
    let spacing: CGFloat
    let blockWidth: CGFloat
    let artSide: CGFloat
    let blockHeight: CGFloat

    var titleFontSize: CGFloat { 22 * scale }
    var artistFontSize: CGFloat { 16 * scale }
    var titleSpacing: CGFloat { 6 * scale }
    var columnSpacing: CGFloat { 20 * scale }
    var controlsSpacing: CGFloat { 16 * scale }
    var controlsScale: CGFloat { min(scale, 2.0) }
    var lyricsFontSize: CGFloat { 20 * scale }
    var cornerRadius: CGFloat { 12 * scale }
    var headerHorizontalPadding: CGFloat { 16 * scale }
    var headerVerticalPadding: CGFloat { 14 * scale }
    var headerSpacing: CGFloat { 12 * scale }
    var headerTitleFontSize: CGFloat { 15 * scale }
    var headerCaptionFontSize: CGFloat { 12 * scale }
    var headerIconSize: CGFloat { 13 * scale }
}

struct ImmersiveView: View {
    @EnvironmentObject var playbackManager: PlaybackManager
    @EnvironmentObject var playlistManager: PlaylistManager

    /// Owned by ContentView; the close button / Esc set this false to dismiss.
    @Binding var isPresented: Bool

    @Environment(\.colorScheme)
    private var colorScheme

    @AppStorage("useArtworkColors")
    private var useArtworkColors = true
    @AppStorage("tintPlaybackControls")
    private var tintPlaybackControls = true
    @AppStorage("tintNowPlayingBackground")
    private var tintNowPlayingBackground = true

    @AppStorage(immersivePanelStateKey)
    private var panel: ImmersivePanel = .none
    @AppStorage(immersiveLyricsLayoutStateKey)
    private var lyricsLayout: NowPlayingLyricsLayout = .split
    @State private var gradientColors: [Color] = []

    // Cached alongside gradientColors so the ~10 text/border call sites read a
    // stored value instead of re-deriving luminance on every body evaluation.
    @State private var adaptiveText: Color = .white
    @State private var showingClearConfirmation = false
    @State private var isAnimatingLayout = false

    // Gates the gradient crossfade so the first (seeded) gradient appears instantly
    // and slides up with the view, rather than fading in independently. Later track
    // changes do crossfade.
    @State private var didAppear = false

    /// Artwork/gradient/adaptive color are seeded from ContentView so they're present
    /// on the very first frame; otherwise they'd populate in `onAppear` (after
    /// insertion) and pop/fade in while the view is sliding up.
    private let drawsBackground: Bool

    init(
        isPresented: Binding<Bool>,
        gradient: [Color],
        isDarkMode: Bool,
        drawsBackground: Bool = true
    ) {
        _isPresented = isPresented
        _gradientColors = State(initialValue: gradient)
        _adaptiveText = State(initialValue: Self.adaptiveTextColor(for: gradient, isDark: isDarkMode))
        self.drawsBackground = drawsBackground
    }

    private var hasCurrentTrack: Bool {
        playbackManager.currentTrack != nil
    }

    private var hasStation: Bool { playbackManager.hasStation }

    private var effectivePanel: ImmersivePanel {
        if panel == .queue && !playbackManager.canShowCompactPlaybackQueue { return .none }
        return hasStation && panel == .lyrics ? .none : panel
    }

    private var showsLyricsSurface: Bool {
        guard !hasStation else { return false }
        return lyricsLayout == .fullWidth || effectivePanel == .lyrics
    }

    private var showsFullWidthButton: Bool {
        hasCurrentTrack && !hasStation && showsLyricsSurface
    }

    private var controlsUseArtworkTint: Bool {
        useArtworkColors && tintPlaybackControls
    }

    private var backgroundUsesArtwork: Bool {
        useArtworkColors && tintNowPlayingBackground
    }

    private var artworkTint: Color {
        NowPlayingArtwork.tint(for: playbackManager.nowPlayingSource, useArtworkTint: controlsUseArtworkTint)
    }

    /// Whether the immersive background reads as dark: the gradient (under its scrim)
    /// when tinting is on, or the plain window background's appearance when it's off.
    /// Drives both the adaptive text and whether the tinted controls brighten/deepen.
    private var backgroundIsDark: Bool {
        Self.backgroundIsDark(for: gradientColors, isDark: colorScheme == .dark)
    }

    /// Legible, mode-adjusted dominant color for the secondary controls, brightened or
    /// deepened to match the actual background rather than always assuming dark.
    private var controlColor: Color {
        NowPlayingArtwork.controlColor(
            for: playbackManager.nowPlayingSource,
            useArtworkTint: controlsUseArtworkTint,
            isDarkBackground: backgroundIsDark
        )
    }

    /// Prev/next icon color: the artwork control color when tinting is on, otherwise
    /// the adaptive neutral so it stays legible on the plain window background.
    private var transportColor: Color {
        controlsUseArtworkTint ? controlColor : adaptiveText
    }

    /// Whether the background reads as dark: with no gradient (tinting off) the plain
    /// window background follows the appearance; otherwise it's the gradient's average
    /// luminance under the 0.25 black scrim.
    private static func backgroundIsDark(for gradient: [Color], isDark: Bool) -> Bool {
        guard !gradient.isEmpty else { return isDark }
        // The background draws a 0.25 black scrim, so scale luminance by 0.75.
        let average = gradient.reduce(CGFloat(0)) { $0 + NowPlayingArtwork.luminance(of: $1) * 0.75 } / CGFloat(gradient.count)
        return average <= 0.55
    }

    /// White or black foreground, whichever stays legible against the background.
    private static func adaptiveTextColor(for gradient: [Color], isDark: Bool) -> Color {
        backgroundIsDark(for: gradient, isDark: isDark) ? .white : .black
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if drawsBackground {
                    background
                }
                content(in: geo)
                floatingToolbar
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // Split mode fills the whole window (the player bar is hidden). Full-width
        // lyrics stop above the player bar, which carries the artwork and transport.
        .ignoresSafeArea(edges: lyricsLayout == .fullWidth ? .top : .all)
        .background(escapeKeyCatcher)
        .onExitCommand { close() }
        .onAppear {
            // Artwork/gradient/adaptive color are already seeded via init. Open the
            // gradient-crossfade gate after the first frame so subsequent track
            // changes crossfade while the initial gradient slid in untouched.
            DispatchQueue.main.async { didAppear = true }
            beginLayoutAnimation()
        }
        .onChange(of: playbackManager.nowPlayingSource?.id) {
            updateGradientColors()
        }
        .onChange(of: colorScheme) {
            updateGradientColors()
        }
        .onChange(of: backgroundUsesArtwork) {
            updateGradientColors()
        }
        .onChange(of: playbackManager.hasPlayableContent) { _, hasPlayableContent in
            if !hasPlayableContent { close() }
        }
        .clearQueueConfirmation(isPresented: $showingClearConfirmation) {
            playlistManager.clearQueue()
        }
    }

    // MARK: - Background

    private var background: some View {
        ZStack {
            if !gradientColors.isEmpty {
                Color.black

                GradientBackground(colors: gradientColors)
                    .animation(didAppear ? .easeInOut(duration: AnimationDuration.standardDuration) : nil, value: gradientColors)

                // A uniform dark scrim keeps the light transport controls, title, and
                // panel chrome legible over the artwork gradient.
                Color.black.opacity(0.25)
            } else {
                // Tinting off: match the app's standard window background rather than a
                // forced dark backdrop; the controls/text adapt via `adaptiveText`.
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .ignoresSafeArea(edges: lyricsLayout == .fullWidth ? .top : .all)
    }

    // MARK: - Content

    private func content(in geo: GeometryProxy) -> some View {
        let layout = makeLayout(for: geo.size)
        let size = geo.size
        let isFull = lyricsLayout == .fullWidth && !hasStation
        let showsLyrics = showsLyricsSurface
        let showsQueue = !isFull && effectivePanel == .queue
        let panelVisible = !isFull && effectivePanel != .none
        let contentWidth = layout.blockWidth + (panelVisible ? layout.spacing + layout.blockWidth : 0)
        let startX = (size.width - contentWidth) / 2
        let panelCenterX = startX + layout.blockWidth + layout.spacing + layout.blockWidth / 2

        // Keep the hidden split column at the exact split-page position in full
        // width. The transport/title then only fade; they no longer slide or
        // shrink on their way to the centre.
        let columnPanelVisible = effectivePanel != .none
        let columnContentWidth = layout.blockWidth
            + (columnPanelVisible ? layout.spacing + layout.blockWidth : 0)
        let columnStartX = (size.width - columnContentWidth) / 2
        let columnCenter = CGPoint(
            x: columnStartX + layout.blockWidth / 2,
            y: size.height / 2
        )

        let splitLyricsRect = CGRect(
            x: panelCenterX - layout.blockWidth / 2,
            y: (size.height - layout.blockHeight) / 2,
            width: layout.blockWidth,
            height: layout.blockHeight
        )
        let lyricsRect = isFull ? CGRect(origin: .zero, size: size) : splitLyricsRect

        // Render the lyrics at the full-width type size and scale the split panel
        // down by the inverse ratio. One view identity therefore moves between the
        // panel and the full-width column while growing, instead of cross-fading
        // between two differently sized copies.
        let fullFontSize = layout.lyricsFontSize * 1.5
        let splitScale = layout.lyricsFontSize / fullFontSize
        let visualScale = isFull ? 1 : splitScale
        let maxContentWidth = min(
            760 * layout.scale,
            max(320, size.width - layout.padding * 2)
        )

        return ZStack {
            nowPlayingColumn(layout: layout)
                .frame(width: layout.blockWidth, height: layout.blockHeight)
                .opacity(isFull ? 0 : 1)
                .allowsHitTesting(!isFull)
                .position(x: columnCenter.x, y: columnCenter.y)

            if showsQueue {
                panelBox(layout: layout)
                    .frame(width: layout.blockWidth, height: layout.blockHeight)
                    .position(x: panelCenterX, y: size.height / 2)
                    .transition(.opacity)
            }

            if showsLyrics {
                TrackLyricsContent(
                    fontSize: fullFontSize,
                    activeColor: adaptiveText,
                    inactiveColor: adaptiveText.opacity(0.55),
                    alignment: .leading,
                    blurInactiveLines: !isAnimatingLayout,
                    isSuspended: isAnimatingLayout,
                    maxContentWidth: maxContentWidth,
                    horizontalPadding: layout.padding,
                    layoutToken: isFull ? 1 : 0
                )
                .frame(
                    width: max(1, lyricsRect.width / visualScale),
                    height: max(1, lyricsRect.height / visualScale)
                )
                .scaleEffect(visualScale, anchor: .center)
                .frame(width: max(1, lyricsRect.width), height: max(1, lyricsRect.height))
                .clipped()
                .position(x: lyricsRect.midX, y: lyricsRect.midY)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: NowPlayingTransition.chrome), value: lyricsLayout)
        .animation(.easeInOut(duration: AnimationDuration.standardDuration), value: effectivePanel)
    }

    private func makeLayout(for size: CGSize) -> ImmersiveLayout {
        // Change the value `20.0` to anything between 0 to 100 to adjust scaling %
        let scale = max(0.8, min(min(size.width / 1440, size.height / 900) * (1 - 15.0 / 100), 2.4))
        let padding = 40 * scale
        let spacing = 100 * scale
        let maxBlockWidth = max(220, (size.width - (padding * 2) - spacing) / 2)
        let blockWidth = max(220, min(460 * scale, maxBlockWidth))
        let reservedHeight = 176 * scale
        let artSide = max(140, min(blockWidth, size.height - (padding * 2) - reservedHeight))
        let blockHeight = artSide + reservedHeight

        return ImmersiveLayout(
            scale: scale,
            padding: padding,
            spacing: spacing,
            blockWidth: blockWidth,
            artSide: artSide,
            blockHeight: blockHeight
        )
    }

    private func nowPlayingColumn(layout: ImmersiveLayout) -> some View {
        VStack(spacing: layout.columnSpacing) {
            artworkView(side: layout.artSide)

            VStack(spacing: layout.titleSpacing) {
                Text(playbackManager.nowPlayingSource?.title ?? String(localized: "Not Playing"))
                    .font(.system(size: layout.titleFontSize, weight: .semibold))
                    .foregroundColor(adaptiveText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(playbackManager.nowPlayingSource?.subtitle ?? "")
                    .font(.system(size: layout.artistFontSize))
                    .foregroundColor(adaptiveText.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: layout.artSide)

            VStack(spacing: layout.controlsSpacing) {
                NowPlayingControlsView(
                    tint: artworkTint,
                    accent: controlColor,
                    transport: transportColor,
                    neutral: adaptiveText,
                    scale: layout.controlsScale
                )
                PlayerProgressBar(
                    accent: controlColor,
                    neutral: adaptiveText,
                    scale: layout.controlsScale,
                    compactStreamIndicator: true
                )
                .frame(height: 14 * layout.controlsScale)
            }
            .frame(width: layout.artSide)
        }
        .frame(width: layout.blockWidth, height: layout.blockHeight)
    }

    private func artworkView(side: CGFloat) -> some View {
        NowPlayingPageCoverAnchor(reportsFrame: lyricsLayout == .split)
            .frame(width: side, height: side)
    }

    // MARK: - Panel Box

    private func panelBox(layout: ImmersiveLayout) -> some View {
        VStack(spacing: 0) {
            // Lyrics don't need a header; the queue keeps its count / clear action.
            if effectivePanel == .queue {
                panelHeader(layout: layout)
                Divider()
                    .background(adaptiveText)
                    .opacity(0.2)
            }
            panelContent(layout: layout)
        }
        .background(Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                .stroke(adaptiveText.opacity(0.15), lineWidth: 0)
        )
    }

    @ViewBuilder
    private func panelContent(layout: ImmersiveLayout) -> some View {
        switch effectivePanel {
        case .queue:
            PlayQueueContent(
                accentColor: artworkTint,
                primaryTextColor: adaptiveText,
                secondaryTextColor: adaptiveText.opacity(0.6),
                scale: layout.scale
            )
        case .lyrics:
            TrackLyricsContent(
                fontSize: layout.lyricsFontSize,
                activeColor: adaptiveText,
                inactiveColor: adaptiveText.opacity(0.55),
                alignment: .leading
            )
        case .none:
            EmptyView()
        }
    }

    // Only rendered for the queue panel (lyrics shows no header), so it's queue-specific.
    private func panelHeader(layout: ImmersiveLayout) -> some View {
        HStack(spacing: layout.headerSpacing) {
            Text("Play Queue")
                .font(.system(size: layout.headerTitleFontSize, weight: .semibold))
                .foregroundColor(adaptiveText)

            Spacer()

            Text("\(playlistManager.currentQueue.count) tracks")
                .font(.system(size: layout.headerCaptionFontSize))
                .foregroundColor(adaptiveText.opacity(0.6))

            if !playlistManager.currentQueue.isEmpty {
                Button {
                    showingClearConfirmation = true
                } label: {
                    Image(systemName: Icons.trash)
                        .font(.system(size: layout.headerIconSize))
                        .foregroundColor(adaptiveText.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Clear Queue")
            }
        }
        .padding(.horizontal, layout.headerHorizontalPadding)
        .padding(.vertical, layout.headerVerticalPadding)
    }

    // MARK: - Floating Toolbar

    private var floatingToolbar: some View {
        HStack(spacing: 4) {
            PanelToolbarButton(
                isActive: lyricsLayout == .split && effectivePanel == .queue,
                isEnabled: playbackManager.canShowCompactPlaybackQueue,
                activeTint: artworkTint,
                activeHelp: String(localized: "Hide Queue"),
                inactiveHelp: String(localized: "Show Queue"),
                action: { toggle(.queue) },
                label: {
                    Image(systemName: Icons.queueList)
                        .font(.system(size: 13))
                }
            )

            PanelToolbarButton(
                isActive: lyricsLayout == .fullWidth || effectivePanel == .lyrics,
                isEnabled: hasCurrentTrack && !hasStation,
                activeTint: artworkTint,
                activeHelp: lyricsLayout == .fullWidth
                    ? String(localized: "Exit Full-Width Lyrics")
                    : String(localized: "Hide Lyrics"),
                inactiveHelp: String(localized: "Show Lyrics"),
                action: { toggle(.lyrics) },
                label: {
                    Image(Icons.customLyrics)
                }
            )

            if showsFullWidthButton {
                PanelToolbarButton(
                    isActive: lyricsLayout == .fullWidth,
                    isEnabled: true,
                    activeTint: artworkTint,
                    activeHelp: String(localized: "Exit Full-Width Lyrics"),
                    inactiveHelp: String(localized: "Full-Width Lyrics"),
                    action: { toggleFullWidth() },
                    label: {
                        Image(systemName: lyricsLayout == .fullWidth
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .medium))
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }

            Divider()
                .frame(height: 16)

            PanelToolbarButton(
                isActive: false,
                isEnabled: true,
                activeTint: artworkTint,
                activeHelp: String(localized: "Close Immersive Mode"),
                inactiveHelp: String(localized: "Close Immersive Mode"),
                action: { close() },
                label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                }
            )
        }
        .padding(6)
        .floatingControlClusterBackground()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(16)
        .animation(.easeInOut(duration: AnimationDuration.standardDuration), value: showsFullWidthButton)
    }

    // MARK: - Esc handling

    /// A zero-size hidden button bound to Esc. `onExitCommand` alone can miss the
    /// key when focus sits elsewhere in the overlay, so this guarantees the first
    /// Esc closes immersive mode. Once closed, a subsequent Esc is left to the
    /// system (e.g. to exit native fullscreen).
    private var escapeKeyCatcher: some View {
        Button(action: { close() }, label: { EmptyView() })
            .keyboardShortcut(.cancelAction)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }

    // MARK: - Actions

    private func beginLayoutAnimation() {
        isAnimatingLayout = true
        DispatchQueue.main.asyncAfter(deadline: .now() + NowPlayingTransition.layoutSettle) {
            isAnimatingLayout = false
        }
    }

    private func toggle(_ target: ImmersivePanel) {
        // Leaving full width also animates the player bar back in; match that longer
        // transition so the page and the bar do not move on different clocks.
        let leavingFullWidth = lyricsLayout == .fullWidth
        let duration = leavingFullWidth ? NowPlayingTransition.chrome : AnimationDuration.standardDuration
        if leavingFullWidth {
            MainWindowFrameKeeper.capture()
            beginLayoutAnimation()
        }
        withAnimation(.easeInOut(duration: duration)) {
            if leavingFullWidth {
                // The queue/lyrics controls need the split layout; leaving full
                // width also brings the artwork/transport back into the page.
                lyricsLayout = .split
                panel = target
            } else {
                panel = (panel == target) ? .none : target
            }
        }
        if leavingFullWidth {
            MainWindowFrameKeeper.restoreIfNeeded(after: NowPlayingTransition.reveal)
        }
    }

    private func toggleFullWidth() {
        MainWindowFrameKeeper.capture()
        beginLayoutAnimation()
        withAnimation(.easeInOut(duration: NowPlayingTransition.chrome)) {
            lyricsLayout = lyricsLayout == .fullWidth ? .split : .fullWidth
            // Coming back to split should always land on the lyrics panel.
            panel = .lyrics
        }
        MainWindowFrameKeeper.restoreIfNeeded(after: NowPlayingTransition.reveal)
    }

    private func close() {
        // ContentView's binding owns the reverse reveal animation and the page
        // removal timing.
        isPresented = false
    }

    // MARK: - Helpers

    private func updateGradientColors() {
        gradientColors = NowPlayingArtwork.gradient(
            for: playbackManager.nowPlayingSource,
            isDark: colorScheme == .dark,
            enabled: backgroundUsesArtwork
        )
        adaptiveText = Self.adaptiveTextColor(for: gradientColors, isDark: colorScheme == .dark)
    }
}

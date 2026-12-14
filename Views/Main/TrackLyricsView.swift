import Combine
import SwiftUI

/// Horizontal alignment for lyric rows. The full-width and split now-playing
/// layouts use leading rows; the compact sidebar/mini-player hosts keep centered.
enum LyricsTextAlignment: String, CaseIterable, Identifiable {
    case leading
    case center

    var id: String { rawValue }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        }
    }
}

struct TrackLyricsView: View {
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TrackLyricsContent(blurInactiveLines: false)
        }
    }

    // MARK: - Header
    private var header: some View {
        ListHeader(opaque: true) {
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Image(systemName: Icons.xmarkCircleFill)
                        .font(.system(size: 16))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)

                Text("Lyrics")
                    .headerTitleStyle()
            }
            Spacer()
        }
    }
}

// MARK: - Lyrics Content (header-less, reusable)

/// The lyrics display (loading / empty / synced scroll) without any header
/// chrome, so it can be hosted inside a custom shell (e.g. the mini player) as
/// well as the main TrackLyricsView. Self-manages loading and line sync.
struct TrackLyricsContent: View {
    /// Font size for lyric lines. Larger hosts (e.g. immersive mode) pass a bigger
    /// value; defaults preserve the compact main-window / mini-player sizing.
    var fontSize: CGFloat = 14
    /// Color for the active (or, for untimed lyrics, every) line.
    var activeColor: Color = .primary
    /// Color for inactive lines.
    var inactiveColor: Color = .secondary
    /// Row alignment. The now-playing page uses leading; compact hosts center.
    var alignment: LyricsTextAlignment = .center
    /// The main-window sidebar keeps every line crisp; the now-playing page blurs
    /// lines with their distance from the active one.
    var blurInactiveLines: Bool = true
    /// Paused for the short split/full-width layout animation so the 20 Hz clock
    /// does not compete with the cover/lyrics movement.
    var isSuspended: Bool = false
    /// Optional maximum width for the lyric column (used by full-width lyrics).
    var maxContentWidth: CGFloat?
    /// Horizontal inset around the lyric column.
    var horizontalPadding: CGFloat = 20
    /// Changes when the host animates the lyric frame. Re-centres the active line
    /// after the new frame has settled without resetting the view's state.
    var layoutToken: Int = 0

    @EnvironmentObject var libraryManager: LibraryManager
    @EnvironmentObject var playbackManager: PlaybackManager
    @ObservedObject private var lyricsStore = LyricsStore.shared

    @State private var lyricLines: [LyricLine] = []
    @State private var isLoading = true
    @State private var fetchFailed = false
    @State private var currentLineIndex: Int = -1
    @State private var hasTimedLyrics: Bool = false
    @State private var isUserScrolling = false
    @State private var userScrollResumeWork: DispatchWorkItem?

    /// 20 Hz local playhead. The published `currentTime` only ticks twice a second
    /// while lyrics are visible, which left the highlight visibly behind the vocal;
    /// reading the engine's live position on a short timer removes that lag without
    /// republishing progress at 20 Hz (the progress bar keeps its own cadence).
    @State private var lyricClock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    private var currentTrack: Track? {
        playbackManager.currentTrack
    }

    private var translationFontSize: CGFloat {
        max(11, fontSize * 0.72)
    }

    var body: some View {
        Group {
            if isLoading {
                loadingView
            } else if lyricLines.isEmpty {
                emptyLyricsView
            } else {
                lyricsContent
            }
        }
        .onAppear {
            loadLyricsForCurrentTrack()
            // Keep the progress bar's fine cadence while lyrics are on screen; the
            // lyric rows themselves now use `lyricClock` below.
            playbackManager.setFineProgressSampling(true)
        }
        .onDisappear {
            playbackManager.setFineProgressSampling(false)
        }
        .onChange(of: playbackManager.currentTrack?.id) { _, _ in
            loadLyricsForCurrentTrack()
        }
        // Paused / restored-position updates still arrive here. While playing, the
        // 20 Hz engine clock below is the source of truth; the published value can be
        // up to 500 ms stale and would briefly revert a line that just advanced.
        .onReceive(playbackManager.playbackProgressState.$currentTime) { newTime in
            guard !isSuspended, !playbackManager.isPlaying else { return }
            updateCurrentLine(for: newTime)
        }
        // While playing, poll the engine clock at 20 Hz so line changes land on the
        // timestamp instead of waiting for the next 500 ms progress publication.
        .onReceive(lyricClock) { _ in
            guard !isSuspended, playbackManager.isPlaying else { return }
            updateCurrentLine(for: playbackManager.actualCurrentTime)
        }
        .onChange(of: isSuspended) { _, suspended in
            guard !suspended else { return }
            updateCurrentLine(for: playbackManager.actualCurrentTime)
        }
        .onChange(of: playbackManager.isPlaying) { _, isPlaying in
            guard !isPlaying else { return }
            updateCurrentLine(for: playbackManager.currentTime)
        }
        .onReceive(lyricsStore.$cached) { lyrics in
            guard let lyrics, currentTrack?.id == lyrics.trackId else { return }
            apply(lyrics)
        }
    }

    // MARK: - Loading View
    private var loadingView: some View {
        VStack(spacing: 12) {
            ForEach([170.0, 130.0, 190.0, 110.0], id: \.self) { width in
                Capsule()
                    .fill(inactiveColor)
                    .frame(width: width, height: 13)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A gently pulsing skeleton of lyric lines. PhaseAnimator loops on its own
        // while visible (no extra @State) and restarts each time loading reappears.
        .phaseAnimator(
            [0.3, 0.7],
            content: { view, opacity in
                view.opacity(opacity)
            },
            animation: { _ in .easeInOut(duration: 0.85) }
        )
        .accessibilityLabel("Loading lyrics")
    }

    // MARK: - Empty Lyrics View
    private var emptyLyricsView: some View {
        VStack(spacing: 16) {
            Image(Icons.customLyrics)
                .font(.system(size: 48))
                .foregroundColor(activeColor)

            Text("No Lyrics Available")
                .font(.headline)
                .foregroundColor(activeColor)

            if fetchFailed {
                Button {
                    loadLyricsForCurrentTrack(forceReload: true)
                } label: {
                    Label("Retry", systemImage: Icons.arrowClockwise)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Lyrics Content with Conditional Synced Highlight
    private var lyricsContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: alignment.horizontalAlignment, spacing: fontSize * 0.9) {
                    ForEach(Array(lyricLines.enumerated()), id: \.offset) { index, line in
                        lyricRow(index: index, line: line)
                    }
                }
                .padding(.vertical, 20)
                .frame(maxWidth: maxContentWidth ?? .infinity)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, horizontalPadding)
                .textSelection(.enabled)
            }
            .scrollIndicators(.never)
            .onAppear {
                scrollToCurrentLine(proxy, animated: false)
            }
            .onChange(of: lyricLines.count) { _, _ in
                // The active index is usually set in `apply` after the array lands;
                // hop once so the first frame is already scrolled to the right line.
                DispatchQueue.main.async {
                    scrollToCurrentLine(proxy, animated: false)
                }
            }
            .onChange(of: currentLineIndex) { _, newIndex in
                guard !isUserScrolling, hasTimedLyrics, newIndex >= 0 else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
            .onChange(of: maxContentWidth) { _, _ in
                guard !isUserScrolling else { return }
                DispatchQueue.main.async {
                    scrollToCurrentLine(proxy, animated: false)
                }
            }
            .onChange(of: layoutToken) { _, _ in
                // Wait for the split/full-width frame animation to settle, then
                // bring the active line back to the centre of the new frame.
                guard !isUserScrolling else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + NowPlayingTransition.lyricCentering) {
                    guard !isUserScrolling else { return }
                    scrollToCurrentLine(proxy, animated: true)
                }
            }
            .onScrollPhaseChange { _, phase in
                handleScrollPhase(phase, proxy: proxy)
            }
            .onDisappear {
                userScrollResumeWork?.cancel()
            }
        }
    }

    private func lyricRow(index: Int, line: LyricLine) -> some View {
        let isActive = hasTimedLyrics && currentLineIndex == index
        let lyricText = line.text.isEmpty ? " " : line.text

        return VStack(alignment: alignment.horizontalAlignment, spacing: max(2, fontSize * 0.2)) {
            // Crossfade the regular and bold copies in place so changing weight never
            // reflows the row. The translation below stays a single lightweight text.
            ZStack {
                Text(lyricText)
                    .font(.system(size: fontSize))
                    .foregroundColor(inactiveColor)
                    .opacity(isActive ? 0.0 : 1.0)
                    .accessibilityHidden(true)

                Text(lyricText)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundColor(activeColor)
                    .opacity(isActive ? 1.0 : 0.0)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .multilineTextAlignment(alignment.textAlignment)
            .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)

            if let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: translationFontSize))
                    .foregroundColor(isActive ? activeColor.opacity(0.85) : inactiveColor)
                    .multilineTextAlignment(alignment.textAlignment)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
                    .allowsHitTesting(false)
            }
        }
        .lineSpacing(4)
        .padding(.vertical, 1)
        .blur(radius: blurRadius(for: index))
        .animation(.easeOut(duration: LyricsAnimation.lineChange), value: currentLineIndex)
        // Do not animate blur removal while the page is resizing: the per-row
        // blur transition is the expensive part of a split/full-width toggle.
        .animation(isSuspended ? nil : .easeOut(duration: 0.2), value: blurInactiveLines)
        .animation(.easeOut(duration: 0.2), value: isUserScrolling)
        .animation(.easeOut(duration: LyricsAnimation.activeLineHighlight), value: isActive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(for: line))
        .id(index)
    }

    /// Non-active lines blur progressively with their distance from the line
    /// currently being sung. Untimed lyrics stay sharp.
    private func blurRadius(for index: Int) -> CGFloat {
        guard blurInactiveLines, !isUserScrolling, hasTimedLyrics, currentLineIndex >= 0 else {
            return 0
        }
        let distance = abs(index - currentLineIndex)
        return min(4.5, CGFloat(distance) * 0.75)
    }

    private func accessibilityLabel(for line: LyricLine) -> String {
        guard let translation = line.translation, !translation.isEmpty else {
            return line.text
        }
        return "\(line.text), \(translation)"
    }

    /// While the user is browsing lyrics, keep the rows sharp and let their
    /// scroll position win. When they stop, resume the auto-scroll after a short
    /// idle and turn the distance blur back on with it.
    private func handleScrollPhase(_ phase: ScrollPhase, proxy: ScrollViewProxy) {
        switch phase {
        case .tracking, .interacting, .decelerating:
            isUserScrolling = true
            scheduleAutoScrollResume(proxy)
        case .idle:
            if isUserScrolling {
                scheduleAutoScrollResume(proxy)
            }
        case .animating:
            break
        @unknown default:
            break
        }
    }

    private func scheduleAutoScrollResume(_ proxy: ScrollViewProxy) {
        userScrollResumeWork?.cancel()
        let work = DispatchWorkItem {
            guard isUserScrolling else { return }
            isUserScrolling = false
            scrollToCurrentLine(proxy, animated: true)
        }
        userScrollResumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func scrollToCurrentLine(_ proxy: ScrollViewProxy, animated: Bool) {
        guard hasTimedLyrics, currentLineIndex >= 0 else { return }
        if animated {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                proxy.scrollTo(currentLineIndex, anchor: .center)
            }
        } else {
            proxy.scrollTo(currentLineIndex, anchor: .center)
        }
    }

    // MARK: - Helper Methods

    private func loadLyricsForCurrentTrack(forceReload: Bool = false) {
        guard let track = currentTrack else {
            lyricLines = []
            isLoading = false
            fetchFailed = false
            return
        }

        currentLineIndex = -1
        let loadedTrackId = track.id

        if !forceReload, let cached = LyricsStore.shared.cachedLyrics(for: loadedTrackId) {
            apply(cached)
            return
        }

        isLoading = true
        lyricLines = []
        fetchFailed = false
        hasTimedLyrics = false   // Reset until we know

        Task {
            do {
                // Shared cache + single-flight: concurrent lyrics views (main window,
                // mini player, immersive) for the same track load only once.
                let result = try await LyricsStore.shared.lyrics(
                    for: track,
                    using: libraryManager.databaseManager.dbQueue,
                    databaseManager: libraryManager.databaseManager,
                    forceReload: forceReload
                )

                await MainActor.run {
                    guard currentTrack?.id == loadedTrackId else { return }
                    apply(result)
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard currentTrack?.id == loadedTrackId else { return }
                    lyricLines = []
                    hasTimedLyrics = false
                    isLoading = false
                    fetchFailed = true
                }
            }
        }
    }

    private func apply(_ lyrics: LyricsStore.Lyrics) {
        lyricLines = lyrics.lines
        hasTimedLyrics = lyrics.hasTimed
        isLoading = false
        fetchFailed = false
        currentLineIndex = -1
        updateCurrentLine(for: playbackManager.actualCurrentTime)
    }

    /// Determine the current lyric line based on playback time.
    ///
    /// Uses the last line whose start time has passed rather than requiring the
    /// playhead to be inside `startTime..<endTime`. That keeps the current line
    /// highlighted through instrumental gaps and avoids a one-frame flicker to -1
    /// between lines.
    private func updateCurrentLine(for time: TimeInterval) {
        guard hasTimedLyrics, !lyricLines.isEmpty else { return }

        let newIndex = lastLineIndex(at: time)
        if newIndex != currentLineIndex {
            currentLineIndex = newIndex
        }
    }

    private func lastLineIndex(at time: TimeInterval) -> Int {
        var low = 0
        var high = lyricLines.count - 1
        var result = -1

        while low <= high {
            let middle = (low + high) / 2
            if lyricLines[middle].startTime <= time {
                result = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }

        return result
    }
}

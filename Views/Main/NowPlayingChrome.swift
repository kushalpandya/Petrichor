//
// NowPlayingChrome
//
// Now-playing page composition and player-bar chrome for ContentView.
//

import SwiftUI

extension ContentView {
    var nowPlayingPage: some View {
        // The artwork surface is a background of the main VStack. Keeping the
        // GeometryReader in the background preserves the window's content size
        // (windowResizability(.contentSize)); a root GeometryReader would collapse it.
        VStack(spacing: 0) {
            if !isImmersiveActive {
                Divider()
            }
            // Main content + the now-playing page. The player bar stays a sibling
            // below the page so full-width lyrics can hand the artwork/transport
            // back to it; in split mode the bar collapses and the page fills the
            // whole window.
            ZStack {
                mainContentArea
                    .opacity(1 - nowPlayingReveal)
                    .allowsHitTesting(!isImmersiveActive)

                if isImmersiveActive {
                    ImmersiveView(
                        isPresented: Binding(
                            get: { isImmersiveActive },
                            set: { isPresented in
                                if isPresented {
                                    openImmersive()
                                } else {
                                    closeImmersive()
                                }
                            }
                        ),
                        gradient: nowPlayingGradient,
                        isDarkMode: colorScheme == .dark,
                        drawsBackground: false
                    )
                    .opacity(nowPlayingReveal)
                    .zIndex(1)
                }
            }

            playerControls
                .frame(height: playerBarHeight, alignment: .bottom)
                .clipped()
                .opacity(playerBarHeight > 0.5 ? 1 : 0)
                .allowsHitTesting(playerBarHeight > 0.5)
                .animation(.easeInOut(duration: NowPlayingTransition.chrome), value: playerBarHeight)
                .animation(.easeInOut(duration: NowPlayingTransition.chrome), value: libraryManager.folders.isEmpty)
        }
        .background {
            GeometryReader { geo in
                nowPlayingSurface(in: geo.size)
                    .preference(key: ContentSizePreferenceKey.self, value: geo.size)
            }
        }
        .coordinateSpace(name: nowPlayingCoverSpace)
        .onPreferenceChange(ContentSizePreferenceKey.self) { size in
            barCoverFrame = finalBarCoverFrame(for: size)
            if !isCoverOnPage, !isCoverAnimating {
                displayedCoverFrame = barCoverFrame
            }
        }
        .onPreferenceChange(NowPlayingPageCoverFrameKey.self) { frame in
            guard frame.width > 0 else { return }
            pageCoverFrame = frame
            if pendingPageCoverPlacement {
                pendingPageCoverPlacement = false
                animateCover(to: frame, isPage: true)
            } else if isCoverOnPage, !isCoverAnimating {
                displayedCoverFrame = frame
            }
        }
        .overlay(alignment: .topLeading) {
            NowPlayingCoverLayer(frame: displayedCoverFrame)
                .opacity(coverOpacity)
                .allowsHitTesting(false)
        }
        .onChange(of: nowPlayingLyricsLayout) { _, layout in
            guard isImmersiveActive else { return }
            pendingPageCoverPlacement = false
            let targetIsPage = layout == .split
            let targetFrame = targetIsPage ? pageCoverFrame : barCoverFrame
            guard targetFrame.width > 0 else { return }

            // Full-width <-> split never moves the cover. Fade the current slot out,
            // swap the slot while invisible, then fade in at the destination. This
            // gives the cover a transition without a flight or a second ghost cover.
            isCoverOnPage = targetIsPage
            coverFadeGeneration += 1
            let generation = coverFadeGeneration
            withAnimation(.easeOut(duration: NowPlayingTransition.coverFadeOut)) {
                coverOpacity = 0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + NowPlayingTransition.coverFadeOut) {
                guard generation == coverFadeGeneration else { return }
                displayedCoverFrame = targetFrame
                withAnimation(.easeIn(duration: NowPlayingTransition.coverFadeIn)) {
                    coverOpacity = 1
                }
            }
        }
    }

    /// Opens the now-playing page. The toolbar is hidden before the page is inserted
    /// so the page lays out at its final size; otherwise hiding it after the slide
    /// animation visibly reflows the lyrics.
    func openImmersive() {
        guard !isImmersiveActive else { return }
        MainWindowFrameKeeper.capture()
        let window = WindowManager.shared.mainWindow
        immersiveToolbarWasVisible = window?.toolbar?.isVisible ?? true
        if let window, immersiveToolbarWasVisible {
            TitlebarTransition.fadeOutToolbar(in: window)
            // Let the content area settle at its no-toolbar height before the page
            // measures the cover; otherwise the titlebar transition shifts the
            // split cover target by half the toolbar delta.
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.superview?.layoutSubtreeIfNeeded()
        }

        isClosingNowPlaying = false
        pendingPageCoverPlacement = false
        if nowPlayingLyricsLayout == .split {
            if pageCoverFrame.width > 0 {
                animateCover(to: pageCoverFrame, isPage: true)
            } else {
                pendingPageCoverPlacement = true
            }
        } else {
            isCoverOnPage = false
            displayedCoverFrame = barCoverFrame
        }
        nowPlayingReveal = 0
        isImmersiveActive = true
        withAnimation(.easeInOut(duration: NowPlayingTransition.reveal)) {
            nowPlayingReveal = 1
        }
        MainWindowFrameKeeper.restoreIfNeeded(after: NowPlayingTransition.layoutSettle)
    }

    func closeImmersive() {
        guard isImmersiveActive, !isClosingNowPlaying else { return }
        pendingPageCoverPlacement = false
        if isCoverOnPage {
            animateCover(to: barCoverFrame, isPage: false)
        }
        isClosingNowPlaying = true
        MainWindowFrameKeeper.capture()
        withAnimation(.easeInOut(duration: NowPlayingTransition.reveal)) {
            nowPlayingReveal = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + NowPlayingTransition.reveal) {
            guard isImmersiveActive, nowPlayingReveal == 0 else { return }
            isImmersiveActive = false
            isClosingNowPlaying = false
            MainWindowFrameKeeper.restoreIfNeeded(after: 0.05)
        }
    }

    // MARK: - View Components

    @ViewBuilder var mainContentArea: some View {
        if libraryManager.isInitialLibraryScanBlocking {
            NoMusicEmptyStateView(context: .localLibrary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !libraryManager.isLocalLibraryReady
                    && radioManager.stations.isEmpty
                    && !radioManager.hasStoredStations
                    && !radioManager.hasLoadedStations {
            ActivityAnimation(size: .large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !libraryManager.isLocalLibraryReady
                    && radioManager.stations.isEmpty
                    && !radioManager.hasStoredStations {
            NoMusicEmptyStateView(context: .onboarding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PersistentSplitView(
                left: {
                    leftSidebar
                },
                center: {
                    sectionContent
                },
                right: {
                    sidePanel
                }
            )
            .frame(minHeight: 0, maxHeight: .infinity)
        }
    }

    @ViewBuilder var leftSidebar: some View {
        ZStack {
            HomeSidebarView(selectedItem: $selectedHomeSidebarItem)
                .opacity(selectedTab == .home ? 1 : 0)
                .allowsHitTesting(selectedTab == .home)

            if selectedTab == .library {
                if libraryManager.hasLocalMusic {
                    LibraryTypeSidebarView(selectedFilterType: $libraryFilterType)
                } else {
                    emptyLocalLibrarySidebar(title: String(localized: "Library"))
                }
            }

            if selectedTab == .playlists {
                PlaylistSidebarView(selectedPlaylist: $selectedPlaylist)
            }

            if selectedTab == .folders {
                if libraryManager.isLocalLibraryReady {
                    FoldersSidebarView(selectedNode: $selectedFolderNode)
                } else {
                    emptyLocalLibrarySidebar(title: String(localized: "Folders"))
                }
            }
        }
    }

    func emptyLocalLibrarySidebar(title: String) -> some View {
        VStack(spacing: 0) {
            ListHeader(opaque: true) {
                Text(title).headerTitleStyle()
                Spacer()
            }
            Divider()
            Spacer()
        }
    }

    var sectionContent: some View {
        ZStack {
            // HomeView is always in the hierarchy and merely opacity-gated, so it gets no
            // appear/disappear callbacks on tab switches.
            HomeView(
                selectedSidebarItem: $selectedHomeSidebarItem,
                isActiveTab: selectedTab == .home
            )
                .opacity(selectedTab == .home ? 1 : 0)
                .allowsHitTesting(selectedTab == .home)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if selectedTab == .library {
                LibraryView(
                    selectedFilterType: $libraryFilterType,
                    selectedFilterItem: $libraryFilterItem,
                    pendingSelection: $libraryPendingSelection,
                    cachedFilteredTracks: $libraryCachedTracks,
                    filteredItems: $libraryFilteredItems,
                    selectedSidebarItem: $librarySelectedSidebarItem,
                    pendingFilter: $pendingLibraryFilter
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if selectedTab == .playlists {
                PlaylistsView(selectedPlaylist: $selectedPlaylist)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if selectedTab == .folders && showFoldersTab {
                FoldersView(selectedFolderNode: $selectedFolderNode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder var sidePanel: some View {
        switch rightSidebarContent {
        case .queue:
            PlayQueueView(showingQueue: Binding(
                get: { rightSidebarContent == .queue },
                set: { if !$0 { rightSidebarContent = .none } }
            ))
            .background(.ultraThinMaterial)
        case .trackDetail(let track):
            TrackDetailView(track: track) {
                rightSidebarContent = .none
            }
        case .lyrics:
            TrackLyricsView {
                rightSidebarContent = .none
            }
            .background(.ultraThinMaterial)
        case .none:
            EmptyView()
        }
    }

    /// The bar is visible in the normal window and in full-width lyrics, but hidden
    /// in the split page where the artwork and transport live inside the page.
    var showsPlayerBar: Bool {
        !isImmersiveActive || (nowPlayingLyricsLayout == .fullWidth && playbackManager.currentTrack != nil)
    }

    /// Split mode's bar shrinks as the now-playing surface grows; full-width mode
    /// keeps the bar at its normal height.
    var playerBarHeight: CGFloat {
        if isImmersiveActive,
           nowPlayingLyricsLayout == .split,
           playbackManager.currentTrack != nil {
            return PlayerBarLayout.height * (1 - nowPlayingReveal)
        }
        return showsPlayerBar ? PlayerBarLayout.height : 0
    }

    var nowPlayingGradient: [Color] {
        NowPlayingArtwork.gradient(
            for: playbackManager.nowPlayingSource,
            isDark: colorScheme == .dark,
            enabled: useArtworkColors && tintNowPlayingBackground
        )
    }

    /// Mirrors ImmersiveView's luminance rule (the 0.25 black scrim is factored in),
    /// so the bar and page agree on whether their foreground should be light/dark.
    var nowPlayingBackgroundIsDark: Bool {
        let gradient = nowPlayingGradient
        guard !gradient.isEmpty else { return colorScheme == .dark }
        let average = gradient.reduce(CGFloat(0)) {
            $0 + NowPlayingArtwork.luminance(of: $1) * 0.75
        } / CGFloat(gradient.count)
        return average <= 0.55
    }

    var showsPlayerControls: Bool {
        libraryManager.isLocalLibraryReady || !radioManager.stations.isEmpty
    }

    /// The single artwork surface behind the page and the bar. In the normal window
    /// it sits exactly behind the bar; opening the page animates it from the bar's
    /// rect to the full window, so the transition reads as the bar expanding upward.
    func nowPlayingSurface(in size: CGSize) -> some View {
        let barHeight = min(PlayerBarLayout.height, size.height)
        let barRect = CGRect(
            x: 0,
            y: max(0, size.height - barHeight),
            width: size.width,
            height: barHeight
        )
        let fullRect = CGRect(origin: .zero, size: size)
        let reveal = nowPlayingReveal
        let rect = CGRect(
            x: barRect.minX + (fullRect.minX - barRect.minX) * reveal,
            y: barRect.minY + (fullRect.minY - barRect.minY) * reveal,
            width: barRect.width + (fullRect.width - barRect.width) * reveal,
            height: barRect.height + (fullRect.height - barRect.height) * reveal
        )

        return Group {
            if showsPlayerControls || isImmersiveActive || nowPlayingReveal > 0 {
                nowPlayingSurfaceContent
                    .frame(width: max(1, rect.width), height: max(1, rect.height))
                    .position(x: rect.midX, y: rect.midY)
                    .animation(.easeInOut(duration: NowPlayingTransition.reveal), value: nowPlayingReveal)
            }
        }
    }

    var nowPlayingSurfaceContent: some View {
        ZStack {
            if !nowPlayingGradient.isEmpty {
                Color.black
                GradientBackground(colors: nowPlayingGradient)
                Color.black.opacity(0.25)
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: AnimationDuration.standardDuration), value: nowPlayingGradient)
    }

    /// Stable destination for the bar cover. Using the layout constants instead of
    /// a live anchor keeps the target from moving while the bar height animates.
    func finalBarCoverFrame(for size: CGSize) -> CGRect {
        guard size.height > 0 else { return .zero }
        let side = PlayerBarLayout.artworkSize
        let barHeight = PlayerBarLayout.height
        let y = max(0, size.height - barHeight + (barHeight - side) / 2)
        return CGRect(x: PlayerBarLayout.horizontalPadding, y: y, width: side, height: side)
    }

    func animateCover(to frame: CGRect, isPage: Bool) {
        guard frame.width > 0 else { return }
        coverFadeGeneration += 1
        coverOpacity = 1
        coverAnimationGeneration += 1
        let generation = coverAnimationGeneration
        isCoverOnPage = isPage
        isCoverAnimating = true
        withAnimation(.easeInOut(duration: NowPlayingTransition.coverFlight)) {
            displayedCoverFrame = frame
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + NowPlayingTransition.coverSettle) {
            guard generation == coverAnimationGeneration else { return }
            isCoverAnimating = false
            let settled = isPage ? pageCoverFrame : barCoverFrame
            if settled.width > 0 {
                displayedCoverFrame = settled
            }
        }
    }
}

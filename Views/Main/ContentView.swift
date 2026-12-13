import SwiftUI
import UniformTypeIdentifiers

enum RightSidebarContent: Equatable {
    case none
    case queue
    case trackDetail(Track)
    case lyrics
}

private enum MainWindowPanelState: String {
    case none
    case queue
    case lyrics

    init(content: RightSidebarContent) {
        switch content {
        case .queue:
            self = .queue
        case .lyrics:
            self = .lyrics
        case .none, .trackDetail:
            self = .none
        }
    }

    var content: RightSidebarContent {
        switch self {
        case .none:
            return .none
        case .queue:
            return .queue
        case .lyrics:
            return .lyrics
        }
    }
}

private let mainWindowPanelStateKey = "mainWindowPanelState"

struct ContentView: View {
    @EnvironmentObject var playbackManager: PlaybackManager
    @EnvironmentObject var libraryManager: LibraryManager
    @EnvironmentObject var playlistManager: PlaylistManager
        
    @AppStorage("showFoldersTab")
    private var showFoldersTab = false
    @AppStorage("useArtworkColors")
    private var useArtworkColors = true
    @AppStorage("tintNowPlayingBackground")
    private var tintNowPlayingBackground = true
    @Environment(\.colorScheme)
    private var colorScheme

    @State private var selectedTab: Sections = .home
    @State private var showingSettings = false
    @AppStorage(mainWindowPanelStateKey)
    private var mainWindowPanelState: MainWindowPanelState = .none
    @AppStorage(immersivePanelStateKey)
    private var nowPlayingPanel: ImmersivePanel = .none
    @AppStorage(immersiveLyricsLayoutStateKey)
    private var nowPlayingLyricsLayout: NowPlayingLyricsLayout = .split
    @State private var rightSidebarContent: RightSidebarContent = .none
    @State private var isImmersiveActive = false
    // Toolbar state captured before immersive hides it, so closing restores it.
    @State private var immersiveToolbarWasVisible = true
    @State private var pendingLibraryFilter: LibraryFilterRequest?
    @State private var windowDelegate = WindowDelegate()
    @State private var shouldFocusSearch = false
    @State private var showingExportPlaylistSheet = false
    @State private var wasInitialLibraryScan = false

    // Sidebar selection state (owned here, passed as bindings to sidebars + content views)
    @State private var selectedHomeSidebarItem: HomeSidebarItem?
    @State private var selectedPlaylist: Playlist?
    @State private var selectedFolderNode: FolderNode?
    @AppStorage("librarySelectedFilterType")
    private var libraryFilterType: LibraryFilterType = .artists
    @State private var libraryFilterItem: LibraryFilterItem?
    @State private var libraryPendingSelection: LibraryFilterRequest?
    @State private var libraryFilteredItems: [LibraryFilterItem] = []
    @State private var libraryCachedTracks: [Track] = []
    @State private var librarySelectedSidebarItem: LibrarySidebarItem?
    
    @ObservedObject private var notificationManager = NotificationManager.shared
    @ObservedObject private var radioManager = InternetRadioManager.shared

    init() {
        let raw = UserDefaults.standard.string(forKey: mainWindowPanelStateKey)
        let restoredPanel = MainWindowPanelState(rawValue: raw ?? "") ?? .none
        _rightSidebarContent = State(initialValue: restoredPanel.content)
    }

    var body: some View {
        ZStack {
            // One continuous artwork backdrop behind the page and the player bar.
            // The page draws no background of its own while it is presented.
            if isImmersiveActive {
                nowPlayingBackdrop
            }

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
                    .opacity(isImmersiveActive ? 0 : 1)
                    .allowsHitTesting(!isImmersiveActive)

                if isImmersiveActive {
                    ImmersiveView(
                        isPresented: $isImmersiveActive,
                        artwork: NowPlayingArtwork.image(for: playbackManager.nowPlayingSource),
                        gradient: nowPlayingGradient,
                        trackID: playbackManager.nowPlayingSource?.id,
                        isDarkMode: colorScheme == .dark,
                        drawsBackground: false
                    )
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
                }
            }

            playerControls
                .frame(height: showsPlayerBar ? 110 : 0, alignment: .bottom)
                .clipped()
                .opacity(showsPlayerBar ? 1 : 0)
                .allowsHitTesting(showsPlayerBar)
                .animation(.easeInOut(duration: 0.3), value: showsPlayerBar)
                .animation(.easeInOut(duration: 0.3), value: libraryManager.folders.isEmpty)
            }
        }
        .onKeyPress(.space) {
            if isCurrentlyEditingText() {
                return .ignored
            }
            
            if playbackManager.currentTrack != nil || playbackManager.currentStation != nil {
                DispatchQueue.main.async {
                    playbackManager.togglePlayPause()
                }
                return .handled
            }
            
            return .ignored
        }
        .frame(minWidth: 1100, minHeight: 600)
        .onChange(of: isImmersiveActive) { _, active in
            guard !active else { return }

            let shouldRestoreToolbar = immersiveToolbarWasVisible
            DispatchQueue.main.asyncAfter(deadline: .now() + AnimationDuration.immersiveTransition) {
                guard !isImmersiveActive else { return }
                WindowManager.shared.mainWindow?.toolbar?.isVisible = shouldRestoreToolbar
            }
        }
        .onAppear(perform: handleOnAppear)
        .contentViewNotificationHandlers(
            shouldFocusSearch: $shouldFocusSearch,
            showingSettings: $showingSettings,
            selectedTab: $selectedTab,
            pendingLibraryFilter: $pendingLibraryFilter,
            selectedHomeSidebarItem: $selectedHomeSidebarItem,
            showTrackDetail: showTrackDetail
        )
        .onChange(of: playbackManager.currentTrack?.id) { oldId, _ in
            if case .trackDetail(let currentDetailTrack) = rightSidebarContent,
               currentDetailTrack.id == oldId,
               let newTrack = playbackManager.currentTrack {
                rightSidebarContent = .trackDetail(newTrack)
            }
        }
        .onChange(of: rightSidebarContent) { _, newValue in
            mainWindowPanelState = MainWindowPanelState(content: newValue)
        }
        .onChange(of: libraryManager.globalSearchText) { _, newValue in
            if !newValue.isEmpty && selectedTab != .library {
                withAnimation(.easeInOut(duration: 0.25)) {
                    selectedTab = .library
                }
            }
        }
        .onChange(of: showFoldersTab) { _, newValue in
            if !newValue && selectedTab == .folders {
                withAnimation(.easeInOut(duration: 0.25)) {
                    selectedTab = .home
                }
            }
        }
        .onChange(of: libraryManager.isInitialOnboardingScan) { _, isInitialScan in
            if isInitialScan {
                wasInitialLibraryScan = true
            } else if wasInitialLibraryScan && libraryManager.hasLocalMusic {
                navigateToDiscover()
                wasInitialLibraryScan = false
            }
        }
        .onChange(of: libraryManager.hasReachedInitialScanThreshold) { _, reachedThreshold in
            guard reachedThreshold, libraryManager.hasLocalMusic else { return }
            navigateToDiscover()
            wasInitialLibraryScan = false
        }
        .background(WindowAccessor(windowDelegate: windowDelegate))
        .navigationTitle("")
        .toolbar {
            if #available(macOS 26.0, *) {
                modernToolbarContent
            } else {
                toolbarContent
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
                .environmentObject(libraryManager)
                .environmentObject(playbackManager)
        }
        .sheet(isPresented: $playlistManager.showingCreatePlaylistModal) {
            NamePromptSheet(
                title: "New Playlist",
                prompt: "Playlist Name",
                detail: playlistManager.tracksToAddToNewPlaylist.isEmpty
                    ? nil
                    : Text("Will add: \(playlistManager.tracksToAddToNewPlaylist.count) tracks"),
                isPresented: $playlistManager.showingCreatePlaylistModal,
                name: $playlistManager.newPlaylistName
            ) {
                playlistManager.createPlaylistFromModal()
            }
        }
        .sheet(isPresented: $playlistManager.showingCreateStationCollectionModal) {
            NamePromptSheet(
                title: "New Collection",
                prompt: "Collection Name",
                detail: playlistManager.stationsToAddToNewCollection.isEmpty
                    ? nil
                    : Text("Will add: \(playlistManager.stationsToAddToNewCollection.count) stations"),
                isPresented: $playlistManager.showingCreateStationCollectionModal,
                name: $playlistManager.newStationCollectionName
            ) {
                playlistManager.createStationCollectionFromModal()
            }
        }
        .sheet(isPresented: $playlistManager.showingSmartPlaylistEditor) {
            SmartPlaylistEditorSheet(
                isPresented: $playlistManager.showingSmartPlaylistEditor,
                editingPlaylist: playlistManager.smartPlaylistToEdit
            )
            .environmentObject(playlistManager)
        }
        .sheet(isPresented: $playlistManager.showingRegularPlaylistEditor) {
            RegularPlaylistEditorSheet(
                isPresented: $playlistManager.showingRegularPlaylistEditor,
                editingPlaylist: playlistManager.regularPlaylistToEdit
            )
            .environmentObject(libraryManager)
            .environmentObject(playlistManager)
        }
        .sheet(isPresented: $radioManager.showingStationEditor) {
            // Presented here, not from the Internet Radio section, so the File menu can open it from any tab.
            StationEditorSheet(station: radioManager.stationToEdit) {
                radioManager.showingStationEditor = false
            }
        }
        .sheet(isPresented: $playlistManager.showingStationCollectionEditor) {
            StationCollectionEditorSheet(
                isPresented: $playlistManager.showingStationCollectionEditor,
                editingCollection: playlistManager.stationCollectionToEdit
            )
            .environmentObject(playlistManager)
        }
        .sheet(isPresented: $showingExportPlaylistSheet) {
            ExportPlaylistsSheet(isPresented: $showingExportPlaylistSheet)
                .environmentObject(playlistManager)
        }
        .sheet(item: $libraryManager.pendingMergeRequest) { request in
            MergeEntitySheet(request: request)
                .environmentObject(libraryManager)
        }
        .onReceive(NotificationCenter.default.publisher(for: .importPlaylists)) { _ in
            importPlaylists()
        }
        .onReceive(NotificationCenter.default.publisher(for: .exportPlaylists)) { _ in
            showingExportPlaylistSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleImmersivePlayer)) { _ in
            guard playbackManager.hasPlayableContent || isImmersiveActive else { return }
            if isImmersiveActive {
                withAnimation(.easeInOut(duration: AnimationDuration.immersiveTransition)) {
                    isImmersiveActive = false
                }
            } else {
                openImmersive()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openNowPlaying)) { _ in
            guard playbackManager.hasPlayableContent else { return }
            // Clicking the bar artwork always opens the split page. If the page is
            // already open in full width, this brings the artwork/controls back and
            // hides the bar again.
            withAnimation(.easeInOut(duration: AnimationDuration.standardDuration)) {
                nowPlayingPanel = .lyrics
                nowPlayingLyricsLayout = .split
            }
            if !isImmersiveActive {
                openImmersive()
            }
        }
    }

    /// Opens the now-playing page. The toolbar is hidden before the page is inserted
    /// so the page lays out at its final size; otherwise hiding it after the slide
    /// animation visibly reflows the lyrics.
    private func openImmersive() {
        guard !isImmersiveActive else { return }
        immersiveToolbarWasVisible = WindowManager.shared.mainWindow?.toolbar?.isVisible ?? true
        WindowManager.shared.mainWindow?.toolbar?.isVisible = false

        withAnimation(.easeInOut(duration: AnimationDuration.immersiveTransition)) {
            isImmersiveActive = true
        }
    }

    // MARK: - View Components

    @ViewBuilder private var mainContentArea: some View {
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

    @ViewBuilder private var leftSidebar: some View {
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

    private func emptyLocalLibrarySidebar(title: String) -> some View {
        VStack(spacing: 0) {
            ListHeader(opaque: true) {
                Text(title).headerTitleStyle()
                Spacer()
            }
            Divider()
            Spacer()
        }
    }

    private var sectionContent: some View {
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

    @ViewBuilder private var sidePanel: some View {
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
    private var showsPlayerBar: Bool {
        !isImmersiveActive || nowPlayingLyricsLayout == .fullWidth
    }

    private var nowPlayingGradient: [Color] {
        NowPlayingArtwork.gradient(
            for: playbackManager.nowPlayingSource,
            isDark: colorScheme == .dark,
            enabled: useArtworkColors && tintNowPlayingBackground
        )
    }

    /// Mirrors ImmersiveView's luminance rule (the 0.25 black scrim is factored in),
    /// so the bar and page agree on whether their foreground should be light/dark.
    private var nowPlayingBackgroundIsDark: Bool {
        let gradient = nowPlayingGradient
        guard !gradient.isEmpty else { return colorScheme == .dark }
        let average = gradient.reduce(CGFloat(0)) {
            $0 + NowPlayingArtwork.luminance(of: $1) * 0.75
        } / CGFloat(gradient.count)
        return average <= 0.55
    }

    /// Shared artwork backdrop for the page and the bar. The page and bar both draw
    /// transparent content while this is presented, so the bar blends into exactly
    /// the same gradient as the lyrics above it.
    private var nowPlayingBackdrop: some View {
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

    @ViewBuilder private var playerControls: some View {
        if libraryManager.isLocalLibraryReady || !radioManager.stations.isEmpty {
            PlayerView(
                rightSidebarContent: $rightSidebarContent,
                showsBackground: !isImmersiveActive
            )
            .frame(height: 110)
            .background {
                if !isImmersiveActive {
                    Color(nsColor: .windowBackgroundColor)
                }
            }
            .shadow(
                color: isImmersiveActive ? .clear : .black.opacity(0.08),
                radius: isImmersiveActive ? 0 : 10,
                x: 0,
                y: isImmersiveActive ? 0 : -4
            )
            .environment(
                \.colorScheme,
                isImmersiveActive
                    ? (nowPlayingBackgroundIsDark ? .dark : .light)
                    : colorScheme
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - Event Handlers

    private func handleOnAppear() {
        wasInitialLibraryScan = libraryManager.isInitialOnboardingScan
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }

    private func navigateToDiscover() {
        selectedTab = .home
        selectedHomeSidebarItem = HomeSidebarItem(type: .discover)
    }

    // MARK: - Playlist Import/Export

    private func importPlaylists() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Import Playlists")
        panel.message = String(localized: "Select up to 25 playlist files to import")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) }
         
        panel.begin { response in
            guard response == .OK else { return }
             
            let urls = panel.urls
             
            guard urls.count <= 25 else {
                NotificationManager.shared.addMessage(
                    .warning,
                    String(localized: "Selected \(urls.count) files. Please select up to 25 files at a time.")
                )
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    importPlaylists()
                }
                return
            }
             
            guard !urls.isEmpty else { return }
             
            NotificationManager.shared.startActivity(String(localized: "Importing playlists..."))
             
            Task {
                let importResult = await playlistManager.importPlaylists(from: urls)
                
                await MainActor.run {
                    NotificationManager.shared.stopActivity()
                    showImportNotifications(result: importResult)
                }
            }
        }
    }

    private func showImportNotifications(result: BulkImportResult) {
        var notifications: [(type: NotificationType, message: String)] = []
        
        // Add individual error messages for failed imports
        for importResult in result.results where importResult.error != nil {
            if let error = importResult.error {
                notifications.append((.error, error.localizedDescription))
            }
        }
        
        // Build aggregate notification messages
        if result.withWarnings > 0 {
            let message = String(
                localized: "Imported \(result.withWarnings) playlists with \(result.totalTracksMissing) missing tracks"
            )
            notifications.append((.warning, message))
        }
        
        if result.successful > 0 {
            let message = String(localized: "Successfully imported \(result.successful) playlists (\(result.totalTracksImported) tracks)")
            notifications.append((.info, message))
        }
        
        if result.totalFiles > 0 && result.successful == 0 && result.withWarnings == 0 {
            let message = String(localized: "Failed to import all \(result.totalFiles) playlists")
            notifications.append((.error, message))
        }
        
        // Show all notifications
        for notification in notifications {
            NotificationManager.shared.addMessage(notification.type, notification.message)
        }
    }

    // MARK: - Helper Methods

    private func showTrackDetail(for track: Track) {
        rightSidebarContent = .trackDetail(track)
    }

    private func isCurrentlyEditingText() -> Bool {
        guard let firstResponder = NSApp.keyWindow?.firstResponder else {
            return false
        }
        
        if firstResponder is NSText || firstResponder is NSTextView {
            return true
        }
        
        if let textField = firstResponder as? NSTextField, textField.isEditable {
            return true
        }
        
        return false
    }
}

private extension ContentView {
    @ToolbarContentBuilder var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            TabbedButtons(
                items: Sections.allCases.filter { $0 != .folders || showFoldersTab },
                selection: $selectedTab,
                animation: .transform,
                isDisabled: false
            )
        }

        // Do not remove this spacer, it allows
        // for pushing toolbar items below to the
        // right-edge of window frame on macOS 14.x
        ToolbarItem { Spacer() }

        ToolbarItem(placement: .confirmationAction) {
            HStack(spacing: 8) {
                NotificationTray()
                    .frame(width: 24, height: 24)

                SearchInputField(
                    text: $libraryManager.globalSearchText,
                    placeholder: String(localized: "Search"),
                    fontSize: 12,
                    shouldFocus: shouldFocusSearch
                )
                .frame(width: 280)
                .disabled(!libraryManager.hasLocalMusic)

                AirPlayRoutePicker()
                    .frame(width: 22, height: 22)
                    .help("AirPlay")
            }
        }
    }

    @available(macOS 26.0, *)
    @ToolbarContentBuilder var modernToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            TabbedButtons(
                items: Sections.allCases.filter { $0 != .folders || showFoldersTab },
                selection: $selectedTab,
                style: .modern,
                animation: .transform,
                isDisabled: false
            )
        }

        ToolbarItem(placement: .confirmationAction) {
            NotificationTray()
                .frame(width: 34, height: 30)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarItem(placement: .confirmationAction) {
            SearchInputField(
                text: $libraryManager.globalSearchText,
                placeholder: String(localized: "Search"),
                fontSize: 12,
                shouldFocus: shouldFocusSearch
            )
            .frame(width: 280)
            .disabled(!libraryManager.hasLocalMusic)
        }

        ToolbarItem(placement: .confirmationAction) {
            AirPlayRoutePicker()
                .frame(width: 22, height: 22)
                .help("AirPlay")
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

extension View {
    func contentViewNotificationHandlers(
        shouldFocusSearch: Binding<Bool>,
        showingSettings: Binding<Bool>,
        selectedTab: Binding<Sections>,
        pendingLibraryFilter: Binding<LibraryFilterRequest?>,
        selectedHomeSidebarItem: Binding<HomeSidebarItem?>,
        showTrackDetail: @escaping (Track) -> Void
    ) -> some View {
        self
            .onReceive(NotificationCenter.default.publisher(for: .focusSearchField)) { _ in
                shouldFocusSearch.wrappedValue.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .goToLibraryFilter)) { notification in
                if let filterType = notification.userInfo?["filterType"] as? LibraryFilterType,
                   let filterValue = notification.userInfo?["filterValue"] as? String {
                    withAnimation(.easeInOut(duration: AnimationDuration.standardDuration)) {
                        selectedTab.wrappedValue = .library
                        pendingLibraryFilter.wrappedValue = LibraryFilterRequest(
                            filterType: filterType,
                            value: filterValue,
                            albumId: notification.userInfo?["albumId"] as? Int64
                        )
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("ShowTrackInfo"))) { notification in
                if let track = notification.userInfo?["track"] as? Track {
                    showTrackDetail(track)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("OpenSettings"))) { _ in
                showingSettings.wrappedValue = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("OpenSettingsAboutTab"))) { _ in
                showingSettings.wrappedValue = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    NotificationCenter.default.post(
                        name: NSNotification.Name("SettingsSelectTab"),
                        object: SettingsView.SettingsTab.about
                    )
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigateToPlaylists)) { notification in
                if let playlistID = notification.userInfo?["playlistID"] as? UUID {
                    // Only animate tab switch if not already on playlists
                    if selectedTab.wrappedValue != .playlists {
                        withAnimation(.easeInOut(duration: AnimationDuration.standardDuration)) {
                            selectedTab.wrappedValue = .playlists
                        }
                    }
                    // Select the playlist in the sidebar
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        NotificationCenter.default.post(
                            name: .selectPlaylist,
                            object: nil,
                            userInfo: ["playlistID": playlistID]
                        )
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigateToInternetRadio)) { _ in
                selectedTab.wrappedValue = .home
                selectedHomeSidebarItem.wrappedValue = HomeSidebarItem(
                    type: .internetRadio,
                    stationCount: InternetRadioManager.shared.stations.count
                )
            }
    }
}

// MARK: - Name Prompt Sheet

/// The name-only creation dialog, shared by "New Playlist..." and "New Collection...".
struct NamePromptSheet: View {
    let title: LocalizedStringKey
    let prompt: LocalizedStringKey
    var detail: Text?
    @Binding var isPresented: Bool
    @Binding var name: String
    let onCreate: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Text(title)
                .font(.headline)

            TextField(prompt, text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
                .onSubmit {
                    if !name.isEmpty {
                        onCreate()
                    }
                }

            detail?
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 12) {
                Button("Cancel") {
                    name = ""
                    isPresented = false
                }
                .keyboardShortcut(.escape)

                Button("Create") {
                    onCreate()
                }
                .keyboardShortcut(.return)
                .disabled(name.isEmpty)
            }
        }
        .padding(30)
        .frame(width: 350)
    }
}

// MARK: - Window Accessor

struct WindowAccessor: NSViewRepresentable {
    let windowDelegate: WindowDelegate

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.delegate = windowDelegate
                window.identifier = NSUserInterfaceItemIdentifier(WindowIdentifier.mainWindow)
                window.setFrameAutosaveName(WindowIdentifier.mainWindow)
                WindowManager.shared.mainWindow = window
                window.title = ""
                window.isExcludedFromWindowsMenu = true
                WindowManager.shared.playbackWindowVisibilityDidChange()
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Window Manager

@MainActor
class WindowManager {
    static let shared = WindowManager()
    weak var mainWindow: NSWindow?
    private var hiddenReconciliation: DispatchWorkItem?

    var hasVisiblePlaybackWindow: Bool {
        guard !NSApp.isHidden else { return false }
        let mainVisible = mainWindow.map { $0.isVisible && !$0.isMiniaturized } ?? false
        return mainVisible || MiniPlayerWindowManager.shared.isVisible
    }

    func playbackWindowVisibilityDidChange() {
        updatePlaybackWindowVisibility(hasVisiblePlaybackWindow)
    }

    func playbackWindowsDidHide() {
        updatePlaybackWindowVisibility(false)
    }

    private func updatePlaybackWindowVisibility(_ visible: Bool) {
        AppCoordinator.shared?.playbackManager.playbackWindowVisibilityDidChange(isVisible: visible)
        hiddenReconciliation?.cancel()
        guard !visible else { return }

        let reconciliation = DispatchWorkItem { [weak self] in
            guard let self, !self.hasVisiblePlaybackWindow else { return }
            AppCoordinator.shared?.playbackManager.playbackWindowVisibilityDidChange(isVisible: false)
        }
        hiddenReconciliation = reconciliation
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: reconciliation)
    }

    private init() {}
}

// MARK: - Preview

#Preview {
    ContentView()
        .environmentObject({
            let coordinator = AppCoordinator()
            return coordinator.playbackManager
        }())
        .environmentObject({
            let coordinator = AppCoordinator()
            NotificationManager.shared.isActivityInProgress = true
            coordinator.libraryManager.folders = [Folder(url: URL(fileURLWithPath: "/Music"))]
            return coordinator.libraryManager
        }())
        .environmentObject({
            let coordinator = AppCoordinator()
            return coordinator.playlistManager
        }())
}

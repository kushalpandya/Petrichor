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
    var showFoldersTab = false
    @AppStorage("useArtworkColors")
    var useArtworkColors = true
    @AppStorage("tintNowPlayingBackground")
    var tintNowPlayingBackground = true
    @Environment(\.colorScheme)
    var colorScheme

    @State var selectedTab: Sections = .home
    @State private var showingSettings = false
    @AppStorage(mainWindowPanelStateKey)
    private var mainWindowPanelState: MainWindowPanelState = .none
    @AppStorage(immersivePanelStateKey)
    var nowPlayingPanel: ImmersivePanel = .none
    @AppStorage(immersiveLyricsLayoutStateKey)
    var nowPlayingLyricsLayout: NowPlayingLyricsLayout = .split
    @State var rightSidebarContent: RightSidebarContent = .none
    @State var isImmersiveActive = false
    // 0 = player bar only, 1 = full now-playing surface. Drives the bar-expands-
    // upward transition, independent of the page's insertion.
    @State var nowPlayingReveal: CGFloat = 0
    @State var isClosingNowPlaying = false
    @State var barCoverFrame: CGRect = .zero
    @State var pageCoverFrame: CGRect = .zero
    @State var displayedCoverFrame: CGRect = .zero
    @State var isCoverOnPage = false
    @State var isCoverAnimating = false
    @State var coverAnimationGeneration = 0
    @State var coverOpacity: Double = 1
    @State var coverFadeGeneration = 0
    @State var pendingPageCoverPlacement = false
    // Toolbar state captured before immersive hides it, so closing restores it.
    @State var immersiveToolbarWasVisible = true
    @State var pendingLibraryFilter: LibraryFilterRequest?
    @State private var windowDelegate = WindowDelegate()
    @State private var shouldFocusSearch = false
    @State private var showingExportPlaylistSheet = false
    @State private var wasInitialLibraryScan = false

    // Sidebar selection state (owned here, passed as bindings to sidebars + content views)
    @State var selectedHomeSidebarItem: HomeSidebarItem?
    @State var selectedPlaylist: Playlist?
    @State var selectedFolderNode: FolderNode?
    @AppStorage("librarySelectedFilterType")
    var libraryFilterType: LibraryFilterType = .artists
    @State var libraryFilterItem: LibraryFilterItem?
    @State var libraryPendingSelection: LibraryFilterRequest?
    @State var libraryFilteredItems: [LibraryFilterItem] = []
    @State var libraryCachedTracks: [Track] = []
    @State var librarySelectedSidebarItem: LibrarySidebarItem?
    
    @ObservedObject private var notificationManager = NotificationManager.shared
    @ObservedObject var radioManager = InternetRadioManager.shared

    init() {
        let raw = UserDefaults.standard.string(forKey: mainWindowPanelStateKey)
        let restoredPanel = MainWindowPanelState(rawValue: raw ?? "") ?? .none
        _rightSidebarContent = State(initialValue: restoredPanel.content)
    }

    var body: some View {
        nowPlayingPage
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
                closeImmersive()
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

    @ViewBuilder var playerControls: some View {
        if libraryManager.isLocalLibraryReady || !radioManager.stations.isEmpty {
            PlayerView(
                rightSidebarContent: $rightSidebarContent,
                showsBackground: !isImmersiveActive
            )
            .frame(height: PlayerBarLayout.height)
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

// MARK: - Window Frame Keeper

/// The now-playing transition hides the toolbar and moves the bar between the page
/// and the window bottom. macOS can nudge the window frame while those change; this
/// captures the frame before a transition and restores only if it actually moved.
@MainActor
enum MainWindowFrameKeeper {
    private static var savedFrame: NSRect?
    private static var generation = 0

    static func capture() {
        generation += 1
        savedFrame = WindowManager.shared.mainWindow?.frame
    }

    static func restoreIfNeeded(after delay: TimeInterval = 0.4) {
        guard let frame = savedFrame else { return }
        let capturedGeneration = generation

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard capturedGeneration == generation,
                  let window = WindowManager.shared.mainWindow else { return }

            savedFrame = nil
            let current = window.frame
            let moved = abs(current.origin.x - frame.origin.x) > 0.5
                || abs(current.origin.y - frame.origin.y) > 0.5
                || abs(current.width - frame.width) > 0.5
                || abs(current.height - frame.height) > 0.5
            if moved {
                window.setFrame(frame, display: true)
            }
        }
    }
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

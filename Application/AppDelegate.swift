//
// AppDelegate class
//
// This class handles app launch and termination pre/post tasks as well as Dock icon controls setup.
//

import Foundation
import AppKit
import Sparkle

class AppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    internal var updaterController: SPUStandardUpdaterController?
    
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            URLSchemeHandler.handle(url)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Register UserDefaults with default settings
        AppDelegate.registerUserDefaultsDefaults()
        
        // Apply color mode very early, before any windows are shown. Compared
        // case-insensitively so registered defaults or any legacy values match.
        let colorMode = (UserDefaults.standard.string(forKey: "colorMode") ?? "auto").lowercased()

        switch colorMode {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default: // "auto" or any other value
            NSApp.appearance = nil // Follow system
        }
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Check user preference for background running
        let closeToMenubar = UserDefaults.standard.bool(forKey: "closeToMenubar")
        
        // If closeToMenubar is true, keep running in background, otherwise terminate the app.
        return !closeToMenubar
    }
    
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard NotificationManager.shared.isActivityInProgress,
              let coordinator = AppCoordinator.shared else {
            return .terminateNow
        }

        let isResumable = coordinator.libraryManager.databaseManager.isActiveBackgroundMigrationResumable()

        let alert = NSAlert()
        alert.alertStyle = isResumable ? .informational : .warning
        alert.messageText = String(localized: "Library Optimization in Progress")

        if isResumable {
            alert.informativeText = String(localized: "This will automatically continue where it left off on next launch.")
            alert.addButton(withTitle: String(localized: "Quit"))
            alert.addButton(withTitle: String(localized: "Continue"))
        } else {
            alert.informativeText = String(localized: """
                Quitting now will cancel the current operation. It will need to start over on next launch, \
                which may take a while.
                """)
            alert.addButton(withTitle: String(localized: "Quit Anyway"))
            alert.addButton(withTitle: String(localized: "Cancel"))
        }

        let response = alert.runModal()
        return response == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        Logger.info("App is terminating...")

        // Stop audio playback gracefully to prevent clicks/pops
        if let coordinator = AppCoordinator.shared {
            // Save playback state before terminating
            coordinator.savePlaybackState()

            // Stop the playback
            coordinator.playbackManager.stopGracefully()

            // Force a database checkpoint to ensure all data is persisted
            coordinator.libraryManager.databaseManager.checkpoint()
        }

        // Capture snapshot after state save + checkpoint so counts reflect the
        // final persisted state.
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            DiagnosticSnapshot.write(phase: "Termination")
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 2.0) == .timedOut {
            Logger.warning("Termination diagnostic snapshot timed out")
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        AppCoordinator.shared?.savePlaybackState(synchronous: false)
    }

    func applicationDidHide(_ notification: Notification) {
        WindowManager.shared.playbackWindowsDidHide()
    }

    func applicationDidUnhide(_ notification: Notification) {
        WindowManager.shared.playbackWindowVisibilityDidChange()
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Initialize logging system explicitly
        // This ensures the singleton is created and log rotation happens
        _ = Logger.shared  // Force initialization
        
        // Install crash handlers to capture crashes in log file
        Logger.installCrashHandler()
        
        // Log startup information
        Logger.info("Petrichor starting up...")
        Logger.info("Log file location: \(Logger.logFileURL?.path ?? "unknown")")
        
        // For debug builds, you might want more verbose logging
        #if DEBUG
        Logger.setMinimumLogLevel(.info)
        #else
        Logger.setMinimumLogLevel(.warning)
        #endif

        // Capture snapshot after state restore and app launch is complete
        DispatchQueue.global(qos: .utility).async {
            DiagnosticSnapshot.write(phase: "Launch")
        }

        NSWindow.allowsAutomaticWindowTabbing = false

        MenuImageVisibility.install()

        // Remove unwanted menus
        DispatchQueue.main.async {
            self.removeUnwantedMenus()
        }
        
        // Ensure main window is visible
        if let window = NSApp.windows.first {
            window.makeKeyAndOrderFront(nil)
        }
        
        // Observe playback changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(trackChanged),
            name: NSNotification.Name("PlaybackStateChanged"),
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(trackChanged),
            name: NSNotification.Name("CurrentTrackChanged"),
            object: nil
        )
        
        // Dev builds run under their own bundle identifier, so the production
        // appcast isn't an update path for them - installing a "newer" release
        // would just leave a second app behind. Don't start the updater at all.
        if AppInfo.isProductionBuild {
            updaterController = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
        } else {
            Logger.info("Dev build (\(AppInfo.bundleIdentifier)) - skipping updater setup")
        }
        
        Logger.info("App finished launching")
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Always restore dock icon when reopening
        NSApp.setActivationPolicy(.regular)
        
        // If we have a stored window reference, use it
        if let window = WindowManager.shared.mainWindow {
            window.makeKeyAndOrderFront(nil)
            return false // We handled it ourselves
        }
        
        // Otherwise let the system handle it
        return true
    }
    
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // Prevent creating new windows when clicking dock icon
        if UserDefaults.standard.bool(forKey: "closeToMenubar") {
            // If we have a window, show it
            if let window = WindowManager.shared.mainWindow {
                NSApp.setActivationPolicy(.regular)
                window.makeKeyAndOrderFront(nil)
            }
            return false
        }
        return true
    }
    
    // MARK: - Dock Menu
    
    @objc
    private func trackChanged() {
        // Force dock menu to update by invalidating the dock tile
        NSApp.dockTile.display()
    }
    
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        
        guard let coordinator = AppCoordinator.shared else { return menu }
        let playbackManager = coordinator.playbackManager
        let playlistManager = coordinator.playlistManager
        
        // Now Playing header
        let nowPlayingItem = NSMenuItem(title: String(localized: "Now Playing"), action: nil, keyEquivalent: "")
        nowPlayingItem.isEnabled = false
        menu.addItem(nowPlayingItem)
        
        if let station = playbackManager.currentStation {
            // Station name; a stream has no favorite action and nothing to skip to.
            // swiftlint:disable:next localized_appkit_string - dynamic station name, not localizable
            let titleItem = NSMenuItem(title: "  \(station.name)", action: nil, keyEquivalent: "")
            titleItem.isEnabled = false
            menu.addItem(titleItem)

            if let nowPlaying = playbackManager.streamNowPlayingTitle {
                // swiftlint:disable:next localized_appkit_string - live stream metadata, not localizable
                let nowPlayingLine = NSMenuItem(title: "  \(nowPlaying)", action: nil, keyEquivalent: "")
                nowPlayingLine.isEnabled = false
                menu.addItem(nowPlayingLine)
            }
        } else if let currentTrack = playbackManager.currentTrack {
            // Song title
            // swiftlint:disable:next localized_appkit_string - dynamic track title, not localizable
            let titleItem = NSMenuItem(title: "  \(currentTrack.title)", action: nil, keyEquivalent: "")
            titleItem.isEnabled = false
            menu.addItem(titleItem)
            
            // Artist - Album
            var artistAlbumText = "  \(currentTrack.artist)"
            if !currentTrack.album.isEmpty && currentTrack.album != "Unknown Album" {
                artistAlbumText += " – \(currentTrack.album)"
            }
            let artistAlbumItem = NSMenuItem(title: artistAlbumText, action: nil, keyEquivalent: "")
            artistAlbumItem.isEnabled = false
            menu.addItem(artistAlbumItem)
            
            // Favorite action
            let favoriteTitle = currentTrack.isFavorite
                ? String(localized: "Remove from Favorites")
                : String(localized: "Add to Favorites")
            let favoriteItem = NSMenuItem(
                title: favoriteTitle,
                action: #selector(toggleFavorite),
                keyEquivalent: ""
            )
            favoriteItem.target = self
            menu.addItem(favoriteItem)
        } else {
            // No track playing
            // swiftlint:disable:next localized_appkit_string - already localized; leading literal is indentation
            let noTrackItem = NSMenuItem(title: "  " + String(localized: "No track playing"), action: nil, keyEquivalent: "")
            noTrackItem.isEnabled = false
            menu.addItem(noTrackItem)
        }
        
        menu.addItem(NSMenuItem.separator())
        
        // Repeat menu
        let repeatMenu = NSMenu()
        repeatMenu.autoenablesItems = false
        
        let repeatOffItem = NSMenuItem(
            title: String(localized: "Off"),
            action: #selector(setRepeatOff),
            keyEquivalent: ""
        )
        repeatOffItem.target = self
        repeatOffItem.state = playlistManager.repeatMode == .off ? .on : .off
        repeatMenu.addItem(repeatOffItem)
        
        let repeatOneItem = NSMenuItem(
            title: String(localized: "One"),
            action: #selector(setRepeatOne),
            keyEquivalent: ""
        )
        repeatOneItem.target = self
        repeatOneItem.state = playlistManager.repeatMode == .one ? .on : .off
        repeatMenu.addItem(repeatOneItem)
        
        let repeatAllItem = NSMenuItem(
            title: String(localized: "All"),
            action: #selector(setRepeatAll),
            keyEquivalent: ""
        )
        repeatAllItem.target = self
        repeatAllItem.state = playlistManager.repeatMode == .all ? .on : .off
        repeatMenu.addItem(repeatAllItem)
        
        let repeatMenuItem = NSMenuItem(title: String(localized: "Repeat"), action: nil, keyEquivalent: "")
        repeatMenuItem.submenu = repeatMenu
        menu.addItem(repeatMenuItem)
        
        // Shuffle toggle
        let shuffleItem = NSMenuItem(
            title: String(localized: "Shuffle"),
            action: #selector(toggleShuffle),
            keyEquivalent: ""
        )
        shuffleItem.target = self
        shuffleItem.state = playlistManager.isShuffleEnabled ? .on : .off
        menu.addItem(shuffleItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Playback controls
        let playPauseTitle = playbackManager.playPauseActionTitle
        let playPauseItem = NSMenuItem(
            title: playPauseTitle,
            action: #selector(togglePlayPause),
            keyEquivalent: ""
        )
        playPauseItem.target = self
        playPauseItem.isEnabled = playbackManager.currentTrack != nil || playbackManager.currentStation != nil
        menu.addItem(playPauseItem)
        
        let nextItem = NSMenuItem(
            title: String(localized: "Next"),
            action: #selector(playNext),
            keyEquivalent: ""
        )
        nextItem.target = self
        nextItem.isEnabled = playbackManager.currentTrack != nil && playbackManager.currentStation == nil
        menu.addItem(nextItem)

        let previousItem = NSMenuItem(
            title: String(localized: "Previous"),
            action: #selector(playPrevious),
            keyEquivalent: ""
        )
        previousItem.target = self
        previousItem.isEnabled = playbackManager.currentTrack != nil && playbackManager.currentStation == nil
        menu.addItem(previousItem)
        
        return menu
    }
    
    // MARK: - Dock Menu Actions
    
    @objc
    private func toggleFavorite() {
        guard let coordinator = AppCoordinator.shared,
              let track = coordinator.playbackManager.currentTrack else { return }
        
        coordinator.playlistManager.toggleFavorite(for: track)
    }
    
    @objc
    private func setRepeatOff() {
        AppCoordinator.shared?.playlistManager.repeatMode = .off
    }
    
    @objc
    private func setRepeatOne() {
        AppCoordinator.shared?.playlistManager.repeatMode = .one
    }
    
    @objc
    private func setRepeatAll() {
        AppCoordinator.shared?.playlistManager.repeatMode = .all
    }
    
    @objc
    private func toggleShuffle() {
        AppCoordinator.shared?.playlistManager.toggleShuffle()
    }
    
    @objc
    private func togglePlayPause() {
        AppCoordinator.shared?.playbackManager.togglePlayPause()
    }
    
    @objc
    private func playNext() {
        AppCoordinator.shared?.playlistManager.playNextTrack()
    }
    
    @objc
    private func playPrevious() {
        AppCoordinator.shared?.playlistManager.playPreviousTrack()
    }
    
    // MARK: - Helper Methods
    
    private func removeUnwantedMenus() {
        guard let mainMenu = NSApp.mainMenu else { return }
        
        // Remove Format menu
        if let formatMenu = mainMenu.item(withTitle: "Format") {
            mainMenu.removeItem(formatMenu)
        }
        
        // Modify View menu
        if let viewMenu = mainMenu.item(withTitle: "View"),
           let viewSubmenu = viewMenu.submenu {
            // Remove tab-related items
            if let showTabBar = viewSubmenu.item(withTitle: "Show Tab Bar") {
                viewSubmenu.removeItem(showTabBar)
            }
            if let showAllTabs = viewSubmenu.item(withTitle: "Show All Tabs") {
                viewSubmenu.removeItem(showAllTabs)
            }
        }
    }
    
    static func registerUserDefaultsDefaults() {
        let defaults: [String: Any] = [
            "closeToMenubar": true,
            "startAtLogin": false,
            "hideDuplicateTracks": true,
            "automaticUpdatesEnabled": true,
            "autoScanInterval": "every60Minutes",
            "colorMode": "Auto",
            "showFoldersTab": false,
            "showTrackTechnicalInfo": true,
            "useArtworkColors": true,
            "tintPlaybackControls": true,
            "tintNowPlayingBackground": true,
            "playerBarBackgroundStyle": "Full width",
            "lyricsTextSize": "standard",
            "discoverUpdateInterval": "weekly",
            "discoverTrackCount": DiscoverConfiguration.freshMusicTrackCount,
            "artistInfoPeriodicRefreshEnabled": false,
            "internetRadioEnabled": true,
            "crossfadeEnabled": false,
            "crossfadeDuration": 3.0,
            "replayGainEnabled": false,
            "replayGainMode": "auto",
            "replayGainPreamp": 0.0
        ]

        UserDefaults.standard.register(defaults: defaults)

        normalizeDiscoverUpdateInterval()
    }

    /// `DiscoverUpdateInterval` used to persist English display strings as its
    /// rawValues, so a stored "Every week" no longer decodes. Rewrite it once to
    /// the bare case name; without this, `@AppStorage` silently falls back to
    /// `.weekly` and leaves the stale string in place forever.
    private static func normalizeDiscoverUpdateInterval() {
        let key = "discoverUpdateInterval"
        guard let stored = UserDefaults.standard.string(forKey: key),
              DiscoverUpdateInterval(rawValue: stored) == nil,
              let migrated = DiscoverUpdateInterval(persistedValue: stored) else {
            return
        }

        UserDefaults.standard.set(migrated.rawValue, forKey: key)
        Logger.info("Migrated discoverUpdateInterval '\(stored)' to '\(migrated.rawValue)'")
    }
}

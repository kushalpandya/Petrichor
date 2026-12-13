import Foundation

// MARK: - Icons

enum Icons {
    // Music & Audio
    static let musicNote = "music.note"
    static let musicNoteList = "music.note.list"
    static let smartPlaylist = "custom.music.note.gear"
    static let musicNoteHouse = "music.note.house"
    static let musicNoteHouseFill = "music.note.house.fill"
    static let musicPagesFill = "custom.music.pages.fill"
    
    // Playback Controls
    static let star = "star"
    static let playFill = "play.fill"
    static let pauseFill = "pause.fill"
    static let playPauseFill = "playpause.fill"
    static let playCircleFill = "play.circle.fill"
    static let pauseCircleFill = "pause.circle.fill"
    static let backwardFill = "backward.fill"
    static let previousFIll = "backward.end.alt.fill"
    static let forwardFill = "forward.fill"
    static let nextFill = "forward.end.alt.fill"
    static let stopFill = "stop.fill"
    static let shuffleFill = "shuffle"
    static let repeatFill = "repeat"
    static let repeat1Fill = "repeat.1"
    static let volumeIncrease = "speaker.plus.fill"
    static let volumeDecrease = "speaker.minus.fill"
    
    // Navigation
    static let chevronLeft = "chevron.left"
    static let chevronRight = "chevron.right"
    static let chevronDown = "chevron.down"
    static let xmarkCircleFill = "xmark.circle.fill"
    
    // File & Folder
    static let folder = "folder"
    static let folderFill = "folder.fill"
    static let folderBadgePlus = "folder.badge.plus"
    static let folderFillBadgePlus = "folder.fill.badge.plus"
    static let folderFillBadgeMinus = "folder.fill.badge.minus"
    
    // UI Elements
    static let sparkles = "sparkles"
    static let settings = "gear"
    static let edit = "square.and.pencil"
    static let magnifyingGlass = "magnifyingglass"
    static let checkmarkSquareFill = "checkmark.square.fill"
    static let square = "square"
    static let trash = "trash"
    static let infoCircle = "info.circle"
    static let questionmarkCircle = "questionmark.circle"
    static let plusCircle = "plus.circle"
    static let arrowDownCircleFill = "arrow.down.circle.fill"
    static let checkForUpdates = "square.and.arrow.down"
    static let chartUptrendFill = "chart.line.uptrend.xyaxis.circle.fill"
    static let infoCircleFill = "info.circle.fill"
    static let plusCircleFill = "plus.circle.fill"
    static let minusSquareFill = "minus.square.fill"
    static let minusCircleFill = "minus.circle.fill"
    static let arrowClockwise = "arrow.clockwise"
    static let arrowClockwiseCircle = "arrow.clockwise.circle"
    static let globe = "globe"
    static let paintpalette = "paintpalette"

    // Entity Icons
    static let personFill = "person.fill"
    static let person2Fill = "person.2.fill"
    static let person2CropSquareStackFill = "person.2.crop.square.stack.fill"
    static let person2Wave2Fill = "person.2.wave.2.fill"
    static let opticalDiscFill = "opticaldisc.fill"
    static let calendarBadgeClock = "calendar.badge.clock"
    static let calendarCircleFill = "calendar.circle.fill"
    static let radioFill = "radio.fill"
    static let antennaRadiowaves = "antenna.radiowaves.left.and.right"
    static let stationCollection = "dot.radiowaves.left.and.right"
    
    // Smart Playlist Icons
    static let starFill = "star.fill"
    static let clockFill = "clock.fill"
    
    // Sort Icons
    static let sortAscending = "sort.ascending"
    static let sortDescending = "sort.descending"
    static let sortMenu = "line.3.horizontal.decrease"

    // Mini/Immersive Player
    static let miniPlayer = "pip.enter"
    static let immersive = "arrow.up.left.and.arrow.down.right.square"
    static let queueList = "list.bullet"

    // Custom Icons (from project assets)
    static let customLossless = "custom.lossless"
    static let customMusicNoteRectangleStack = "custom.music.note.rectangle.stack"
    static let customMusicNoteRectangleStackFill = "custom.music.note.rectangle.stack.fill"
    static let customLyrics = "custom.music.microphone.bubble.right"
}

// MARK: - About

enum About {
    static let bundleIdentifier = "org.Petrichor"
    static let appTitle = "Petrichor"
    static let appSubtitle = "An offline macOS music player"
    static let appWebsite = "https://petrichor.page"
    static let appFAQ = "https://petrichor.page/faq/"
    static let appRepository = "https://github.com/kushalpandya/Petrichor"
    static let appWiki = "https://github.com/kushalpandya/Petrichor/wiki"
    static let reportIssue = "https://github.com/kushalpandya/Petrichor/issues/new/choose"
    static let donate = "https://www.petrichor.page/donate/"
    static let appVersion = "1.7.3"
    static let appBuild = "173"
    static let knownArtistsSampleFile = "known_artists_YYYYMMDD.txt"
}

// MARK: - Audio File Formats

enum AudioFormat {
    // The formats Petrichor imports and plays: the engine's real decode
    // capability, so this cannot drift from what actually plays, minus the two
    // exclusion lists below.
    static let supportedFormats: [SupportedAudioFormat] = {
        let excluded = Set(unsupportedExtensions).union(withheldExtensions)
        let formats = MetadataEngine.supportedFormats
            .filter { !excluded.contains($0.fileExtension) }
            .sorted { $0.fileExtension < $1.fileExtension }
        if formats.isEmpty {
            // A scan would silently import nothing, so make the cause obvious.
            Logger.error("Playback engine reported no decodable formats; no audio files will be imported")
        }
        return formats
    }()

    // The scanner's import filter.
    static let supportedExtensions: [String] = supportedFormats.map(\.fileExtension)

    // The same formats collapsed into rows for the supported-formats popover.
    static let supportedFormatGroups: [SupportedAudioFormatGroup] = supportedFormats.groupedForDisplay()

    // Lookup form for `isSupported`, which a scan calls once per file.
    private static let supportedExtensionSet = Set(supportedExtensions)

    // Formats the engine cannot decode
    static let unsupportedExtensions = [
        // DRM'd or container forms the engine deliberately declines
        "m4b", "m4p", "aa", "aax",
        // Tracker modules: not decodable by Crescendo
        "mod", "it", "s3m", "xm",
        // Never supported
        "ra", "ram", "mid", "midi"
    ]

    // Decodable, but withheld because the engine reports no duration for them, so
    // they would import as tracks that play yet show 0:00 and cannot be seeked.
    static let withheldExtensions = ["thd", "mlp", "aifc"]

    static func isSupported(_ fileExtension: String) -> Bool {
        supportedExtensionSet.contains(fileExtension.lowercased())
    }
    
    static func isNotSupported(_ fileExtension: String) -> Bool {
        let ext = fileExtension.lowercased()
        return unsupportedExtensions.contains(ext) || withheldExtensions.contains(ext)
    }
}

// MARK: - Artwork File Formats

enum AlbumArtFormat {
    static let supportedExtensions = ["jpg", "jpeg", "png", "tiff", "tif", "bmp"]
    
    static let knownFilenames = [
        "cover", "Cover",
        "folder", "Folder",
        "album", "Album",
        "artwork", "Artwork",
        "front", "Front"
    ]
    
    static let maxArtworkSize: Int = 20 * 1024 * 1024
    static let maxArtworkPixelDimension: Int = 8000

    static func isSupported(_ fileExtension: String) -> Bool {
        supportedExtensions.contains(fileExtension.lowercased())
    }
}

// MARK: - View Defaults

enum ViewDefaults {
    static let listArtworkSize: CGFloat = 40
    /// `.disabled` alone doesn't dim the transport buttons: their labels set an explicit
    /// foreground color, which overrides SwiftUI's disabled styling.
    static let disabledControlOpacity: Double = 0.35
    static let gridArtworkSize: CGFloat = 160
    /// Artwork size for a horizontal entity carousel tile. Capped at `gridArtworkSize`:
    /// `EntityArtworkCache` rasterizes once at 2x (320px) and carousel tiles reuse that
    /// bitmap, so anything larger upscales unless the cache's render size is keyed.
    static let carouselArtworkSize: CGFloat = 160
}

// MARK: - Window Identifiers

enum WindowIdentifier {
    static let mainWindow = "MainWindow"
}

// MARK: - String Formats

enum StringFormat {
    static let hhmmss: String = "%d:%02d:%02d"
    static let mmss: String = "%d:%02d"
    static let logEntryFormat: String = "yyyy-MM-dd HH:mm:ss.SSS"
}

// MARK: - Player Bar Layout

enum PlayerBarLayout {
    static let height: CGFloat = 110
    static let artworkSize: CGFloat = 76
    static let horizontalPadding: CGFloat = 20
}

// MARK: - Now Playing Transition

enum NowPlayingTransition {
    /// Bar/page reveal and titlebar settle.
    static let reveal: TimeInterval = 0.4
    /// Chrome, panel, and full-width layout changes.
    static let chrome: TimeInterval = 0.3
    /// Root cover cross-fade between the bar and page slots.
    static let coverFadeOut: TimeInterval = 0.12
    static let coverFadeIn: TimeInterval = 0.18
    /// Root cover flight and its slightly longer settle window.
    static let coverFlight: TimeInterval = 0.32
    static let coverSettle: TimeInterval = 0.34
    /// Outer layout-animation window; lyric centering runs inside it.
    static let layoutSettle: TimeInterval = 0.45
    /// Active-line centering timer used within `layoutSettle`.
    static let lyricCentering: TimeInterval = 0.35
}

// MARK: - Lyrics Animation

enum LyricsAnimation {
    /// Active line highlight cross-fade.
    static let activeLineHighlight: TimeInterval = 0.12
    /// Line index change animation.
    static let lineChange: TimeInterval = 0.18
}

// MARK: - Animation Durations

enum AnimationDuration {
    static let quickDuration: TimeInterval = 0.1
    static let standardDuration: TimeInterval = 0.15
    static let mediumDuration: TimeInterval = 0.2
    static let immersiveTransition: TimeInterval = 0.25
    /// Artwork colour bleed; slower than the durations above so it reads as a bleed, not a flash.
    static let colorBleed: TimeInterval = 0.35
}

// MARK: - Delay Durations

enum TimeConstants {
    static let fiftyMilliseconds: UInt64 = 50_000_000
    static let oneHundredMilliseconds: UInt64 = 100_000_000
    static let searchDebounceDuration: UInt64 = 350_000_000
}

// MARK: - Default Playlists

enum DefaultPlaylists {
    static let favorites = "Favorites"
    static let mostPlayed = "Top 25 Most Played"
    static let recentlyPlayed = "Top 25 Recently Played"
}

extension DefaultPlaylists {
    static func displayName(for playlist: Playlist) -> String {
        guard playlist.type == .smart && !playlist.isUserEditable else { return playlist.name }
        return displayName(forStoredName: playlist.name)
    }

    static func displayName(forStoredName name: String) -> String {
        switch name {
        case DefaultPlaylists.favorites:
            return String(localized: "Favorites")
        case DefaultPlaylists.mostPlayed:
            return String(localized: "Top 25 Most Played")
        case DefaultPlaylists.recentlyPlayed:
            return String(localized: "Top 25 Recently Played")
        default:
            return name
        }
    }

    static func noSongsText(for playlist: Playlist) -> String {
        if playlist.type == .smart && !playlist.isUserEditable {
            switch playlist.name {
            case DefaultPlaylists.favorites:
                return String(localized: "No Favorite Songs")
            case DefaultPlaylists.mostPlayed:
                return String(localized: "No Frequently Played Songs")
            case DefaultPlaylists.recentlyPlayed:
                return String(localized: "No Recently Played Songs")
            default:
                return String(localized: "Empty Smart Playlist")
            }
        }
        return String(localized: "Empty Playlist")
    }
    
    static func emptyStateText(for playlist: Playlist) -> String {
        if playlist.type == .smart && !playlist.isUserEditable {
            switch playlist.name {
            case DefaultPlaylists.favorites:
                return String(localized: "Mark songs as favorites to see them here")
            case DefaultPlaylists.mostPlayed:
                return String(localized: "Songs played 5 or more times will appear here")
            case DefaultPlaylists.recentlyPlayed:
                return String(localized: "Songs played in the last week will appear here")
            default:
                return String(localized: "This smart playlist will update automatically based on its criteria")
            }
        }
        return String(localized: "Add some tracks to this playlist to get started")
    }
}

// MARK: - Global Event Notifications

extension Notification.Name {
    static let initialScanStarted = Notification.Name("initialScanStarted")
    static let checkInitialScanThreshold = Notification.Name("checkInitialScanThreshold")
    static let initialScanCompleted = Notification.Name("initialScanCompleted")
    static let foldersAddedToDatabase = Notification.Name("foldersAddedToDatabase")

    static let libraryDataDidChange = Notification.Name("LibraryDataDidChange")
    static let smartPlaylistPersistenceDidFinish = Notification.Name("SmartPlaylistPersistenceDidFinish")
    static let goToLibraryFilter = Notification.Name("GoToLibraryFilter")

    static let selectPlaylist = Notification.Name("SelectPlaylist")
    static let importPlaylists = Notification.Name("ImportPlaylists")
    static let exportPlaylists = Notification.Name("ExportPlaylists")
    
    static let navigateToPlaylists = Notification.Name("navigateToPlaylists")
    static let navigateToInternetRadio = Notification.Name("navigateToInternetRadio")
    
    static let playEntityTracks = Notification.Name("playEntityTracks")
    static let playPlaylistTracks = Notification.Name("playPlaylistTracks")
    static let playVisibleTrackTable = Notification.Name("playVisibleTrackTable")
    static let trackTableSortChanged = Notification.Name("trackTableSortChanged")
    static let trackTableRowSizeChanged = Notification.Name("trackTableRowSizeChanged")
    static let trackFavoriteStatusChanged = Notification.Name("trackFavoriteStatusChanged")
    /// Posted once a play has been recorded for a track (play_count incremented and
    /// last_played_date written), so listening-history-derived views can invalidate.
    static let trackPlayCountUpdated = Notification.Name("trackPlayCountUpdated")
    static let createPlaylistFromSelection = Notification.Name("createPlaylistFromSelection")
    
    static let focusSearchField = Notification.Name("FocusSearchField")

    static let toggleImmersivePlayer = Notification.Name("ToggleImmersivePlayer")
    static let openNowPlaying = Notification.Name("OpenNowPlaying")
}

// MARK: - Icon Helpers

extension Icons {
    static func repeatIcon(for mode: RepeatMode) -> String {
        switch mode {
        case .off:
            return Icons.repeatFill
        case .one:
            return Icons.repeat1Fill
        case .all:
            return Icons.repeatFill
        }
    }
    
    static func sortIcon(for isAscending: Bool) -> String {
        isAscending ? Icons.sortAscending : Icons.sortDescending
    }
    
    static func entityIcon(for entity: any Entity) -> String {
        if entity is ArtistEntity {
            return Icons.personFill
        } else if entity is AlbumEntity {
            return Icons.opticalDiscFill
        } else if entity is PlaylistEntity {
            return Icons.musicNoteList
        } else if let category = entity as? CategoryEntity {
            return category.filterType.icon
        } else if entity is FolderEntity {
            return Icons.folderFill
        }
        return Icons.musicNote
    }
    
    static func defaultPlaylistIcon(for playlist: Playlist) -> String {
        if playlist.type == .stations {
            return Icons.stationCollection
        }
        if playlist.type == .smart {
            if !playlist.isUserEditable {
                switch playlist.name {
                case DefaultPlaylists.favorites:
                    return Icons.starFill
                case DefaultPlaylists.mostPlayed:
                    return Icons.chartUptrendFill
                case DefaultPlaylists.recentlyPlayed:
                    return Icons.clockFill
                default:
                    return Icons.smartPlaylist
                }
            }
            // User-created smart playlists use the dedicated smart-playlist symbol
            return Icons.smartPlaylist
        }
        return Icons.musicNoteList
    }
}

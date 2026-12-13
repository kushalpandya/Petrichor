import SwiftUI

struct TrackTableView: View {
    let tracks: [Track]
    let playlistID: UUID?
    let entityID: UUID?
    let playbackTargetID: UUID?
    let grouping: TrackGrouping
    let fallbackSortOrder: [KeyPathComparator<Track>]
    let usesGlobalSortOrder: Bool
    // Queue source recorded when playing from this table (non-playlist tables); folder detail
    // views pass .folder so row playback keeps folder context, matching the header Play/Shuffle.
    let queueSource: PlaylistManager.QueueSource
    let onPlayTrack: (Track) -> Void
    let contextMenuItems: ([Track], PlaybackManager) -> [ContextMenuItem]
    @Binding var sortOrder: [KeyPathComparator<Track>]
    @Binding var tableRowSize: TableRowSize
    
    @EnvironmentObject var playbackManager: PlaybackManager
    @EnvironmentObject var playlistManager: PlaylistManager
    
    @State private var selection: Set<Track.ID> = []
    @State private var sortedTracks: [Track] = []
    @AppStorage("selectionFollowsPlayback")
    private var selectionFollowsPlayback = false
    /// Set around a programmatic selection change so it doesn't steal keyboard focus.
    @State private var selectionChangeIsFromPlayback = false
    /// Bumped to scroll the selected row into view (see `TableScrollHelper`).
    @State private var scrollToSelectionToken = 0
    @State private var artistTrackSections: [ArtistTrackSection] = []
    @State private var trackFavorites: [Int64: Bool] = [:]
    /// Ratings keyed by track ID (0 = unrated). Like `trackFavorites`, this is read directly
    /// by the cell closures: mutating a row inside `sortedTracks` keeps its identity, so
    /// the Table doesn't redraw that row's cells on its own.
    @State private var trackRatings: [Int64: Int] = [:]
    @State private var sortGeneration = 0
    @State private var artistGroupingGeneration = 0
    @FocusState private var isTableFocused: Bool

    @AppStorage("groupArtistTracksByAlbum")
    private var groupsArtistTracksByAlbum = true

    @AppStorage("artistAlbumGroupsAscending")
    private var artistAlbumGroupsAscending = true

    @AppStorage("artistAlbumGroupSortField")
    private var artistAlbumGroupSortField: ArtistAlbumGroupSortField = .albumName
    
    @State private var isCustomSort: Bool = false
    @State private var hasInitializedCustomization = false
    @State private var columnCustomization: TableColumnCustomization<Track> = {
        if let data = UserDefaults.standard.data(forKey: "trackTableColumnCustomizationData"),
           !data.isEmpty,
           let decoded = try? JSONDecoder().decode(TableColumnCustomization<Track>.self, from: data) {
            return decoded
        }
        return TableColumnCustomization<Track>()
    }()
    
    @AppStorage("trackTableColumnCustomizationData")
    private var columnCustomizationData = Data()

    // Two-line playlist rows ("Settings > Appearance") fold Rating, Album and Year into the
    // Title, Artist and Duration columns. They get their own column layout so the one-line
    // layout's saved columns are left alone.
    @AppStorage("playlistTwoLineRows")
    private var playlistTwoLineRows = false

    @AppStorage("trackTableTwoLineColumnCustomizationData")
    private var twoLineColumnCustomizationData = Data()

    @State private var twoLineColumnCustomization: TableColumnCustomization<Track> = {
        if let data = UserDefaults.standard.data(forKey: "trackTableTwoLineColumnCustomizationData"),
           !data.isEmpty,
           let decoded = try? JSONDecoder().decode(TableColumnCustomization<Track>.self, from: data) {
            return decoded
        }
        return TableColumnCustomization<Track>()
    }()
    
    private static let trackFont = Font.system(size: 13, weight: .regular)
    private static let currentTrackFont = Font.system(size: 13, weight: .medium)
    private static let currentTrackTitleFont = Font.system(size: 13, weight: .bold)
    private static let secondLineFont = Font.system(size: 11, weight: .regular)

    // MARK: - Two-line rows

    /// Playlists only: the tables that have a `playlistID` (Playlists tab, and a playlist
    /// shown on Home).
    private var twoLineLayout: Bool {
        playlistID != nil && playlistTwoLineRows
    }

    private var effectiveRowHeight: CGFloat {
        // Two lines of text need more than the compact row's 28 points.
        twoLineLayout ? max(tableRowSize.rowHeight, 40) : tableRowSize.rowHeight
    }

    private var activeColumnCustomization: Binding<TableColumnCustomization<Track>> {
        guard twoLineLayout else { return $columnCustomization }
        return Binding(
            get: { twoLineColumnCustomization },
            set: { newValue in
                twoLineColumnCustomization = newValue
                if let data = try? JSONEncoder().encode(newValue) {
                    twoLineColumnCustomizationData = data
                }
            }
        )
    }

    /// In two-line rows the Artist column also holds the album and sorts four ways
    /// (see `ArtistAlbumSortState`); the table is shown a placeholder sort for its header.
    private var tableSortOrder: Binding<[KeyPathComparator<Track>]> {
        guard twoLineLayout else { return $sortOrder }
        return Binding(
            get: { ArtistAlbumSortState.tableSortOrder(for: sortOrder) },
            set: { newValue in
                sortOrder = ArtistAlbumSortState.sortOrder(fromTable: newValue, current: sortOrder)
            }
        )
    }

    private var artistColumnTitle: String {
        guard twoLineLayout else { return String(localized: "Artist") }
        // Name the field the column is sorted by first.
        let albumFirst = ArtistAlbumSortState(sortOrder: sortOrder)?.isAlbum ?? false
        return albumFirst
            ? String(localized: "Album / Artist")
            : String(localized: "Artist / Album")
    }

    private var artistColumnKey: KeyPath<Track, String> {
        twoLineLayout ? \Track.sortableArtistAlbumColumn : \Track.artist
    }

    /// The rating control under the title exists in two-line rows only.
    private func titleRatingAction(for track: Track) -> ((Int?) -> Void)? {
        guard twoLineLayout else { return nil }
        return { newRating in
            playlistManager.setRating(newRating, for: track)
        }
    }

    @ViewBuilder
    private func artistCell(_ track: Track) -> some View {
        let font = isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont
        if twoLineLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.displayArtist)
                    .font(font)
                    .lineLimit(1)
                Text(track.displayAlbum)
                    .font(Self.secondLineFont)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(track.displayArtist)
                .font(font)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func durationCell(_ track: Track) -> some View {
        let font = isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont
        if twoLineLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(HelperUtils.formattedDuration(track.duration))
                    .font(font)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
                if !track.year.isEmpty, track.year != LibraryFilterType.years.unknownPlaceholder {
                    Text(track.year)
                        .font(Self.secondLineFont)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(HelperUtils.formattedDuration(track.duration))
                .font(font)
                .foregroundColor(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var body: some View {
        // The long modifier chain lives in `trackTable`; the selection-follow modifiers are
        // kept out of it because one more modifier there exceeds the type checker's limits.
        trackTable
            .background(TableScrollHelper(trigger: scrollToSelectionToken))
            .onChange(of: playbackManager.currentTrack?.id) {
                followPlayback()
            }
            .onChange(of: selectionFollowsPlayback) { _, enabled in
                if enabled { followPlayback() }
            }
            .onDisappear {
                // Don't leave this table's selection behind for Cmd+I.
                NotificationCenter.default.post(
                    name: .trackSelectionChanged,
                    object: nil,
                    userInfo: ["tracks": [Track]()]
                )
            }
    }

    private var trackTable: some View {
        tableView
            .focused($isTableFocused)
            .contextMenu(forSelectionType: Track.ID.self) { selectedIDs in
                let selectedTracks = displayedTracks.filter { selectedIDs.contains($0.id) }
                if !selectedTracks.isEmpty {
                    ForEach(contextMenuItems(selectedTracks, playbackManager), id: \.id) { item in
                        contextMenuItem(item)
                    }
                }
            } primaryAction: { selectedIDs in
                if let trackID = selectedIDs.first,
                   let track = tracks.first(where: { $0.id == trackID }) {
                    handleDoubleTap(on: track)
                }
            }
            .onChange(of: columnCustomization) { _, newValue in
                if hasInitializedCustomization {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        self.saveColumnCustomization(newValue)
                    }
                }
            }
            .onChange(of: sortOrder) { oldValue, newValue in
                if oldValue != newValue {
                    // Table column header click overrides custom sort
                    if isCustomSort {
                        isCustomSort = false
                    }

                    if let playlistID = playlistID {
                        PlaylistSortManager.shared.setSortField(TrackSortField.detect(from: newValue), for: playlistID)
                        PlaylistSortManager.shared.setSortAscending(TrackSortField.isAscending(from: newValue), for: playlistID)
                    }

                    performBackgroundSort(with: newValue)

                    if usesGlobalSortOrder {
                        saveSortOrderToUserDefaults(newValue, key: "trackTableSortOrder")

                        NotificationCenter.default.post(
                            name: .trackTableSortChanged,
                            object: nil,
                            userInfo: ["sortOrder": newValue, "fromTable": true]
                        )
                    }
                }
            }
            .onChange(of: tracks) { _, newTracks in
                guard !newTracks.isEmpty else {
                    sortGeneration += 1
                    sortedTracks = []
                    trackFavorites = [:]
                    trackRatings = [:]
                    return
                }

                // Re-sync custom sort state for the current playlist
                if let playlistID = playlistID {
                    isCustomSort = PlaylistSortManager.shared.getSortField(for: playlistID) == .custom
                }

                if isCustomSort {
                    sortGeneration += 1
                    sortedTracks = newTracks
                } else {
                    performBackgroundSort(with: sortOrder)
                }

                trackFavorites = Dictionary(uniqueKeysWithValues:
                    newTracks.compactMap { track in
                        guard let trackId = track.trackId else { return nil }
                        return (trackId, track.isFavorite)
                    }
                )
                trackRatings = Dictionary(uniqueKeysWithValues:
                    newTracks.compactMap { track in
                        guard let trackId = track.trackId else { return nil }
                        return (trackId, track.rating ?? 0)
                    }
                )
            }
            .onChange(of: selection) { oldValue, newValue in
                handleSelectionChange(from: oldValue, to: newValue)
            }
            .onChange(of: sortedTracks) {
                rebuildArtistTrackSections()
            }
            .onChange(of: fallbackSortOrder) {
                rebuildArtistTrackSections()
            }
            .onChange(of: artistAlbumGroupSortField) {
                rebuildArtistTrackSections()
            }
            .onChange(of: artistAlbumGroupsAscending) {
                rebuildArtistTrackSections()
            }
            .onAppear {
                initializeSortedTracks()
                rebuildArtistTrackSections()
                hasInitializedCustomization = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .playEntityTracks)) { notification in
                handlePlayEntityNotification(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .playPlaylistTracks)) { notification in
                handlePlayPlaylistNotification(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .playVisibleTrackTable)) { notification in
                handlePlayVisibleTracksNotification(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .trackTableSortChanged)) { notification in
                handleSortChangedNotification(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .trackTableRowSizeChanged)) { notification in
                handleRowSizeChangedNotification(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .trackFavoriteStatusChanged)) { notification in
                handleTrackFavoriteStatusChanged(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .trackRatingChanged)) { notification in
                handleTrackRatingChanged(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .createPlaylistFromSelection)) { _ in
                if !selection.isEmpty {
                    let selectedTracks = displayedTracks.filter { selection.contains($0.id) }
                    if !selectedTracks.isEmpty {
                        playlistManager.showCreatePlaylistModal(with: selectedTracks)
                    }
                }
            }
    }
    
    private var tableView: some View {
        Table(
            of: Track.self,
            selection: $selection,
            sortOrder: tableSortOrder,
            columnCustomization: activeColumnCustomization
        ) {
            Group {
                // Track Number
                TableColumn("#", value: \.sortableTrackNumber) { track in
                    Text(track.trackNumber.map(String.init) ?? "")
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 20)
                .customizationID("trackNumber")
                .defaultVisibility(.hidden)
                
                // Favorite
                TableColumn("★", value: \.sortableIsFavorite) { track in
                    FavoriteButtonCell(
                        track: track,
                        isFavorite: isFavorite(track)
                    )
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .width(15)
                .customizationID("favorite")
                .defaultVisibility(.hidden)

                // Rating
                TableColumn("Rating", value: \.sortableRating) { track in
                    RatingStarsCell(rating: displayedRating(track)) { newRating in
                        playlistManager.setRating(newRating, for: track)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 70, ideal: 80)
                .customizationID("rating")
                .defaultVisibility(.hidden)
                
                // Disc Number
                TableColumn("Disc", value: \.sortableDiscNumber) { track in
                    Text(track.discNumber.map(String.init) ?? "")
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 20)
                .customizationID("discNumber")
                .defaultVisibility(.hidden)
            }
            
            Group {
                // Title
                TableColumn("Title", value: \.title) { track in
                    TrackTitleCell(
                        tableRowSize: tableRowSize,
                        track: track,
                        isCurrentTrack: isCurrentTrack(track),
                        isPlaying: isPlaying(track),
                        isSelected: selection.contains(track.id),
                        handlePlayTrack: handlePlayTrack,
                        handleTogglePlayPause: { playbackManager.togglePlayPause() },
                        rating: displayedRating(track),
                        onRate: titleRatingAction(for: track)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 200)
                .customizationID("title")
                .defaultVisibility(.visible)
                
                // Artist
                TableColumn(artistColumnTitle, value: artistColumnKey) { track in
                    artistCell(track)
                }
                .width(min: 100)
                .customizationID("artist")
                .defaultVisibility(.visible)
                
                // Album
                TableColumn("Album", value: \.album) { track in
                    Text(track.displayAlbum)
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 100)
                .customizationID("album")
                .defaultVisibility(twoLineLayout ? .hidden : .visible)
                
                // Genre
                TableColumn("Genre", value: \.genre) { track in
                    Text(track.displayGenre)
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 80)
                .customizationID("genre")
                .defaultVisibility(.hidden)
                
                // Year
                TableColumn("Year", value: \.year) { track in
                    Text(track.displayYear)
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 40)
                .customizationID("year")
                .defaultVisibility(twoLineLayout ? .hidden : .visible)
                
                // Composer
                TableColumn("Composer", value: \.composer) { track in
                    Text(track.displayComposer)
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 100)
                .customizationID("composer")
                .defaultVisibility(.hidden)
            }
            
            Group {
                // Filename
                TableColumn("Filename", value: \.filename) { track in
                    Text(track.filename)
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 200)
                .customizationID("filename")
                .defaultVisibility(.hidden)
                
                // Date Added
                TableColumn("Date Added", value: \.sortableDateAdded) { track in
                    Text(track.dateAdded.map(formatDate) ?? "")
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 100)
                .customizationID("dateAdded")
                .defaultVisibility(.hidden)

                // Last Played
                TableColumn("Last Played", value: \.sortableLastPlayedDate) { track in
                    Text(track.lastPlayedDate.map(formatLastPlayed) ?? "")
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 100)
                .customizationID("lastPlayedDate")
                .defaultVisibility(.hidden)

                // Play Count
                TableColumn("Plays", value: \.playCount) { track in
                    Text(track.playCount > 0 ? String(track.playCount) : "")
                        .font(isCurrentTrack(track) ? Self.currentTrackFont : Self.trackFont)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 40)
                .customizationID("playCount")
                .defaultVisibility(.hidden)
                
                // Duration
                TableColumn("Duration", value: \.duration) { track in
                    durationCell(track)
                }
                .width(min: 40)
                .customizationID("duration")
                .defaultVisibility(.visible)
            }
        } rows: {
            if effectiveGrouping == .albumAndDisc {
                ForEach(artistTrackSections) { section in
                    Section {
                        ForEach(section.tracks) { track in
                            TableRow(track)
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let albumName = section.albumName,
                               let albumTracks = section.albumTracks {
                                HStack(spacing: 6) {
                                    Button {
                                        playAlbum(albumTracks)
                                    } label: {
                                        Image(systemName: "play.circle")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.tint)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Play \(albumName)")
                                    .accessibilityLabel("Play \(albumName)")

                                    Text(albumName)
                                        .font(.system(size: 14, weight: .semibold))
                                }
                            }
                            if let discNumber = section.discNumber {
                                Text("Disc \(discNumber)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else if showsDiscGroups {
                ForEach(discGroups) { group in
                    Section {
                        ForEach(group.tracks) { track in
                            TableRow(track)
                        }
                    } header: {
                        Text("Disc \(group.number)")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
            } else {
                ForEach(sortedTracks) { track in
                    TableRow(track)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, effectiveRowHeight)
    }

    private var showsDiscGroups: Bool {
        effectiveGrouping == .disc && discGroups.count > 1
    }

    private var discGroups: [DiscGroup] {
        Dictionary(grouping: sortedTracks, by: \.normalizedDiscNumber)
            .map { DiscGroup(number: $0.key, tracks: $0.value) }
            .sorted { isDiscSortDescending ? $0.number > $1.number : $0.number < $1.number }
    }

    private var displayedTracks: [Track] {
        if effectiveGrouping == .albumAndDisc {
            return artistTrackSections.flatMap(\.tracks)
        }
        return showsDiscGroups ? discGroups.flatMap(\.tracks) : sortedTracks
    }

    private var effectiveGrouping: TrackGrouping {
        if grouping == .albumAndDisc && !groupsArtistTracksByAlbum {
            return .none
        }
        return grouping
    }

    private var isDiscSortDescending: Bool {
        TrackSortField.detect(from: sortOrder) == .discNumber
            && !TrackSortField.isAscending(from: sortOrder)
    }
    
    // MARK: - Helper Methods
    
    private func initializeSortedTracks() {
        // Check for custom sort on playlists (position-based order from DB)
        if let playlistID = playlistID,
           PlaylistSortManager.shared.getSortField(for: playlistID) == .custom {
            isCustomSort = true
            sortedTracks = tracks
            return
        }

        // Follow overridden sort order for entities and playlists
        if !usesGlobalSortOrder || entityID != nil || playlistID != nil {
            sortedTracks = tracks.sorted(using: sortOrder)
            return
        }

        let globalSortOrder = TrackSortPreferences.loadGlobal()
        sortOrder = globalSortOrder
        sortedTracks = tracks.sorted(using: globalSortOrder)
    }
    
    private func handlePlayTrack(_ track: Track) {
        playlistManager.playTrack(track, fromTracks: displayedTracks)
        
        if let playlistID = playlistID,
           let playlist = playlistManager.playlists.first(where: { $0.id == playlistID }) {
            playlistManager.currentPlaylist = playlist
            playlistManager.currentQueueSource = .playlist
        } else {
            playlistManager.currentQueueSource = queueSource
        }
    }

    // MARK: - Sorting Helpers
    
    private func performBackgroundSort(with newSortOrder: [KeyPathComparator<Track>]) {
        sortGeneration += 1
        let generation = sortGeneration

        if isCustomSort {
            sortedTracks = tracks
            return
        }

        let initialTracks = tracks

        Task.detached(priority: .userInitiated) {
            let sorted = initialTracks.sorted(using: newSortOrder)
            await MainActor.run {
                guard generation == self.sortGeneration else { return }
                self.sortedTracks = sorted
            }
        }
    }

    private func saveSortOrderToUserDefaults(_ sortOrder: [KeyPathComparator<Track>], key: String = "trackTableSortOrder") {
        TrackSortPreferences.save(sortOrder, key: key)
    }
    
    // MARK: - Column Customization Persistence

    private func saveColumnCustomization(_ newValue: TableColumnCustomization<Track>) {
        do {
            let data = try JSONEncoder().encode(newValue)
            columnCustomizationData = data
        } catch {
            Logger.warning("Failed to encode TableColumnCustomization: \(error)")
        }
    }
    
    // MARK: - Notification Handlers
        
    private func handlePlayEntityNotification(_ notification: Notification) {
        guard !sortedTracks.isEmpty,
              let notificationEntityId = notification.userInfo?["entityId"] as? String,
              entityID?.uuidString == notificationEntityId else { return }
        
        let shuffle = notification.userInfo?["shuffle"] as? Bool ?? false
        playlistManager.isShuffleEnabled = shuffle
        
        var tracksForPlayback = displayedTracks
        if shuffle {
            tracksForPlayback.shuffle()
        }
        
        if let firstTrack = tracksForPlayback.first {
            playlistManager.playTrack(firstTrack, fromTracks: tracksForPlayback)
            playlistManager.currentQueueSource = queueSource
        }
    }
    
    private func handlePlayPlaylistNotification(_ notification: Notification) {
        guard let notificationPlaylistID = notification.userInfo?["playlistID"] as? UUID,
              notificationPlaylistID == playlistID,
              !sortedTracks.isEmpty,
              let playlist = playlistManager.playlists.first(where: { $0.id == playlistID }) else { return }
        
        let shuffle = notification.userInfo?["shuffle"] as? Bool ?? false
        playlistManager.isShuffleEnabled = shuffle
        
        var tracksForPlayback = sortedTracks
        if shuffle {
            tracksForPlayback.shuffle()
        }
        
        if let firstTrack = tracksForPlayback.first {
            playlistManager.playTrack(firstTrack, fromTracks: tracksForPlayback)
            playlistManager.currentPlaylist = playlist
            playlistManager.currentQueueSource = .playlist
        }
    }

    private func handleSortChangedNotification(_ notification: Notification) {
        guard usesGlobalSortOrder || playlistID != nil else { return }

        // Handle custom sort flag from dropdown
        if let customSort = notification.userInfo?["isCustomSort"] as? Bool {
            isCustomSort = customSort
            if customSort {
                sortGeneration += 1
                sortedTracks = tracks
                return
            }
        }

        if let newSortOrder = notification.userInfo?["sortOrder"] as? [KeyPathComparator<Track>] {
            sortOrder = newSortOrder

            if let userDefaultsKey = notification.userInfo?["userDefaultsKey"] as? String {
                saveSortOrderToUserDefaults(newSortOrder, key: userDefaultsKey)
            } else {
                saveSortOrderToUserDefaults(newSortOrder)
            }
        }
    }

    private func handleRowSizeChangedNotification(_ notification: Notification) {
        if let newRowSize = notification.userInfo?["rowSize"] as? TableRowSize {
            tableRowSize = newRowSize
        }
    }
    
    private func handleTrackFavoriteStatusChanged(_ notification: Notification) {
        guard let updatedTrack = notification.userInfo?["track"] as? Track,
              let trackId = updatedTrack.trackId else { return }
        
        trackFavorites[trackId] = updatedTrack.isFavorite
        
        guard let index = sortedTracks.firstIndex(where: { $0.trackId == trackId }) else { return }
        sortGeneration += 1
        
        // Check if we're sorted by favorites
        let isSortedByFavorites = TrackSortField.detect(from: sortOrder) == .favorite
        
        if isSortedByFavorites {
            // Create new array to ensure SwiftUI Table updates as
            // in-place mutation + sort doesn't trigger proper view refresh on macOS 14/15
            var updatedTracks = sortedTracks
            updatedTracks[index].isFavorite = updatedTrack.isFavorite
            sortedTracks = updatedTracks.sorted(using: sortOrder)
        } else {
            sortedTracks[index].isFavorite = updatedTrack.isFavorite
        }
        rebuildArtistTrackSections()
    }
}

private extension TrackTableView {
    func handleTrackRatingChanged(_ notification: Notification) {
        guard let updatedTrack = notification.userInfo?["track"] as? Track,
              let trackId = updatedTrack.trackId,
              let index = sortedTracks.firstIndex(where: { $0.trackId == trackId }) else { return }

        trackRatings[trackId] = updatedTrack.rating ?? 0
        sortGeneration += 1

        if TrackSortField.detect(from: sortOrder) == .rating {
            // New array so the Table refreshes after the re-sort (see the favorites handler).
            var updatedTracks = sortedTracks
            updatedTracks[index].rating = updatedTrack.rating
            sortedTracks = updatedTracks.sorted(using: sortOrder)
        } else {
            sortedTracks[index].rating = updatedTrack.rating
        }
        rebuildArtistTrackSections()
    }

    func rebuildArtistTrackSections() {
        artistGroupingGeneration += 1
        let generation = artistGroupingGeneration

        guard grouping == .albumAndDisc else {
            artistTrackSections = []
            return
        }

        let tracks = sortedTracks
        let usesDefaultOrdering = sortOrder == Track.artistSortOrder
        let fallbackSortOrder = fallbackSortOrder
        let albumSortField = artistAlbumGroupSortField
        let albumsAscending = artistAlbumGroupsAscending
        let discsAscending = !isDiscSortDescending

        Task.detached(priority: .userInitiated) {
            let groups = ArtistTrackGrouper.groups(
                from: tracks,
                usesDefaultOrdering: usesDefaultOrdering,
                fallbackSortOrder: fallbackSortOrder,
                albumSortField: albumSortField,
                albumsAscending: albumsAscending,
                discsAscending: discsAscending
            )
            let sections = ArtistTrackGrouper.sections(from: groups)
            await MainActor.run {
                guard generation == self.artistGroupingGeneration else { return }
                self.artistTrackSections = sections
            }
        }
    }

    @ViewBuilder
    func contextMenuItem(_ item: ContextMenuItem) -> some View {
        ContextMenuItemView(item: item)
    }

    func handlePlayVisibleTracksNotification(_ notification: Notification) {
        guard let targetID = notification.userInfo?["targetID"] as? UUID,
              targetID == playbackTargetID,
              let firstTrack = displayedTracks.first else { return }
        playlistManager.isShuffleEnabled = false
        playlistManager.currentQueueSource = queueSource
        playlistManager.playTrack(firstTrack, fromTracks: displayedTracks)
    }

    func handleDoubleTap(on track: Track) {
        if isCurrentTrack(track) {
            playbackManager.togglePlayPause()
        } else {
            handlePlayTrack(track)
        }
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    func formatDate(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }

    static let lastPlayedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    func formatLastPlayed(_ date: Date) -> String {
        Self.lastPlayedFormatter.string(from: date)
    }

    func playAlbum(_ albumTracks: [Track]) {
        guard let firstTrack = albumTracks.first else { return }
        playlistManager.isShuffleEnabled = false
        playlistManager.currentQueueSource = queueSource
        playlistManager.playTrack(firstTrack, fromTracks: albumTracks)
    }

    private func handleSelectionChange(from oldValue: Set<Track.ID>, to newValue: Set<Track.ID>) {
        guard oldValue != newValue else { return }
        let fromPlayback = selectionChangeIsFromPlayback
        selectionChangeIsFromPlayback = false
        postSelectionChanged()
        guard !newValue.isEmpty, !fromPlayback else { return }
        isTableFocused = true
    }

    private func postSelectionChanged() {
        let selected = sortedTracks.filter { selection.contains($0.id) }
        NotificationCenter.default.post(
            name: .trackSelectionChanged,
            object: nil,
            userInfo: ["tracks": selected]
        )
    }

    /// "Selection follows playback": select the playing track when it is in this view.
    private func followPlayback() {
        guard selectionFollowsPlayback,
              let match = sortedTracks.first(where: { isCurrentTrack($0) }),
              selection != [match.id]
        else { return }

        selectionChangeIsFromPlayback = true
        selection = [match.id]
        scrollToSelectionToken += 1
    }

    func isCurrentTrack(_ track: Track) -> Bool {
        guard let currentTrack = playbackManager.currentTrack else { return false }
        if let currentId = currentTrack.trackId, let trackId = track.trackId {
            return currentId == trackId
        }
        return currentTrack.url.path == track.url.path
    }

    func isPlaying(_ track: Track) -> Bool {
        isCurrentTrack(track) && playbackManager.isPlaying
    }

    func isFavorite(_ track: Track) -> Bool {
        guard let trackId = track.trackId else { return track.isFavorite }
        return trackFavorites[trackId] ?? track.isFavorite
    }

    func displayedRating(_ track: Track) -> Int? {
        guard let trackId = track.trackId, let rating = trackRatings[trackId] else { return track.rating }
        return rating > 0 ? rating : nil
    }
}

// MARK: - Track Artwork Cache

final class TrackArtworkCache: @unchecked Sendable {
    static let shared = TrackArtworkCache()
    private let cache = NSCache<NSString, NSImage>()
    private let loadQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        queue.qualityOfService = .utility
        return queue
    }()

    private static let pixelSize = Int(ViewDefaults.listArtworkSize * 2)
    private static let bytesPerImage = pixelSize * pixelSize * 4

    init() {
        cache.countLimit = 500
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    func artworkIdentity(for track: Track) -> String {
        let trackIdentity = track.trackId?.description ?? track.url.path
        let fingerprint = track.artworkFingerprint ?? "none"
        return "\(trackIdentity)-\(fingerprint)-trackCell"
    }

    private func cacheKey(for track: Track) -> NSString {
        artworkIdentity(for: track) as NSString
    }

    func getCachedImage(for track: Track) -> NSImage? {
        cache.object(forKey: cacheKey(for: track))
    }

    func loadImage(for track: Track) async -> NSImage? {
        let key = cacheKey(for: track)

        if let cached = cache.object(forKey: key) {
            return cached
        }

        return await loadQueue.renderArtwork { [self] in
            // Re-check cache — another operation may have loaded it while queued
            if let cached = cache.object(forKey: key) {
                return cached
            }

            // Decode with NSImage(data:) and resize via CGContext to avoid
            // CGImageSource errors under concurrent load from rapid scrolling
            guard let data = track.albumArtworkData,
                  let nsImage = NSImage(data: data),
                  let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return nil
            }

            let size = Int(ViewDefaults.listArtworkSize * 2)
            guard let context = CGContext(
                data: nil,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return nil }

            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

            guard let resizedCG = context.makeImage() else { return nil }

            let result = NSImage(cgImage: resizedCG, size: NSSize(width: size, height: size))
            cache.setObject(result, forKey: key, cost: Self.bytesPerImage)
            return result
        }
    }
}

// MARK: - Title Cell with Artwork & Playback Controls

private struct TrackTitleCell: View {
    let tableRowSize: TableRowSize
    let track: Track
    let isCurrentTrack: Bool
    let isPlaying: Bool
    let isSelected: Bool
    let handlePlayTrack: (Track) -> Void
    let handleTogglePlayPause: () -> Void
    /// Two-line rows only: the star rating shown under the title (`onRate` nil = hidden).
    var rating: Int?
    var onRate: ((Int?) -> Void)?

    @State private var artworkImage: NSImage?

    var body: some View {
        HStack(spacing: 8) {
            if tableRowSize == .expanded {
                ZStack {
                    if let image = artworkImage {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: ViewDefaults.listArtworkSize, height: ViewDefaults.listArtworkSize)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    } else {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.gray.opacity(0.2))
                            .frame(width: ViewDefaults.listArtworkSize, height: ViewDefaults.listArtworkSize)
                            .overlay(
                                Image(systemName: Icons.musicNote)
                                    .font(.system(size: 18))
                                    .foregroundColor(.secondary)
                            )
                    }

                    if isCurrentTrack || isSelected {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.black.opacity(0.5))
                            .frame(width: ViewDefaults.listArtworkSize, height: ViewDefaults.listArtworkSize)

                        Button(action: handleButtonAction) {
                            Image(systemName: buttonIcon)
                                .font(.system(size: 20))
                                .foregroundColor(.white)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(width: ViewDefaults.listArtworkSize, height: ViewDefaults.listArtworkSize)
                .animation(.none, value: isSelected)
            } else if tableRowSize == .compact {
                ZStack {
                    Image(systemName: Icons.playFill)
                        .font(.system(size: 14))
                        .foregroundColor(.clear)
                        .frame(width: 20, height: 20)

                    if isSelected || isCurrentTrack {
                        Button(action: handleButtonAction) {
                            Image(systemName: buttonIcon)
                                .font(.system(size: 14))
                                .foregroundColor(.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .animation(.none, value: isSelected)
            }

            // Title text, with the rating beneath it in two-line rows
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.system(size: 13, weight: isCurrentTrack ? .bold : .regular))
                    .lineLimit(1)
                    .animation(.none, value: isSelected)

                if let onRate {
                    RatingStarsCell(rating: rating, onSet: onRate)
                }
            }

            Spacer()
        }
        .task(id: TrackArtworkCache.shared.artworkIdentity(for: track)) {
            await loadArtwork()
        }
    }

    // MARK: - Private Helpers

    private func loadArtwork() async {
        // Serve from cache synchronously to avoid flicker on re-render
        if let cached = TrackArtworkCache.shared.getCachedImage(for: track) {
            artworkImage = cached
            return
        }

        artworkImage = nil
        let image = await TrackArtworkCache.shared.loadImage(for: track)

        if !Task.isCancelled {
            artworkImage = image
        }
    }

    private func handleButtonAction() {
        if isCurrentTrack {
            handleTogglePlayPause()
        } else {
            handlePlayTrack(track)
        }
    }

    private var buttonIcon: String {
        if isCurrentTrack && isPlaying {
            return Icons.pauseFill
        } else {
            return Icons.playFill
        }
    }
}

// MARK: - Favorite Button Cell

private struct FavoriteButtonCell: View {
    let track: Track
    let isFavorite: Bool
    
    @EnvironmentObject var playlistManager: PlaylistManager
    
    var body: some View {
        Button(action: {
            playlistManager.toggleFavorite(for: track, currentState: isFavorite)
        }, label: {
            Image(systemName: isFavorite ? Icons.starFill : Icons.star)
                .font(.system(size: 13))
                .foregroundColor(isFavorite ? .yellow : .secondary)
        })
        .buttonStyle(.plain)
    }
}

// MARK: - Track Extension for Sorting

extension Track {
    static var artistSortOrder: [KeyPathComparator<Track>] {
        [KeyPathComparator(\Track.sortableTrackNumber, order: .forward)]
    }

    static var albumSortOrder: [KeyPathComparator<Track>] {
        [
            KeyPathComparator(\Track.normalizedDiscNumber, order: .forward),
            KeyPathComparator(\Track.sortableTrackNumber, order: .forward)
        ]
    }

    var normalizedDiscNumber: Int {
        max(discNumber ?? 1, 1)
    }

    var sortableTrackNumber: Int {
        trackNumber ?? Int.max
    }
    
    var sortableDiscNumber: Int {
        discNumber ?? Int.max
    }
    
    var sortableDateAdded: Date {
        dateAdded ?? Date.distantPast
    }
    
    var sortableIsFavorite: Int {
        isFavorite ? 0 : 1
    }

    /// Unrated tracks sort as 0 stars.
    var sortableRating: Int {
        rating ?? 0
    }
}

/// Row of five clickable stars. Click a star to set that rating; click the star matching
/// the current rating to clear it. Unrated tracks show nothing until the row is hovered.
struct RatingStarsCell: View {
    let rating: Int?
    let onSet: (Int?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var hoveredStar: Int?

    private var current: Int { rating ?? 0 }

    /// Bright green in light mode (#22C52A, deliberately not pure #00FF00), where yellow
    /// stars wash out on a white background; the usual yellow in dark mode.
    private var filledColor: Color {
        colorScheme == .light ? Color(red: 0.133, green: 0.773, blue: 0.166) : .yellow
    }

    /// Stars to draw as filled: the hover preview while pointing at one, else the rating.
    private var displayed: Int { hoveredStar ?? current }

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    onSet(star == current ? nil : star)
                } label: {
                    Image(systemName: star <= displayed ? "star.fill" : "star")
                        .font(.system(size: 10))
                        .foregroundColor(star <= displayed ? filledColor : .secondary.opacity(0.4))
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside {
                        hoveredStar = star
                    } else if hoveredStar == star {
                        hoveredStar = nil
                    }
                }
                .help(star == current
                      ? String(localized: "Clear rating")
                      : String(localized: "\(star) of 5 stars"))
            }
        }
        // Unrated tracks stay visually quiet until hovered; the invisible stars still
        // occupy the row so hovering them reveals the control.
        .opacity(current > 0 || isHovering ? 1 : 0)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

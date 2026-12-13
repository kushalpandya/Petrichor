//
// PlaylistManager class extension
//
// This extension contains methods for updating individual tracks based on user
// interaction events like marking as favorite, play count, last played, etc.
// The methods internally also use DatabaseManager methods to work with database.
//

import Foundation
import GRDB

extension PlaylistManager {
    func reconcileRelocatedTracks() {
        var trackIds = Set(currentQueue.compactMap(\.trackId))
        if let currentTrackId = audioPlayer?.currentTrack?.trackId {
            trackIds.insert(currentTrackId)
        }
        guard !trackIds.isEmpty else { return }

        let relocatedTracks = libraryManager?.databaseManager.getTracks(byIds: Array(trackIds)) ?? []
        let tracksById = Dictionary(uniqueKeysWithValues: relocatedTracks.compactMap { track in
            track.trackId.map { ($0, track) }
        })
        for index in currentQueue.indices {
            guard let trackId = currentQueue[index].trackId,
                  let relocatedTrack = tracksById[trackId] else { continue }
            currentQueue[index] = relocatedTrack
        }

        if let trackId = audioPlayer?.currentTrack?.trackId,
           let relocatedTrack = tracksById[trackId] {
            audioPlayer?.currentTrack = relocatedTrack
        }
    }

    func updateTrackFavoriteStatus(track: Track, isFavorite: Bool) async {
        guard let trackId = track.trackId else {
            Logger.error("Cannot update favorite - track has no database ID")
            return
        }

        let updatedTrack = track.withFavoriteStatus(isFavorite)

        do {
            if let dbManager = libraryManager?.databaseManager {
                try await dbManager.updateTrackFavoriteStatus(trackId: trackId, isFavorite: isFavorite)

                Logger.info("Updated favorite status for track: \(track.title) to \(isFavorite)")
                
                await handleTrackPropertyUpdate(updatedTrack)
                
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .trackFavoriteStatusChanged,
                        object: nil,
                        userInfo: ["track": updatedTrack]
                    )
                }
                
                if let favoritesIndex = playlists.firstIndex(where: {
                    $0.name == DefaultPlaylists.favorites && $0.type == .smart
                }) {
                    Task.detached(priority: .background) { [weak self] in
                        guard let self = self else { return }
                        await self.loadSmartPlaylistTracks(self.playlists[favoritesIndex])
                    }
                }
            }
        } catch {
            Logger.error("Failed to update favorite status: \(error)")
        }
    }

    /// Set (1-5) or clear (nil) the rating of one or more tracks, in the database and, for
    /// MP3 files, in the file's tags. See `LibraryManager.setRating`.
    func setRating(_ rating: Int?, for tracks: [Track]) {
        libraryManager?.setRating(rating, for: tracks)
    }

    func setRating(_ rating: Int?, for track: Track) {
        setRating(rating, for: [track])
    }

    /// Database side of `setRating`.
    func updateTrackRatings(_ rating: Int?, for tracks: [Track]) async {
        for track in tracks {
            await updateTrackRating(track: track, rating: rating)
        }
    }

    /// Swaps edited tracks into the playlists that already hold copies of them and refreshes
    /// smart playlists (their rules may match the new tag values).
    @MainActor
    func replaceTracksInPlaylists(with updatedTracks: [Track]) {
        let updatedById = Dictionary(uniqueKeysWithValues: updatedTracks.compactMap { track in
            track.trackId.map { ($0, track) }
        })
        guard !updatedById.isEmpty else { return }

        for index in playlists.indices where playlists[index].type == .regular {
            var tracks = playlists[index].tracks
            var changed = false
            for trackIndex in tracks.indices {
                if let trackId = tracks[trackIndex].trackId, let updated = updatedById[trackId] {
                    tracks[trackIndex] = updated
                    changed = true
                }
            }
            if changed { playlists[index].tracks = tracks }
        }

        updateSmartPlaylists()
    }

    func updateTrackRating(track: Track, rating: Int?) async {
        guard let trackId = track.trackId else {
            Logger.error("Cannot update rating - track has no database ID")
            return
        }
        if let rating, !(1...5).contains(rating) {
            Logger.error("Ignoring out-of-range rating: \(rating)")
            return
        }
        guard let dbManager = libraryManager?.databaseManager else { return }

        let updatedTrack = track.withRating(rating)

        do {
            try await dbManager.updateTrackRating(trackId: trackId, rating: rating)
            Logger.info("Updated rating for track: \(track.title) to \(rating.map(String.init) ?? "none")")

            await handleTrackPropertyUpdate(updatedTrack)

            await MainActor.run {
                NotificationCenter.default.post(
                    name: .trackRatingChanged,
                    object: nil,
                    userInfo: ["track": updatedTrack]
                )
            }

            updateSmartPlaylistCounts()

            // Auto-updating smart playlists that filter on rating may gain or lose this track.
            let ratingPlaylists = playlists.filter {
                $0.type == .smart
                    && ($0.smartCriteria?.autoUpdate ?? true)
                    && ($0.smartCriteria?.references(field: "rating") ?? false)
            }
            for playlist in ratingPlaylists {
                await loadSmartPlaylistTracks(playlist)
            }
        } catch {
            Logger.error("Failed to update rating: \(error)")
        }
    }

    /// Add or remove a track from any playlist (handles both regular and smart playlists)
    func updateTrackInPlaylist(track: Track, playlist: Playlist, add: Bool) {
        Task {
            do {
                guard libraryManager?.databaseManager != nil else { return }

                // Handle smart playlists differently
                if playlist.type == .smart {
                    // For smart playlists, we update the track property that controls membership
                    if playlist.name == DefaultPlaylists.favorites && !playlist.isUserEditable {
                        // Update favorite status
                        await updateTrackFavoriteStatus(track: track, isFavorite: add)
                    }
                    // Other smart playlists are read-only
                    return
                }

                // For regular playlists, add/remove from playlist
                if add {
                    await addTrackToRegularPlaylist(track: track, playlistID: playlist.id)
                } else {
                    await removeTrackFromRegularPlaylist(track: track, playlistID: playlist.id)
                }
            }
        }
    }

    /// Update play count for a track
    func incrementPlayCount(for track: Track) {
        Task {
            guard let trackId = track.trackId else {
                Logger.error("Cannot update play count - track has no database ID")
                return
            }
            
            guard let dbManager = libraryManager?.databaseManager else {
                Logger.error("Cannot update play count - no database manager")
                return
            }

            do {
                let currentPlayCount = try await dbManager.getTrackPlayCount(trackId: trackId) ?? track.playCount
                let newPlayCount = currentPlayCount + 1
                let lastPlayedDate = Date()

                try await dbManager.updatePlayingTrackMetadata(
                    trackId: trackId,
                    playCount: newPlayCount,
                    lastPlayedDate: lastPlayedDate
                )

                Logger.info("Incremented play count for track: \(track.title) (now: \(newPlayCount))")

                // Lets listening-history-derived views know their contents are stale.
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .trackPlayCountUpdated,
                        object: nil,
                        userInfo: ["trackId": trackId]
                    )
                }

                updateSmartPlaylistCounts()
                
                // Refresh smart playlists affected by play count/last played changes
                for playlist in playlists where playlist.type == .smart && !playlist.isUserEditable {
                    if playlist.name == DefaultPlaylists.mostPlayed ||
                       playlist.name == DefaultPlaylists.recentlyPlayed {
                        await loadSmartPlaylistTracks(playlist)
                    }
                }
            } catch {
                Logger.error("Failed to update play count: \(error)")
            }
        }
    }

    /// Handle track property updates to refresh smart playlists and other dependent data
    internal func handleTrackPropertyUpdate(_ track: Track) async {
        // Update current queue if the track is in it
        await MainActor.run {
            if let queueIndex = self.currentQueue.firstIndex(where: { $0.trackId == track.trackId }) {
                self.currentQueue[queueIndex] = track
            }
        }

        // Update current track if it's the one being updated
        if let currentTrack = audioPlayer?.currentTrack, currentTrack.trackId == track.trackId {
            await MainActor.run {
                self.audioPlayer?.currentTrack = track
            }
        }
    }
}

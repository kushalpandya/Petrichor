//
// LibraryManager class extension
//
// Writes user tag edits into audio files and brings the library back in sync.
// Only MP3 (ID3v2) files can be edited; see `ID3v2TagWriter`.
//
// Editing one track and editing many go through the same function. A batch is all or
// nothing: the originals of every touched frame are kept in memory, and if anything fails
// the files already written are put back. The same snapshots back a single level of undo.
//

import Foundation

struct TagEditResult {
    var updatedCount = 0
    var skippedCount = 0
    var errorMessage: String?

    var succeeded: Bool { errorMessage == nil }
}

extension LibraryManager {
    static func canEditTags(_ track: Track) -> Bool {
        ID3v2TagWriter.supports(url: track.url)
    }

    // MARK: - Tag edits

    /// Writes `edit` into every editable track's file, re-imports those files into the
    /// database and refreshes the views once at the end.
    @discardableResult
    func applyTagEdit(_ edit: TagEdit, to tracks: [Track]) async -> TagEditResult {
        var result = TagEditResult()
        let editable = tracks.filter(Self.canEditTags)
        result.skippedCount = tracks.count - editable.count
        guard !edit.isEmpty, !editable.isEmpty else {
            await reportTagEdit(result)
            return result
        }

        var written: [TagUndoState.Entry] = []
        do {
            written = try await Task.detached(priority: .userInitiated) {
                try Self.writeTags(edit, to: editable)
            }.value

            try await databaseManager.reimportTracks(editable)
            await refreshAfterTagEdit(trackIds: editable.compactMap(\.trackId))

            await MainActor.run { self.lastTagEdit = TagUndoState(entries: written) }
            result.updatedCount = editable.count
        } catch {
            Logger.error("Tag edit failed: \(error)")
            result.errorMessage = error.localizedDescription

            // Files were written but the library couldn't follow: put the files back.
            if !written.isEmpty {
                await rollBack(written)
            }
        }

        await reportTagEdit(result)
        return result
    }

    /// Reverts the last tag edit. There is a single level of undo and no redo.
    @discardableResult
    func undoLastTagEdit() async -> TagEditResult {
        var result = TagEditResult()
        guard let state = lastTagEdit else { return result }
        await MainActor.run { self.lastTagEdit = nil }

        do {
            try await Task.detached(priority: .userInitiated) {
                try Self.restoreTags(state.entries)
            }.value
            let tracks = state.entries.map(\.track)
            try await databaseManager.reimportTracks(tracks)
            await refreshAfterTagEdit(trackIds: tracks.compactMap(\.trackId))
            result.updatedCount = tracks.count
        } catch {
            Logger.error("Undo of tag edit failed: \(error)")
            result.errorMessage = error.localizedDescription
        }

        await reportTagEdit(result)
        return result
    }

    // MARK: - Ratings

    /// Sets (1-5) or clears (nil) the rating of tracks: written to the database first, so the
    /// UI follows immediately, and then to each MP3 file's POPM frame.
    func setRating(_ rating: Int?, for tracks: [Track]) {
        guard let playlistManager = AppCoordinator.shared?.playlistManager else { return }
        Task {
            await playlistManager.updateTrackRatings(rating, for: tracks)

            let editable = tracks.filter(Self.canEditTags)
            guard !editable.isEmpty else { return }

            let failures = await Task.detached(priority: .utility) { () -> [String] in
                editable.compactMap { track -> String? in
                    do {
                        try ID3v2TagWriter.applyRating(rating, to: track.url)
                        return nil
                    } catch {
                        Logger.error("Failed to write rating for \(track.url.lastPathComponent): \(error)")
                        return track.url.lastPathComponent
                    }
                }
            }.value

            if !failures.isEmpty {
                await MainActor.run {
                    NotificationManager.shared.addMessage(
                        .error,
                        String(localized: "Rating saved, but not written to the file for \(failures.count) tracks")
                    )
                }
            }
        }
    }

    func setRating(_ rating: Int?, for track: Track) {
        setRating(rating, for: [track])
    }

    // MARK: - File work

    /// Writes the edit to every file, undoing the already-written ones if one fails.
    private static func writeTags(_ edit: TagEdit, to tracks: [Track]) throws -> [TagUndoState.Entry] {
        var entries: [TagUndoState.Entry] = []
        do {
            for track in tracks {
                let snapshot = try ID3v2TagWriter.apply(edit, to: track.url)
                entries.append(TagUndoState.Entry(track: track, snapshot: snapshot))
            }
        } catch {
            for entry in entries.reversed() {
                try? ID3v2TagWriter.restore(entry.snapshot, to: entry.track.url)
            }
            throw error
        }
        return entries
    }

    private static func restoreTags(_ entries: [TagUndoState.Entry]) throws {
        for entry in entries {
            try ID3v2TagWriter.restore(entry.snapshot, to: entry.track.url)
        }
    }

    private func rollBack(_ entries: [TagUndoState.Entry]) async {
        do {
            try await Task.detached(priority: .userInitiated) {
                try Self.restoreTags(entries)
            }.value
            let tracks = entries.map(\.track)
            try await databaseManager.reimportTracks(tracks)
            await refreshAfterTagEdit(trackIds: tracks.compactMap(\.trackId))
        } catch {
            Logger.error("Rolling back tag edit failed: \(error)")
        }
    }

    // MARK: - Refresh

    /// One refresh for the whole batch: library lists, entities, queue and playlists.
    @MainActor
    private func refreshAfterTagEdit(trackIds: [Int64]) async {
        refreshLibraryCategories()
        updateTotalCounts()
        if entitiesLoaded {
            await refreshEntitiesAsync(updateCounts: false)
        }

        let loaded = await Task.detached { self.databaseManager.getAllTracks() }.value
        tracks = loaded
        updateSearchResults()

        if let playlistManager = AppCoordinator.shared?.playlistManager {
            // Playlists keep their own copies of their tracks, so they don't see the change
            // through the library list.
            let updated = await Task.detached { self.databaseManager.getTracks(byIds: trackIds) }.value
            playlistManager.replaceTracksInPlaylists(with: updated)
            playlistManager.reconcileRelocatedTracks()
        }

        NotificationCenter.default.post(name: .libraryDataDidChange, object: nil)
    }

    @MainActor
    private func reportTagEdit(_ result: TagEditResult) {
        if let message = result.errorMessage {
            NotificationManager.shared.addMessage(
                .error,
                String(localized: "Could not edit tags: \(message)")
            )
        }
        if result.skippedCount > 0 {
            NotificationManager.shared.addMessage(
                .info,
                String(localized: "Skipped \(result.skippedCount) tracks: only MP3 tags can be edited")
            )
        }
    }
}

//
// DatabaseManager class extension
//
// Re-imports tracks whose files were just retagged by the app, so the library database
// (tracks, albums, artists, genres) matches the files without a full folder rescan.
//

import Foundation
import GRDB

enum TagReimportError: LocalizedError {
    case unreadable(Int)

    var errorDescription: String? {
        switch self {
        case .unreadable(let count):
            return String(localized: "\(count) files could not be read back after editing")
        }
    }
}

extension DatabaseManager {
    /// Marks "never scanned" so the scanner's modified-file check always passes.
    private static let staleModificationDate = Date(timeIntervalSince1970: 0)

    /// Re-reads the given tracks' files and updates their rows and artist/genre/album
    /// relationships through the same path the folder scanner uses for modified files.
    func reimportTracks(_ tracks: [Track]) async throws {
        var tracksByPath: [String: Track] = [:]
        var batch: [(url: URL, folderId: Int64)] = []
        for track in tracks {
            guard track.trackId != nil, let folderId = track.folderId else { continue }
            tracksByPath[track.url.path] = track
            batch.append((url: track.url, folderId: folderId))
        }
        guard !batch.isEmpty else { return }

        // The scanner's update path ignores empty tags, so a tag removed from a file would
        // linger in the library. Reset everything a file's tags define to its "no tag" value
        // first; the scan then refills whatever the file still has. The modification date is
        // also reset so edits made within the scanner's one-second tolerance aren't skipped.
        let staleDate = Self.staleModificationDate
        try await dbQueue.write { db in
            for track in tracks {
                guard let trackId = track.trackId else { continue }
                try FullTrack
                    .filter(FullTrack.Columns.trackId == trackId)
                    .updateAll(
                        db,
                        FullTrack.Columns.title.set(to: track.url.deletingPathExtension().lastPathComponent),
                        FullTrack.Columns.artist.set(to: LibraryFilterType.artists.unknownPlaceholder),
                        FullTrack.Columns.album.set(to: LibraryFilterType.albums.unknownPlaceholder),
                        FullTrack.Columns.composer.set(to: LibraryFilterType.composers.unknownPlaceholder),
                        FullTrack.Columns.genre.set(to: LibraryFilterType.genres.unknownPlaceholder),
                        FullTrack.Columns.year.set(to: LibraryFilterType.years.unknownPlaceholder),
                        FullTrack.Columns.albumArtist.set(to: nil),
                        FullTrack.Columns.trackNumber.set(to: nil),
                        FullTrack.Columns.totalTracks.set(to: nil),
                        FullTrack.Columns.discNumber.set(to: nil),
                        FullTrack.Columns.totalDiscs.set(to: nil),
                        FullTrack.Columns.compilation.set(to: false),
                        FullTrack.Columns.dateModified.set(to: staleDate)
                    )
            }
        }

        ArtistParser.loadKnownArtists()
        defer { ArtistParser.unloadKnownArtists() }

        try await processBatch(batch, existingTracksByPath: tracksByPath)

        // A file that couldn't be read leaves its row reset. Report that so the caller can
        // roll the edit back instead of leaving the library showing "Unknown" everything.
        let ids = tracks.compactMap(\.trackId)
        let unreadable = try await dbQueue.read { db in
            try FullTrack
                .filter(ids.contains(FullTrack.Columns.trackId))
                .filter(FullTrack.Columns.dateModified == staleDate)
                .fetchCount(db)
        }
        guard unreadable == 0 else { throw TagReimportError.unreadable(unreadable) }

        try await normalizeCompilationAlbums()
        await detectAndMarkDuplicates()
        try await dbQueue.write { db in
            try self.updateEntityStats(in: db)
        }
        try await cleanupOrphanedData()
    }

    /// Full records for the given track ids, in no particular order.
    func getFullTracks(trackIds: [Int64]) async throws -> [FullTrack] {
        guard !trackIds.isEmpty else { return [] }
        return try await dbQueue.read { db in
            try FullTrack
                .filter(trackIds.contains(FullTrack.Columns.trackId))
                .fetchAll(db)
        }
    }
}

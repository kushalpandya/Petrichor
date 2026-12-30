//
// DatabaseManager class extension
//
// This extension contains all search-related query methods using FTS5.
//

import Foundation
import GRDB

extension DatabaseManager {
    /// Search tracks using FTS5 with language-aware query strategy
    func searchTracksUsingFTS(_ searchText: String) -> [Track] {
        do {
            var tracks = try dbQueue.read { db in
                let ftsQuery = buildFTS5Query(searchText)

                let matchingTrackIds = try Int64.fetchAll(
                    db,
                    sql: """
                        SELECT track_id
                        FROM tracks_fts
                        WHERE tracks_fts MATCH ?
                        ORDER BY rank
                        """,
                    arguments: [ftsQuery]
                )
                
                guard !matchingTrackIds.isEmpty else { return [Track]() }
                
                return try Track.lightweightRequest()
                    .filter(matchingTrackIds.contains(Track.Columns.trackId))
                    .fetchAll(db)
            }
            
            populateAlbumArtworkForTracks(&tracks)
            
            return tracks
        } catch {
            Logger.error("FTS search failed: \(error)")
            return []
        }
    }

    /// Search tracks for playlist addition with exclusions
    func searchTracksForPlaylist(_ searchText: String, excludingTrackIds: Set<Int64> = []) -> [Track] {
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        
        do {
            var tracks = try dbQueue.read { db in
                let prefixQuery = buildFTS5Query(searchText)
                
                // Respect the "hide duplicate songs" setting so playlist search results
                // match what the rest of the library shows.
                let duplicateClause = UserDefaults.standard.bool(forKey: "hideDuplicateTracks") ? " AND t.is_duplicate = 0" : ""

                // Build the WHERE clause based on exclusions
                let whereClause: String
                let arguments: StatementArguments

                if excludingTrackIds.isEmpty {
                    whereClause = "WHERE tracks_fts MATCH ?\(duplicateClause)"
                    arguments = [prefixQuery]
                } else {
                    let excludedIds = Array(excludingTrackIds)
                    let placeholders = databaseQuestionMarks(count: excludedIds.count)
                    whereClause = "WHERE tracks_fts MATCH ? AND t.id NOT IN (\(placeholders))\(duplicateClause)"

                    var args: [DatabaseValueConvertible] = [prefixQuery]
                    args.append(contentsOf: excludedIds)
                    arguments = StatementArguments(args)
                }
                
                return try Track.fetchAll(
                    db,
                    sql: """
                    SELECT t.*
                    FROM tracks t
                    JOIN tracks_fts fts ON t.id = fts.track_id
                    \(whereClause)
                    ORDER BY rank
                    LIMIT 200
                    """,
                    arguments: arguments
                )
            }
            
            populateAlbumArtworkForTracks(&tracks)
            
            return tracks
        } catch {
            Logger.error("FTS playlist search failed: \(error)")
            return []
        }
    }

    // MARK: - Helper Methods
    
    /// Builds an FTS5 query for tracks that contain every word, each of which may be incomplete
    private func buildFTS5Query(_ searchText: String) -> String {
        // Words are quoted because FTS5 treats most punctuation as syntax and fails on `It's` or `AC/DC`.
        // They are joined with a space, not AND, so that `&` in `Stills & Nash` is skipped instead of matching nothing.
        searchText
            .split(whereSeparator: \.isWhitespace)
            .map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"*" }
            .joined(separator: " ")
    }
    
    /// Generate SQL placeholders for IN clause
    func databaseQuestionMarks(count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ",")
    }
}

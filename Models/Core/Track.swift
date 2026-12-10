import Foundation
import GRDB
import AppKit
import SwiftUI

struct Track: Identifiable, Equatable, Hashable, FetchableRecord, PersistableRecord {
    let id = UUID()
    var trackId: Int64?
    let url: URL
    
    // Core metadata for display
    var title: String
    var artist: String
    var album: String
    var duration: Double
    
    // File properties
    let format: String
    var folderId: Int64?
    var lossless: Bool?

    // Audio format details (read-only projection, populated from the tracks table).
    // Used for the format badges in the player; not written back via `encode`.
    var codec: String?
    var bitrate: Int?
    var sampleRate: Int?
    var channels: Int?
    
    // Navigation fields (for "Go to" functionality)
    var albumArtist: String?
    var composer: String
    var genre: String
    var year: String
    
    // User interaction state
    var isFavorite: Bool = false
    var playCount: Int = 0
    var lastPlayedDate: Date?

    // 1-5 star rating from the file's metadata; nil when unrated. Read-only projection,
    // populated from the tracks table and not written back via `encode`.
    var rating: Int?
    
    // Sorting fields
    var trackNumber: Int?
    var discNumber: Int?
    
    var isDuplicate: Bool = false
    var dateAdded: Date?
    
    // Album reference (for artwork lookup)
    var albumId: Int64?
    
    // Transient properties for track artwork (populated separately)
    var albumArtworkData: Data?
    private(set) var artworkFingerprint: String?

    mutating func setArtworkData(_ data: Data?, fingerprint: String? = nil) {
        albumArtworkData = data
        artworkFingerprint = fingerprint ?? data?.artworkFingerprint
    }

    var filename: String {
        url.lastPathComponent
    }

    // MARK: - Localized Display

    // These translate only the stored English "Unknown X" sentinel for display.
    // Use at UI display sites only; sorting/grouping/queries use the raw fields.
    var displayArtist: String { LibraryFilterType.artists.localizedDisplay(artist) }
    var displayAlbum: String { LibraryFilterType.albums.localizedDisplay(album) }
    var displayGenre: String { LibraryFilterType.genres.localizedDisplay(genre) }
    var displayComposer: String { LibraryFilterType.composers.localizedDisplay(composer) }
    var displayYear: String { LibraryFilterType.years.localizedDisplay(year) }

    // MARK: - Initialization
    
    init(url: URL) {
        self.url = url
        
        // Default values - these will be overridden by metadata
        self.title = url.deletingPathExtension().lastPathComponent
        self.artist = "Unknown Artist"
        self.album = "Unknown Album"
        self.composer = "Unknown Composer"
        self.genre = "Unknown Genre"
        self.year = "Unknown Year"
        self.duration = 0
        self.format = url.pathExtension
    }
    
    // MARK: - DB Configuration
    
    static let databaseTableName = "tracks"
    
    enum Columns {
        static let trackId = Column("id")
        static let folderId = Column("folder_id")
        static let path = Column("path")
        static let filename = Column("filename")
        static let title = Column("title")
        static let artist = Column("artist")
        static let album = Column("album")
        static let composer = Column("composer")
        static let genre = Column("genre")
        static let year = Column("year")
        static let duration = Column("duration")
        static let format = Column("format")
        static let lossless = Column("lossless")
        static let codec = Column("codec")
        static let bitrate = Column("bitrate")
        static let sampleRate = Column("sample_rate")
        static let channels = Column("channels")
        static let dateAdded = Column("date_added")
        static let isFavorite = Column("is_favorite")
        static let playCount = Column("play_count")
        static let lastPlayedDate = Column("last_played_date")
        static let albumArtist = Column("album_artist")
        static let trackNumber = Column("track_number")
        static let discNumber = Column("disc_number")
        static let albumId = Column("album_id")
        static let isDuplicate = Column("is_duplicate")
        static let rating = Column("rating")
    }
    
    // MARK: - FetchableRecord
    
    init(row: Row) throws {
        // Extract path and create URL
        let path: String = row[Columns.path]
        self.url = URL(fileURLWithPath: path)
        self.format = row[Columns.format]
        
        // Core properties
        trackId = row[Columns.trackId]
        folderId = row[Columns.folderId]
        title = row[Columns.title]
        artist = row[Columns.artist]
        album = row[Columns.album]
        composer = row[Columns.composer]
        genre = row[Columns.genre]
        year = row[Columns.year]
        let storedDuration: Double = row[Columns.duration]
        duration = HelperUtils.sanitizedDuration(storedDuration)
        lossless = row[Columns.lossless]
        codec = row[Columns.codec]
        bitrate = row[Columns.bitrate]
        sampleRate = row[Columns.sampleRate]
        channels = row[Columns.channels]
        dateAdded = row[Columns.dateAdded]
        isFavorite = row[Columns.isFavorite]
        playCount = row[Columns.playCount]
        lastPlayedDate = row[Columns.lastPlayedDate]
        rating = row[Columns.rating]
        
        // Navigation fields
        albumArtist = row[Columns.albumArtist]
        
        // Sorting fields
        trackNumber = row[Columns.trackNumber]
        discNumber = row[Columns.discNumber]
        
        // State
        isDuplicate = row[Columns.isDuplicate] ?? false
        
        // Album reference
        albumId = row[Columns.albumId]
    }
    
    // MARK: - PersistableRecord
    
    func encode(to container: inout PersistenceContainer) throws {
        // Only encode the lightweight fields when saving
        container[Columns.trackId] = trackId
        container[Columns.folderId] = folderId
        container[Columns.path] = url.path
        container[Columns.title] = title
        container[Columns.artist] = artist
        container[Columns.album] = album
        container[Columns.composer] = composer
        container[Columns.genre] = genre
        container[Columns.year] = year
        container[Columns.duration] = duration
        container[Columns.format] = format
        container[Columns.lossless] = lossless
        container[Columns.dateAdded] = dateAdded ?? Date()
        container[Columns.isFavorite] = isFavorite
        container[Columns.playCount] = playCount
        container[Columns.lastPlayedDate] = lastPlayedDate
        container[Columns.albumArtist] = albumArtist
        container[Columns.trackNumber] = trackNumber
        container[Columns.discNumber] = discNumber
        container[Columns.albumId] = albumId
    }
    
    // MARK: - Relationships
    
    static let folder = belongsTo(Folder.self)
    
    // MARK: - Equatable
    
    static func == (lhs: Track, rhs: Track) -> Bool {
        lhs.id == rhs.id
    }
    
    // MARK: - Hashable
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Audio Format

extension Track: AudioFormatDescribing {}

// MARK: - Helper Methods

extension Track {
    /// Computed property for artwork
    var artworkData: Data? {
        albumArtworkData
    }

    var sortableLastPlayedDate: Date {
        lastPlayedDate ?? .distantPast
    }
}

// MARK: - Update Helpers

extension Track {
    /// Create a copy with an updated rating (nil clears it)
    func withRating(_ rating: Int?) -> Track {
        var copy = self
        copy.rating = rating
        return copy
    }

    /// Create a copy with updated favorite status
    func withFavoriteStatus(_ isFavorite: Bool) -> Track {
        var copy = self
        copy.isFavorite = isFavorite
        return copy
    }
}

// MARK: - Database Query Helpers

extension Track {
    /// Fetch only the columns needed for lightweight Track
    static var lightweightSelection: [Column] {
        [
            Columns.trackId,
            Columns.folderId,
            Columns.path,
            Columns.title,
            Columns.artist,
            Columns.album,
            Columns.composer,
            Columns.genre,
            Columns.year,
            Columns.duration,
            Columns.format,
            Columns.lossless,
            Columns.codec,
            Columns.bitrate,
            Columns.sampleRate,
            Columns.channels,
            Columns.dateAdded,
            Columns.isFavorite,
            Columns.playCount,
            Columns.lastPlayedDate,
            Columns.rating,
            Columns.albumArtist,
            Columns.trackNumber,
            Columns.discNumber,
            Columns.albumId,
            Columns.isDuplicate
        ]
    }
    
    /// Request for fetching lightweight tracks
    static func lightweightRequest() -> QueryInterfaceRequest<Track> {
        let request = Track.select(lightweightSelection)
        if UserDefaults.standard.bool(forKey: "hideDuplicateTracks") {
            return request.filter(Columns.isDuplicate == false)
        }
        return request
    }
}

// MARK: - Duplicate Detection

extension Track {
    /// Generate a key for duplicate detection
    var duplicateKey: String {
        let normalizedTitle = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedArtist = artist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAlbum = album.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Round duration to nearest 2 seconds to handle slight variations
        let safeDuration = HelperUtils.sanitizedDuration(duration)
        let roundedDuration = Int((safeDuration / 2.0).rounded()) * 2
        
        return "\(normalizedTitle)|\(normalizedArtist)|\(normalizedAlbum)|\(normalizedYear)|\(roundedDuration)"
    }
}
// MARK: - Full Track Loading

extension Track {
    /// Fetch the complete FullTrack record from database
    /// - Parameter db: Database connection
    /// - Returns: FullTrack with all metadata, or nil if not found
    func fullTrack(db: Database) throws -> FullTrack? {
        guard let trackId = trackId else { return nil }
        
        return try FullTrack
            .filter(FullTrack.Columns.trackId == trackId)
            .fetchOne(db)
    }
    
    /// Async version for fetching FullTrack
    /// - Parameter dbQueue: Database queue
    /// - Returns: FullTrack with all metadata, or nil if not found
    func fullTrack(using dbQueue: DatabaseQueue) async throws -> FullTrack? {
        guard let trackId = trackId else { return nil }

        return try await dbQueue.read { db in
            try FullTrack
                .filter(FullTrack.Columns.trackId == trackId)
                .fetchOne(db)
        }
    }
}

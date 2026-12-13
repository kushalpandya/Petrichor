import Foundation

/// A set of tag changes to write into audio files.
///
/// For every field, `nil` means "leave it alone", an empty string means "remove the tag",
/// and anything else is the new value. Number fields are strings so that "clear" can be
/// expressed the same way; the writer stores them as `number/total` (TRCK, TPOS).
/// Ratings are not part of a tag edit: they are written straight to the database and the
/// file by `LibraryManager.setRating`.
struct TagEdit: Equatable {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var composer: String?
    var genre: String?
    var year: String?
    var trackNumber: String?
    var trackTotal: String?
    var discNumber: String?
    var discTotal: String?
    /// Writes COMPILATION, ITUNESCOMPILATION and TCMP as "1" when true, removes them when false.
    var compilation: Bool?

    var isEmpty: Bool {
        title == nil && artist == nil && album == nil && albumArtist == nil
            && composer == nil && genre == nil && year == nil
            && trackNumber == nil && trackTotal == nil && discNumber == nil && discTotal == nil
            && compilation == nil
    }
}

/// What was changed by the last tag edit, kept in memory so it can be undone once.
struct TagUndoState: Identifiable {
    struct Entry {
        let track: Track
        let snapshot: TagSnapshot
    }

    let id = UUID()
    let entries: [Entry]
}

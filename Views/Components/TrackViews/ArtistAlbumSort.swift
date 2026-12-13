import Foundation

extension Track {
    /// Key path of the combined "Artist / Album" column in two-line playlist rows. It only
    /// gives that column header its sort indicator: the tracks are actually sorted by artist
    /// or by album (see `ArtistAlbumSortState`), so this never reaches a sort.
    var sortableArtistAlbumColumn: String { artist }
}

/// The four sort states of the combined "Artist / Album" column. Each header click moves to
/// the next one, so the direction alternates on every click just like a normal column and the
/// header's own chevron stays right: artist ↑, artist ↓, album ↑, album ↓, and around again.
enum ArtistAlbumSortState {
    case artistAscending
    case artistDescending
    case albumAscending
    case albumDescending

    private static let columnKeyPath: PartialKeyPath<Track> = \Track.sortableArtistAlbumColumn

    var next: ArtistAlbumSortState {
        switch self {
        case .artistAscending: return .artistDescending
        case .artistDescending: return .albumAscending
        case .albumAscending: return .albumDescending
        case .albumDescending: return .artistAscending
        }
    }

    var isAscending: Bool {
        self == .artistAscending || self == .albumAscending
    }

    var isAlbum: Bool {
        self == .albumAscending || self == .albumDescending
    }

    /// The real sort this state stands for.
    var comparator: KeyPathComparator<Track> {
        (isAlbum ? TrackSortField.album : TrackSortField.artist).getComparator(ascending: isAscending)
    }

    /// What the table is told is sorted, so the combined column shows the indicator.
    var columnComparator: KeyPathComparator<Track> {
        KeyPathComparator(\Track.sortableArtistAlbumColumn, order: isAscending ? .forward : .reverse)
    }

    /// The state for a sort order that is by artist or by album; nil for anything else.
    init?(sortOrder: [KeyPathComparator<Track>]) {
        guard let first = sortOrder.first else { return nil }
        let ascending = TrackSortField.isAscending(from: [first])
        switch TrackSortField.detect(from: [first]) {
        case .artist: self = ascending ? .artistAscending : .artistDescending
        case .album: self = ascending ? .albumAscending : .albumDescending
        default: return nil
        }
    }

    /// The sort order to show in the table for the app's real one.
    static func tableSortOrder(for sortOrder: [KeyPathComparator<Track>]) -> [KeyPathComparator<Track>] {
        guard let state = ArtistAlbumSortState(sortOrder: sortOrder) else { return sortOrder }
        return [state.columnComparator]
    }

    /// The real sort order for one the table just set. A header click on the combined column
    /// arrives as its placeholder comparator and means "go to the next state".
    static func sortOrder(
        fromTable newValue: [KeyPathComparator<Track>],
        current: [KeyPathComparator<Track>]
    ) -> [KeyPathComparator<Track>] {
        // Setting back what was shown isn't a click (a click always flips the direction).
        if newValue == tableSortOrder(for: current) { return current }
        guard let first = newValue.first, first.keyPath == columnKeyPath else { return newValue }
        let next = ArtistAlbumSortState(sortOrder: current)?.next ?? .artistAscending
        return [next.comparator]
    }
}

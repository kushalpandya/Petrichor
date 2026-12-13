import SwiftUI

enum TagField: CaseIterable, Hashable {
    case title, artist, album, albumArtist, composer, genre, year
    case trackNumber, trackTotal, discNumber, discTotal

    var label: String {
        switch self {
        case .title: return String(localized: "Title")
        case .artist: return String(localized: "Artist")
        case .album: return String(localized: "Album")
        case .albumArtist: return String(localized: "Album Artist")
        case .composer: return String(localized: "Composer")
        case .genre: return String(localized: "Genre")
        case .year: return String(localized: "Year")
        case .trackNumber, .trackTotal: return String(localized: "Track")
        case .discNumber, .discTotal: return String(localized: "Disc")
        }
    }

    var isNumeric: Bool {
        switch self {
        case .trackNumber, .trackTotal, .discNumber, .discTotal: return true
        default: return false
        }
    }

    /// The library's "Unknown X" stand-in for a missing value, shown as an empty field.
    private var unknownPlaceholder: String? {
        switch self {
        case .artist: return LibraryFilterType.artists.unknownPlaceholder
        case .album: return LibraryFilterType.albums.unknownPlaceholder
        case .albumArtist: return LibraryFilterType.albumArtists.unknownPlaceholder
        case .composer: return LibraryFilterType.composers.unknownPlaceholder
        case .genre: return LibraryFilterType.genres.unknownPlaceholder
        case .year: return LibraryFilterType.years.unknownPlaceholder
        default: return nil
        }
    }

    func text(of track: FullTrack) -> String {
        let raw: String
        switch self {
        case .title: raw = track.title
        case .artist: raw = track.artist
        case .album: raw = track.album
        case .albumArtist: raw = track.albumArtist ?? ""
        case .composer: raw = track.composer
        case .genre: raw = track.genre
        case .year: raw = track.year
        case .trackNumber: raw = track.trackNumber.map(String.init) ?? ""
        case .trackTotal: raw = track.totalTracks.map(String.init) ?? ""
        case .discNumber: raw = track.discNumber.map(String.init) ?? ""
        case .discTotal: raw = track.totalDiscs.map(String.init) ?? ""
        }
        return raw == unknownPlaceholder ? "" : raw
    }

    func assign(_ value: String, to edit: inout TagEdit) {
        switch self {
        case .title: edit.title = value
        case .artist: edit.artist = value
        case .album: edit.album = value
        case .albumArtist: edit.albumArtist = value
        case .composer: edit.composer = value
        case .genre: edit.genre = value
        case .year: edit.year = value
        case .trackNumber: edit.trackNumber = value
        case .trackTotal: edit.trackTotal = value
        case .discNumber: edit.discNumber = value
        case .discTotal: edit.discTotal = value
        }
    }
}

private enum CompilationState {
    case off, on, mixed
}

/// Tag fields of the Track Info panel for one or many tracks. Every field is an always-live
/// text field; one where the tracks differ shows "Multiple Values" and, if typed into,
/// overwrites all of them. Nothing is written until Save, and removing a value asks first.
struct TrackTagEditor: View {
    /// The tracks as the panel was opened with, handed to the library for writing.
    let tracks: [Track]
    /// The same tracks, loaded in full, that the fields are filled from.
    let fullTracks: [FullTrack]
    let onApplied: () -> Void

    @EnvironmentObject var libraryManager: LibraryManager

    @State private var values: [TagField: String]
    @State private var initialValues: [TagField: String]
    @State private var mixedFields: Set<TagField>
    @State private var touched: Set<TagField> = []
    @State private var initialCompilation: CompilationState
    @State private var compilation: CompilationState
    @State private var isSaving = false
    @State private var showClearAlert = false
    @State private var editingField: TagField?
    @State private var valueBeforeEditing = ""
    @FocusState private var focusedField: TagField?

    init(tracks: [Track], fullTracks: [FullTrack], onApplied: @escaping () -> Void) {
        self.tracks = tracks
        self.fullTracks = fullTracks
        self.onApplied = onApplied

        let editable = fullTracks.filter { ID3v2TagWriter.supports(url: $0.url) }
        var initial: [TagField: String] = [:]
        var mixed: Set<TagField> = []
        for field in TagField.allCases {
            let distinct = Set(editable.map { field.text(of: $0) })
            if distinct.count == 1, let only = distinct.first {
                initial[field] = only
            } else {
                initial[field] = ""
                if distinct.count > 1 { mixed.insert(field) }
            }
        }

        let flags = Set(editable.map(\.compilation))
        let state: CompilationState = flags == [true] ? .on : (flags == [false] ? .off : .mixed)

        _values = State(initialValue: initial)
        _initialValues = State(initialValue: initial)
        _mixedFields = State(initialValue: mixed)
        _initialCompilation = State(initialValue: state)
        _compilation = State(initialValue: state)
    }

    // MARK: - Derived state

    private var editableCount: Int {
        tracks.filter(LibraryManager.canEditTags).count
    }

    private var skippedCount: Int {
        tracks.count - editableCount
    }

    private func trimmed(_ field: TagField) -> String {
        (values[field] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Touched fields whose value was emptied: written as "remove this tag".
    private var clearedFields: [TagField] {
        TagField.allCases.filter { touched.contains($0) && trimmed($0).isEmpty }
    }

    private var invalidFields: Set<TagField> {
        Set(TagField.allCases.filter { field in
            guard field.isNumeric, touched.contains(field) else { return false }
            let text = trimmed(field)
            return !text.isEmpty && !(Int(text).map { $0 >= 0 } ?? false)
        })
    }

    private var pendingEdit: TagEdit {
        var edit = TagEdit()
        for field in TagField.allCases where touched.contains(field) {
            field.assign(trimmed(field), to: &edit)
        }
        if compilation != initialCompilation, compilation != .mixed {
            edit.compilation = compilation == .on
        }
        return edit
    }

    private var canSave: Bool {
        !isSaving && invalidFields.isEmpty && !pendingEdit.isEmpty
    }

    private var isDirty: Bool {
        !touched.isEmpty || compilation != initialCompilation
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tags")
                .font(.headline)

            VStack(spacing: 8) {
                textRow(.title)
                textRow(.artist)
                textRow(.album)
                textRow(.albumArtist)
                textRow(.composer)
                textRow(.genre)
                textRow(.year, narrow: true)
                pairRow(number: .trackNumber, total: .trackTotal)
                pairRow(number: .discNumber, total: .discTotal)
                compilationRow
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(.thinMaterial)
            )

            if skippedCount > 0 {
                Text("\(skippedCount) non-MP3 tracks can't be edited and will be skipped.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            actionRow
        }
        .disabled(isSaving)
        .alert(clearAlertTitle, isPresented: $showClearAlert) {
            Button("Remove", role: .destructive) { commit() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Empty fields remove that tag from the file\(editableCount > 1 ? "s" : "").")
        }
    }

    private var clearAlertTitle: String {
        let names = clearedFields.map(\.label).joined(separator: ", ")
        return editableCount > 1
            ? String(localized: "Remove \(names) from \(editableCount) tracks?")
            : String(localized: "Remove \(names)?")
    }

    // MARK: - Rows

    private func textRow(_ field: TagField, narrow: Bool = false) -> some View {
        HStack(spacing: 12) {
            rowLabel(field.label)
            textField(field)
                .frame(maxWidth: narrow ? 90 : .infinity)
            if narrow { Spacer(minLength: 0) }
        }
    }

    private func pairRow(number: TagField, total: TagField) -> some View {
        HStack(spacing: 12) {
            rowLabel(number.label)
            textField(number).frame(width: 60)
            Text("of").foregroundColor(.secondary)
            textField(total).frame(width: 60)
            Spacer(minLength: 0)
        }
    }

    private var compilationRow: some View {
        HStack(spacing: 12) {
            rowLabel("")
            Button(action: cycleCompilation) {
                HStack(spacing: 6) {
                    Image(systemName: compilationIcon)
                        .foregroundColor(compilation == .off ? .secondary : .accentColor)
                    Text("Part of a compilation")
                        .foregroundColor(.primary)
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
    }

    private var compilationIcon: String {
        switch compilation {
        case .off: return "square"
        case .on: return "checkmark.square.fill"
        case .mixed: return "minus.square.fill"
        }
    }

    private func cycleCompilation() {
        compilation = compilation == .on ? .off : .on
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundColor(.secondary)
            .frame(width: 100, alignment: .trailing)
    }

    /// Plain text until double-clicked; then a text field until Return, Escape or focus loss.
    /// Editing only changes the form: nothing reaches the files until Save.
    @ViewBuilder
    private func textField(_ field: TagField) -> some View {
        Group {
            if editingField == field {
                TextField("", text: binding(for: field))
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: field)
                    .onSubmit { editingField = nil }
                    .onExitCommand { cancelEditing(field) }
                    .onAppear { DispatchQueue.main.async { focusedField = field } }
            } else {
                displayText(for: field)
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginEditing(field) }
                    .help(String(localized: "Double-click to edit"))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(Color.red, lineWidth: invalidFields.contains(field) ? 1 : 0)
        )
        .onChange(of: focusedField) { _, newValue in
            if newValue == nil { editingField = nil }
        }
    }

    private func displayText(for field: TagField) -> some View {
        let text = values[field] ?? ""
        let isPending = touched.contains(field)
        return Group {
            if text.isEmpty {
                Text(mixedFields.contains(field) && !isPending ? String(localized: "Multiple Values") : "—")
                    .foregroundColor(.secondary)
                    .italic(mixedFields.contains(field) && !isPending)
            } else {
                Text(text)
                    .foregroundColor(isPending ? .accentColor : .primary)
            }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private func beginEditing(_ field: TagField) {
        valueBeforeEditing = values[field] ?? ""
        editingField = field
    }

    private func cancelEditing(_ field: TagField) {
        setValue(valueBeforeEditing, for: field)
        editingField = nil
    }

    private func binding(for field: TagField) -> Binding<String> {
        Binding(
            get: { values[field] ?? "" },
            set: { setValue($0, for: field) }
        )
    }

    private func setValue(_ newValue: String, for field: TagField) {
        values[field] = newValue
        if newValue == initialValues[field], !mixedFields.contains(field) {
            touched.remove(field)
        } else {
            touched.insert(field)
        }
    }

    // MARK: - Actions

    private var actionRow: some View {
        HStack {
            if libraryManager.lastTagEdit != nil {
                Button("Undo Last Edit", action: undo)
            }
            Spacer()
            Button("Revert", action: revert)
                .disabled(!isDirty)
            Button("Save", action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
    }

    private func revert() {
        values = initialValues
        touched = []
        compilation = initialCompilation
    }

    private func save() {
        guard canSave else { return }
        if clearedFields.isEmpty {
            commit()
        } else {
            showClearAlert = true
        }
    }

    private func commit() {
        let edit = pendingEdit
        guard !edit.isEmpty else { return }
        isSaving = true
        Task {
            await libraryManager.applyTagEdit(edit, to: tracks)
            await MainActor.run {
                isSaving = false
                onApplied()
            }
        }
    }

    private func undo() {
        isSaving = true
        Task {
            await libraryManager.undoLastTagEdit()
            await MainActor.run {
                isSaving = false
                onApplied()
            }
        }
    }
}

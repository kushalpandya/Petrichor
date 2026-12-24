import SwiftUI

// MARK: - Editable Rule

/// Mutable mirror of `SmartPlaylistCriteria.Rule` used while editing in the sheet
/// (the stored model's fields are `let`). Converted back to `Rule` on save.
private struct EditableRule: Identifiable {
    let id = UUID()
    var field: SmartField = .artist
    var condition: SmartPlaylistCriteria.Condition = .contains
    var value: String = ""

    /// A rule is complete (and worth saving) when its value editor always carries a
    /// value (boolean / date) or the user supplied a valid one (text / number / duration).
    var isComplete: Bool {
        switch field.valueKind {
        case .boolean:
            return true
        case .date:
            // Absolute dates always carry a value; a relative period needs a positive amount.
            return condition.isRelativeDate ? SmartPlaylistRelativeDate.parse(value) != nil : true
        case .duration:
            return SmartPlaylistDuration.seconds(from: value.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        case .text, .number:
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

extension EditableRule {
    /// Maps a stored rule to its editable form. Duration is stored as seconds but edited
    /// as H:MM:SS.
    init(rule: SmartPlaylistCriteria.Rule) {
        let storedField = SmartField(rawValue: rule.field) ?? .artist
        var storedValue = rule.value
        if storedField.valueKind == .duration, let seconds = Double(rule.value) {
            storedValue = SmartPlaylistDuration.text(fromSeconds: seconds)
        }
        self.init(field: storedField, condition: rule.condition, value: storedValue)
    }

    /// The persisted rule, or nil while the row is still incomplete.
    var persisted: SmartPlaylistCriteria.Rule? {
        guard isComplete else { return nil }
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // Duration is edited as H:MM:SS but persisted (and compared) as seconds.
        if field.valueKind == .duration, let seconds = SmartPlaylistDuration.seconds(from: text) {
            text = String(Int(seconds))
        }
        return SmartPlaylistCriteria.Rule(field: field.rawValue, condition: condition, value: text)
    }
}

// MARK: - Window Helpers

/// Holds the sheet's NSWindow without triggering view updates.
private final class WindowBox {
    weak var window: NSWindow?
}

private struct RulesContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct RulesViewportHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Reports the NSWindow hosting the view it is attached to.
private struct SheetWindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    final class ObserverView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onWindow = onWindow
    }
}

// MARK: - Editable Group

/// Mutable mirror of a rule group. The top level of the editor is one of these too, and
/// groups can hold further groups, which is what makes nested conditions possible.
private struct EditableGroup: Identifiable {
    let id = UUID()
    var matchType: SmartPlaylistCriteria.MatchType = .all
    var rules: [EditableRule] = [EditableRule()]
    var groups: [EditableGroup] = []

    init(
        matchType: SmartPlaylistCriteria.MatchType = .all,
        rules: [EditableRule] = [EditableRule()],
        groups: [EditableGroup] = []
    ) {
        self.matchType = matchType
        self.rules = rules
        self.groups = groups
    }

    init(group: SmartPlaylistCriteria.RuleGroup) {
        self.init(
            matchType: group.matchType,
            rules: group.rules.map { EditableRule(rule: $0) },
            groups: group.groups.map { EditableGroup(group: $0) }
        )
    }

    /// Whether this group, or any group below it, has a rule worth saving.
    var hasCompleteRule: Bool {
        rules.contains { $0.isComplete } || groups.contains { $0.hasCompleteRule }
    }

    /// The persisted group with incomplete rules dropped, or nil when nothing is left.
    var persisted: SmartPlaylistCriteria.RuleGroup? {
        let validRules = rules.compactMap { $0.persisted }
        let validGroups = groups.compactMap { $0.persisted }
        guard !validRules.isEmpty || !validGroups.isEmpty else { return nil }
        return SmartPlaylistCriteria.RuleGroup(matchType: matchType, rules: validRules, groups: validGroups)
    }

    /// Cheap signature of the rule-defining inputs so the live match count only re-runs
    /// on real edits.
    var signature: String {
        let ruleParts = rules.map { "\($0.field.rawValue):\($0.condition.rawValue):\($0.value)" }
        let groupParts = groups.map { "{" + $0.signature + "}" }
        return matchType.rawValue + "|" + (ruleParts + groupParts).joined(separator: ";")
    }
}

// MARK: - Smart Playlist Editor Sheet

struct SmartPlaylistEditorSheet: View {
    @EnvironmentObject var playlistManager: PlaylistManager
    @Binding var isPresented: Bool

    private let editingPlaylistID: UUID?

    @State private var name: String
    private static let sheetWidth: CGFloat = 720
    private static let sheetMinHeight: CGFloat = 560

    @State private var root: EditableGroup
    @State private var windowBox = WindowBox()
    @State private var rulesContentHeight: CGFloat = 0
    @State private var rulesViewportHeight: CGFloat = 0
    @State private var didFitToRules = false
    @State private var limitEnabled: Bool
    @State private var limitValue: Int
    @State private var sortField: SmartField
    @State private var sortAscending: Bool
    @State private var autoUpdate: Bool

    // Live "Matches N songs" count. nil while a count is in flight (debounced).
    @State private var matchCount: Int?
    @State private var countTask: Task<Void, Never>?

    init(isPresented: Binding<Bool>, editingPlaylist: Playlist?) {
        self._isPresented = isPresented
        self.editingPlaylistID = editingPlaylist?.id

        if let playlist = editingPlaylist, let criteria = playlist.smartCriteria {
            _name = State(initialValue: playlist.name)
            let mappedRules = criteria.rules.map { EditableRule(rule: $0) }
            let mappedGroups = criteria.groups.map { EditableGroup(group: $0) }
            _root = State(initialValue: EditableGroup(
                matchType: criteria.matchType,
                // Never leave the editor empty: a blank row to start typing into.
                rules: mappedRules.isEmpty && mappedGroups.isEmpty ? [EditableRule()] : mappedRules,
                groups: mappedGroups
            ))
            _limitEnabled = State(initialValue: criteria.limit != nil)
            _limitValue = State(initialValue: criteria.limit ?? 25)
            // Fall back to a sortable field so the "selected by" Picker selection is always a valid tag.
            let storedSort = SmartField(rawValue: criteria.sortBy ?? "")
            _sortField = State(initialValue: storedSort.flatMap { SmartField.sortableFields.contains($0) ? $0 : nil } ?? .dateAdded)
            _sortAscending = State(initialValue: criteria.sortAscending)
            _autoUpdate = State(initialValue: criteria.autoUpdate)
        } else {
            _name = State(initialValue: "")
            _root = State(initialValue: EditableGroup())
            _limitEnabled = State(initialValue: false)
            _limitValue = State(initialValue: 25)
            _sortField = State(initialValue: .dateAdded)
            _sortAscending = State(initialValue: false)
            _autoUpdate = State(initialValue: true)
        }
    }

    private var isEditing: Bool { editingPlaylistID != nil }

    private var headerTitle: String {
        isEditing ? String(localized: "Edit Smart Playlist") : String(localized: "New Smart Playlist")
    }

    private var saveButtonTitle: String {
        isEditing ? String(localized: "Save") : String(localized: "Create")
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        root.hasCompleteRule
    }

    var body: some View {
        VStack(spacing: 0) {
            PlaylistEditorHeader(title: headerTitle) { isPresented = false }
            Divider()
            PlaylistNameField(name: $name)
            Divider()
            content
            Divider()
            PlaylistEditorFooter(
                summary: matchSummary,
                saveTitle: saveButtonTitle,
                canSave: canSave,
                onCancel: { isPresented = false },
                onSave: { save() }
            )
        }
        // Fixed width, user-resizable height. The flexible max height lets the content grow;
        // `SheetWindowAccessor` below adds the resizable style that macOS sheets lack by default.
        .frame(width: Self.sheetWidth)
        .frame(minHeight: Self.sheetMinHeight, idealHeight: Self.sheetMinHeight, maxHeight: .infinity)
        .background(SheetWindowAccessor { window in
            DispatchQueue.main.async { configureWindow(window) }
        })
        .onPreferenceChange(RulesContentHeightKey.self) { height in
            rulesContentHeight = height
            fitWindowToRules()
        }
        .onPreferenceChange(RulesViewportHeightKey.self) { height in
            rulesViewportHeight = height
            fitWindowToRules()
        }
        .onAppear { scheduleMatchCount() }
        .onChange(of: criteriaSignature) { scheduleMatchCount() }
        .onDisappear { countTask?.cancel() }
    }

    // MARK: - Window sizing

    /// Makes the sheet's window resizable (vertically only) and, once, grows it so every
    /// rule is visible without scrolling.
    private func configureWindow(_ window: NSWindow) {
        windowBox.window = window
        window.styleMask.insert(.resizable)
        window.contentMinSize = NSSize(width: Self.sheetWidth, height: Self.sheetMinHeight)
        window.contentMaxSize = NSSize(width: Self.sheetWidth, height: CGFloat.greatestFiniteMagnitude)
        fitWindowToRules()
    }

    /// Resizes the window by however much the rules overflow (or underfill) their scroll
    /// area, clamped between the minimum height and 90% of the screen. Runs once, when both
    /// the window and the first measurements are available, so later edits never resize it.
    private func fitWindowToRules() {
        guard !didFitToRules,
              let window = windowBox.window,
              rulesContentHeight > 0, rulesViewportHeight > 0 else { return }
        didFitToRules = true

        let currentContent = window.contentRect(forFrameRect: window.frame)
        let screenHeight = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let wanted = currentContent.height + (rulesContentHeight - rulesViewportHeight)
        let target = min(max(wanted, Self.sheetMinHeight), screenHeight * 0.9)
        guard abs(target - currentContent.height) > 1 else { return }

        let newFrameSize = window.frameRect(
            forContentRect: NSRect(x: 0, y: 0, width: currentContent.width, height: target)
        ).size
        // Keep the top edge where the sheet attached; AppKit's origin is bottom-left.
        var frame = window.frame
        frame.origin.y += frame.height - newFrameSize.height
        frame.size = newFrameSize
        window.setFrame(frame, display: true)
    }

    // MARK: - Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            matchSelector

            // Only the rules list scrolls, so the name/match controls stay pinned at the
            // top and the limit/auto-update options stay pinned above the footer no matter
            // how many condition rows the user adds.
            ScrollView {
                rulesList
                    // Reserve room for the overlay scrollbar so it never draws on top of
                    // the per-row remove (-) button and block clicks.
                    .padding(.trailing, 16)
                    // Top inset so the first row's text-field focus ring isn't clipped by
                    // the scroll container's edge.
                    .padding(.top, 4)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: RulesContentHeightKey.self, value: proxy.size.height)
                    })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: RulesViewportHeightKey.self, value: proxy.size.height)
            })

            Divider()

            optionsSection
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var matchSelector: some View {
        HStack(spacing: 6) {
            Text("Match")
            Picker("", selection: $root.matchType) {
                Text("all").tag(SmartPlaylistCriteria.MatchType.all)
                Text("any").tag(SmartPlaylistCriteria.MatchType.any)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            Text("of the following rules")
            Spacer()
        }
        .font(.subheadline)
    }

    private var rulesList: some View {
        SmartRuleGroupView(group: $root, depth: 0, onRemoveGroup: nil)
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Toggle(isOn: $limitEnabled) {
                    Text("Limit to")
                }
                .toggleStyle(.checkbox)

                TextField("", value: $limitValue, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                    .disabled(!limitEnabled)

                Text("tracks")
                    .foregroundColor(limitEnabled ? .primary : .secondary)
            }

            // Selection sort, only meaningful when limiting (it decides which tracks survive)
            if limitEnabled {
                HStack(spacing: 10) {
                    Text("selected by")
                        .foregroundColor(.secondary)

                    Picker("", selection: $sortField) {
                        ForEach(SmartField.sortableFields) { field in
                            Text(field.displayName).tag(field)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: RuleLayout.fieldWidth)

                    Picker("", selection: $sortAscending) {
                        Text("Ascending").tag(true)
                        Text("Descending").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)
                    .horizontalRadioGroupLayout()
                }
                .font(.subheadline)
                .padding(.leading, 20)
            }

            Toggle(isOn: $autoUpdate) {
                Text("Update automatically on library changes")
            }
            .toggleStyle(.checkbox)
        }
    }

    // MARK: - Actions

    private func save() {
        guard let validRoot = root.persisted else { return }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let criteria = SmartPlaylistCriteria(
            matchType: validRoot.matchType,
            rules: validRoot.rules,
            groups: validRoot.groups,
            limit: limitEnabled ? max(1, limitValue) : nil,
            sortBy: limitEnabled ? sortField.rawValue : "dateAdded",
            sortAscending: limitEnabled ? sortAscending : true,
            autoUpdate: autoUpdate
        )

        if let editingID = editingPlaylistID {
            playlistManager.updateSmartPlaylistCriteria(playlistID: editingID, name: trimmedName, criteria: criteria)
        } else {
            playlistManager.createSmartPlaylist(name: trimmedName, criteria: criteria)
        }

        isPresented = false
    }

    // MARK: - Live Match Count

    /// Cheap signature of the rule-defining inputs so the count only re-runs on real edits
    /// (the limit/sort/auto-update options don't change how many tracks match).
    private var criteriaSignature: String {
        root.signature
    }

    /// Footer text: nil when there are no complete rules to count, a placeholder while the
    /// debounced query is in flight, otherwise "Matches N songs".
    private var matchSummary: String? {
        guard root.hasCompleteRule else { return nil }
        guard let count = matchCount else { return String(localized: "Checking matches…") }
        return String(localized: "Matches \(HelperUtils.songCount(count))")
    }

    private func scheduleMatchCount() {
        countTask?.cancel()

        guard let validRoot = root.persisted else {
            matchCount = 0
            return
        }

        matchCount = nil // mark in flight so the footer shows the placeholder
        let criteria = SmartPlaylistCriteria(
            matchType: validRoot.matchType,
            rules: validRoot.rules,
            groups: validRoot.groups
        )

        countTask = Task {
            try? await Task.sleep(nanoseconds: TimeConstants.searchDebounceDuration)
            guard !Task.isCancelled else { return }

            let count = await playlistManager.countMatches(for: criteria)

            await MainActor.run {
                guard !Task.isCancelled else { return }
                matchCount = count
            }
        }
    }
}

// MARK: - Smart Rule Group

/// One level of the rule tree: its rules, then its nested groups. Nested groups render
/// this same view one level deeper, in a tinted box with their own all/any selector.
private struct SmartRuleGroupView: View {
    /// Nesting levels allowed below the top level; keeps rows inside the sheet width.
    private static let maxDepth = 3

    @Binding var group: EditableGroup
    let depth: Int
    let onRemoveGroup: (() -> Void)?

    private var childCount: Int { group.rules.count + group.groups.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if depth > 0 {
                header
            }

            ForEach($group.rules) { $rule in
                SmartRuleRow(
                    rule: $rule,
                    canRemove: childCount > 1,
                    onAdd: { addRule(after: rule) },
                    onRemove: { removeRule(rule) }
                )
            }

            ForEach($group.groups) { $child in
                SmartRuleGroupView(
                    group: $child,
                    depth: depth + 1,
                    onRemoveGroup: { removeGroup(child) }
                )
            }

            if depth < Self.maxDepth {
                Button {
                    group.groups.append(EditableGroup())
                } label: {
                    Label("Add Group", systemImage: "plus.square.on.square")
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
                .help("Add a nested group of rules")
            }
        }
        .padding(depth > 0 ? 8 : 0)
        .background(
            depth > 0 ? Color.secondary.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8)
        )
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Match")
            Picker("", selection: $group.matchType) {
                Text("all").tag(SmartPlaylistCriteria.MatchType.all)
                Text("any").tag(SmartPlaylistCriteria.MatchType.any)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            Text("of these")
            Spacer()
            if let onRemoveGroup {
                Button(action: onRemoveGroup) {
                    Image(systemName: "xmark")
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.borderless)
                .help("Remove group")
            }
        }
        .font(.subheadline)
    }

    private func addRule(after rule: EditableRule) {
        guard let index = group.rules.firstIndex(where: { $0.id == rule.id }) else {
            group.rules.append(EditableRule())
            return
        }
        group.rules.insert(EditableRule(), at: index + 1)
    }

    private func removeRule(_ rule: EditableRule) {
        guard childCount > 1 else { return }
        group.rules.removeAll { $0.id == rule.id }
    }

    private func removeGroup(_ child: EditableGroup) {
        group.groups.removeAll { $0.id == child.id }
    }
}

// MARK: - Rule Row Layout

/// Shared widths/spacing so every control in a rule row lines up across rows. The widths
/// are kept small enough that a full row fits inside the sheet without overflowing, which
/// is what previously compressed the dropdowns and ate the side padding.
private enum RuleLayout {
    static let fieldWidth: CGFloat = 150
    static let operatorWidth: CGFloat = 150
    static let valueWidth: CGFloat = 150
    static let spacing: CGFloat = 8
}

// MARK: - Smart Rule Row

private struct SmartRuleRow: View {
    @Binding var rule: EditableRule
    let canRemove: Bool
    let onAdd: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: RuleLayout.spacing) {
            Picker("", selection: $rule.field) {
                ForEach(SmartField.allCases) { field in
                    Text(field.displayName).tag(field)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: RuleLayout.fieldWidth)
            .onChange(of: rule.field) { _, newField in
                // Keep operator/value valid for the newly-selected field.
                if !newField.operators.contains(rule.condition) {
                    rule.condition = newField.operators.first ?? .equals
                }
                rule.value = newField.defaultValue(for: rule.condition)
            }

            Picker("", selection: conditionBinding) {
                ForEach(rule.field.operators, id: \.self) { condition in
                    Text(condition.displayName(for: rule.field.valueKind)).tag(condition)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: RuleLayout.operatorWidth)

            valueEditor

            Spacer(minLength: 0)

            Button(action: onRemove) {
                Image(systemName: "minus")
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.bordered)
            .disabled(!canRemove)
            .help("Remove rule")

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.bordered)
            .help("Add rule")
        }
    }

    @ViewBuilder private var valueEditor: some View {
        switch rule.field.valueKind {
        case .text:
            TextField("Value", text: $rule.value)
                .textFieldStyle(.roundedBorder)
                .frame(width: RuleLayout.valueWidth)
                .overlay(alignment: .trailing) {
                    if hasInvalidRegex {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                            .padding(.trailing, 6)
                            .help("Invalid pattern")
                    }
                }
                .help(hasInvalidRegex ? String(localized: "Invalid pattern") : "")

        case .number:
            TextField("Value", text: $rule.value)
                .textFieldStyle(.roundedBorder)
                .frame(width: RuleLayout.valueWidth)
                .onChange(of: rule.value) { _, newValue in
                    let digits = newValue.filter { $0.isNumber }
                    if digits != newValue { rule.value = digits }
                }

        case .duration:
            TextField("H:MM:SS", text: $rule.value)
                .textFieldStyle(.roundedBorder)
                .frame(width: RuleLayout.valueWidth)
                .onChange(of: rule.value) { _, newValue in
                    let allowed = newValue.filter { $0.isNumber || $0 == ":" }
                    if allowed != newValue { rule.value = allowed }
                }

        case .date:
            if rule.condition.isRelativeDate {
                HStack(spacing: 4) {
                    TextField("N", text: relativeAmountBinding)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 50)

                    Picker("", selection: relativeUnitBinding) {
                        ForEach(SmartPlaylistRelativeDate.Unit.allCases) { unit in
                            Text(unit.displayName).tag(unit)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 90)
                }
                .frame(width: RuleLayout.valueWidth, alignment: .leading)
            } else {
                DatePicker("", selection: dateBinding, displayedComponents: [.date])
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .frame(width: RuleLayout.valueWidth)
            }

        case .boolean:
            Picker("", selection: boolBinding) {
                Text("Yes").tag(true)
                Text("No").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: RuleLayout.valueWidth)
        }
    }

    private var hasInvalidRegex: Bool {
        rule.condition == .regex &&
        !rule.value.isEmpty &&
        !SmartPlaylistRegex.isValid(rule.value)
    }

    /// Coerces the operator selection to always be one of the current field's valid
    /// operators. Without this, switching to a field whose operator set excludes the
    /// previously-selected condition leaves the menu holding a value that is no longer
    /// an option.
    private var conditionBinding: Binding<SmartPlaylistCriteria.Condition> {
        Binding(
            get: {
                let operators = rule.field.operators
                return operators.contains(rule.condition) ? rule.condition : (operators.first ?? .equals)
            },
            set: { newCondition in
                let wasRelative = rule.condition.isRelativeDate
                rule.condition = newCondition
                // Switching between "in the last N ..." and a calendar date changes the
                // value's format, so start the new form from its default.
                if rule.field.valueKind == .date, wasRelative != newCondition.isRelativeDate {
                    rule.value = rule.field.defaultValue(for: newCondition)
                }
            }
        )
    }

    /// A relative value is stored as "<amount><unit>", e.g. "4weeks". Split it leniently so
    /// a half-edited value (empty amount) keeps its unit while the user types.
    private var relativeParts: (digits: String, unit: SmartPlaylistRelativeDate.Unit) {
        let digits = String(rule.value.prefix { $0.isNumber })
        let unit = SmartPlaylistRelativeDate.Unit(rawValue: String(rule.value.dropFirst(digits.count))) ?? .days
        return (digits, unit)
    }

    private var relativeAmountBinding: Binding<String> {
        Binding(
            get: { relativeParts.digits },
            set: { text in rule.value = text.filter { $0.isNumber } + relativeParts.unit.rawValue }
        )
    }

    private var relativeUnitBinding: Binding<SmartPlaylistRelativeDate.Unit> {
        Binding(
            get: { relativeParts.unit },
            set: { rule.value = relativeParts.digits + $0.rawValue }
        )
    }

    /// Bridges the stored "yyyy-MM-dd" value string to the Date the picker edits.
    private var dateBinding: Binding<Date> {
        Binding(
            get: { SmartPlaylistDate.date(from: rule.value) ?? Date() },
            set: { rule.value = SmartPlaylistDate.string(from: $0) }
        )
    }

    /// Bridges the stored "true"/"false" value string to a Bool the picker edits.
    private var boolBinding: Binding<Bool> {
        Binding(
            get: { rule.value.lowercased() == "true" },
            set: { rule.value = $0 ? "true" : "false" }
        )
    }
}

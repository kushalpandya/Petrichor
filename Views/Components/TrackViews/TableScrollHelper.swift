import AppKit
import SwiftUI

/// Scrolls the selected row of the SwiftUI `Table` it is placed behind into view.
///
/// SwiftUI's `Table` has no scroll-to API, but on macOS it is an `NSTableView`, and SwiftUI
/// applies the selection to it. So rather than mapping a track to a row index (which section
/// headers would throw off), this finds that table and scrolls to whatever row it has selected.
/// Bump `trigger` after changing the selection. If the table can't be found, nothing happens.
struct TableScrollHelper: NSViewRepresentable {
    let trigger: Int

    func makeNSView(context: Context) -> NSView {
        PassthroughView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard context.coordinator.lastTrigger != trigger else { return }
        context.coordinator.lastTrigger = trigger
        // SwiftUI pushes the new selection into the table a moment later.
        Self.scrollSelectedRowIntoView(from: view, attemptsLeft: 5)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(lastTrigger: trigger)
    }

    final class Coordinator {
        var lastTrigger: Int

        init(lastTrigger: Int) {
            self.lastTrigger = lastTrigger
        }
    }

    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    // MARK: - Scrolling

    private static func scrollSelectedRowIntoView(from helper: NSView, attemptsLeft: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak helper] in
            guard let helper, let table = tableBehind(helper) else { return }

            let row = table.selectedRow
            guard row >= 0 else {
                if attemptsLeft > 0 {
                    scrollSelectedRowIntoView(from: helper, attemptsLeft: attemptsLeft - 1)
                }
                return
            }
            center(row: row, in: table)
        }
    }

    /// The table whose scroll view overlaps the helper the most (the helper is the table's
    /// background, so they occupy the same area).
    private static func tableBehind(_ helper: NSView) -> NSTableView? {
        guard let root = helper.window?.contentView else { return nil }
        let helperRect = helper.convert(helper.bounds, to: nil)

        var best: (table: NSTableView, area: CGFloat)?
        for table in tableViews(in: root) {
            let container = table.enclosingScrollView ?? table
            let overlap = container.convert(container.bounds, to: nil).intersection(helperRect)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) {
                best = (table, area)
            }
        }
        return best?.table
    }

    private static func tableViews(in view: NSView) -> [NSTableView] {
        var found: [NSTableView] = []
        if let table = view as? NSTableView { found.append(table) }
        for subview in view.subviews {
            found.append(contentsOf: tableViews(in: subview))
        }
        return found
    }

    /// Centers the row unless it is already fully on screen.
    private static func center(row: Int, in table: NSTableView) {
        guard let scrollView = table.enclosingScrollView else {
            table.scrollRowToVisible(row)
            return
        }

        let rowRect = table.rect(ofRow: row)
        if table.visibleRect.contains(rowRect) { return }

        let clip = scrollView.contentView
        let insets = clip.contentInsets
        let visibleHeight = clip.bounds.height - insets.top - insets.bottom
        let minY = -insets.top
        let maxY = max(minY, table.bounds.height - clip.bounds.height + insets.bottom)
        let targetY = min(max(rowRect.midY - visibleHeight / 2 - insets.top, minY), maxY)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: targetY))
        }
        scrollView.reflectScrolledClipView(clip)
    }
}

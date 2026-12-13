import AppKit

/// Crossfades the window's titlebar/toolbar strip while the now-playing page hides
/// or restores the toolbar. AppKit changes toolbar visibility without an animation,
/// so a short-lived snapshot of the strip bridges the change.
@MainActor
enum TitlebarTransition {
    static func fadeOutToolbar(in window: NSWindow, duration: TimeInterval = 0.3) {
        guard let toolbar = window.toolbar, toolbar.isVisible else { return }
        let overlay = makeOverlay(for: window)
        toolbar.isVisible = false
        fade(overlay, in: window, duration: duration)
    }

    static func fadeInToolbar(in window: NSWindow, duration: TimeInterval = 0.3) {
        guard let toolbar = window.toolbar, !toolbar.isVisible else { return }
        let overlay = makeOverlay(for: window)
        toolbar.isVisible = true
        fade(overlay, in: window, duration: duration)
    }

    private static func makeOverlay(for window: NSWindow) -> NSWindow? {
        guard let theme = window.contentView?.superview else { return nil }

        let titlebarHeight = max(0, window.frame.height - window.contentLayoutRect.height)
        guard titlebarHeight > 1 else { return nil }
        let strip = NSRect(
            x: 0,
            y: theme.bounds.height - titlebarHeight,
            width: theme.bounds.width,
            height: titlebarHeight
        )
        guard let representation = theme.bitmapImageRepForCachingDisplay(in: strip) else {
            return nil
        }
        theme.cacheDisplay(in: strip, to: representation)

        let image = NSImage(size: strip.size)
        image.addRepresentation(representation)

        let screenRect = window.convertToScreen(NSRect(
            x: 0,
            y: window.frame.height - titlebarHeight,
            width: window.frame.width,
            height: titlebarHeight
        ))
        let overlay = NSWindow(
            contentRect: screenRect,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.ignoresMouseEvents = true
        overlay.level = .normal
        overlay.collectionBehavior = [.transient, .ignoresCycle]

        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.frame = NSRect(origin: .zero, size: screenRect.size)
        overlay.contentView = imageView

        window.addChildWindow(overlay, ordered: .above)
        overlay.orderFront(nil)
        return overlay
    }

    private static func fade(_ overlay: NSWindow?, in window: NSWindow, duration: TimeInterval) {
        guard let overlay else { return }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            overlay.animator().alphaValue = 0
        } completionHandler: {
            window.removeChildWindow(overlay)
            overlay.orderOut(nil)
        }
    }
}

//
// MenuBarManager class
//
// This class handles the menu bar options, status bar lyrics, and interactions for the app.
//

import AppKit
import Combine
import QuartzCore
import SwiftUI

private final class MenuBarLyricsView: NSView {
    static let lyricsItemWidth: CGFloat = 188
    private static let horizontalPadding: CGFloat = 6
    private static let iconSize: CGFloat = 16
    private static let iconTextSpacing: CGFloat = 6
    private static let fadeEdgeWidth: CGFloat = 14

    override var isFlipped: Bool { true }

    private let iconView: NSImageView = {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyDown
        view.imageAlignment = .alignCenter
        return view
    }()

    private let clipContainer: NSView = {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        return view
    }()

    private let textLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        label.wantsLayer = true
        return label
    }()

    private let fadeMaskLayer = CAGradientLayer()

    private var currentText = ""
    private var currentDuration: TimeInterval?
    private var isOverflowing = false
    private var isPlaying = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizingMask = [.width, .height]

        addSubview(iconView)
        addSubview(clipContainer)
        clipContainer.addSubview(textLabel)

        fadeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMaskLayer.colors = [
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // Pass mouse events straight through to NSStatusBarButton so native highlight & menu work.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func setIcon(systemSymbolName: String, isPlaying: Bool) {
        self.isPlaying = isPlaying
        if let image = NSImage(systemSymbolName: systemSymbolName, accessibilityDescription: "Petrichor") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            let configured = image.withSymbolConfiguration(config) ?? image
            configured.isTemplate = true
            iconView.image = configured
        }
        textLabel.alphaValue = isPlaying ? 1.0 : 0.65
        if !isPlaying {
            stopMarquee()
        } else if isOverflowing {
            startMarqueeIfNeeded()
        }
    }

    func setText(_ text: String, lineDuration: TimeInterval?) {
        guard text != currentText else { return }
        currentText = text
        currentDuration = lineDuration

        stopMarquee()

        textLabel.stringValue = text
        textLabel.alphaValue = isPlaying ? 1.0 : 0.65
        needsLayout = true
        layoutSubtreeIfNeeded()
        startMarqueeIfNeeded()
    }

    override func layout() {
        super.layout()

        let height = bounds.height
        let width = bounds.width

        let iconY = floor((height - Self.iconSize) / 2.0)
        iconView.frame = NSRect(
            x: Self.horizontalPadding,
            y: iconY,
            width: Self.iconSize,
            height: Self.iconSize
        )

        let clipX = Self.horizontalPadding + Self.iconSize + Self.iconTextSpacing
        let clipW = max(0, width - clipX - Self.horizontalPadding)
        clipContainer.frame = NSRect(x: clipX, y: 0, width: clipW, height: height)

        let textSize = textLabel.fittingSize
        let textW = ceil(textSize.width)
        let textH = ceil(textSize.height)
        let textY = floor((height - textH) / 2.0 + 0.5)
        isOverflowing = textW > clipW && clipW > 0
        let textX = isOverflowing ? 0 : floor((clipW - textW) / 2.0)
        textLabel.frame = NSRect(x: textX, y: textY, width: textW, height: textH)

        updateFadeMask(clipWidth: clipW, clipHeight: height)
    }

    private func updateFadeMask(clipWidth: CGFloat, clipHeight: CGFloat) {
        guard isOverflowing, clipWidth > Self.fadeEdgeWidth * 2 else {
            clipContainer.layer?.mask = nil
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMaskLayer.frame = CGRect(x: 0, y: 0, width: clipWidth, height: clipHeight)
        let edgeRatio = min(0.15, Double(Self.fadeEdgeWidth / clipWidth))
        fadeMaskLayer.locations = [
            0.0 as NSNumber,
            0.0 as NSNumber,
            (1.0 - edgeRatio) as NSNumber,
            1.0 as NSNumber
        ]
        clipContainer.layer?.mask = fadeMaskLayer
        CATransaction.commit()
    }

    private func stopMarquee() {
        textLabel.layer?.removeAnimation(forKey: "lyricsMarquee")
        textLabel.layer?.transform = CATransform3DIdentity
    }

    private func startMarqueeIfNeeded() {
        stopMarquee()
        guard isPlaying, isOverflowing, let textLayer = textLabel.layer else { return }

        let clipW = clipContainer.bounds.width
        let textW = ceil(textLabel.fittingSize.width)
        let overflow = textW - clipW + 6
        guard overflow > 2 else { return }

        let leadPause: TimeInterval = 0.9
        let tailPause: TimeInterval = 0.8
        let targetScrollDuration: TimeInterval
        if let lineDur = currentDuration, lineDur > (leadPause + tailPause + 0.6) {
            let available = lineDur - leadPause - tailPause
            let natural = TimeInterval(overflow / 30.0)
            targetScrollDuration = min(max(natural, available * 0.85), max(natural, 1.2))
        } else {
            targetScrollDuration = TimeInterval(overflow / 30.0)
        }
        let scrollDuration = max(1.0, min(targetScrollDuration, 12.0))
        let totalDuration = leadPause + scrollDuration + tailPause

        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = [0.0, 0.0, -overflow, -overflow]
        anim.keyTimes = [
            0.0 as NSNumber,
            (leadPause / totalDuration) as NSNumber,
            ((leadPause + scrollDuration) / totalDuration) as NSNumber,
            1.0 as NSNumber
        ]
        anim.timingFunctions = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .linear)
        ]
        anim.duration = totalDuration
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        textLayer.add(anim, forKey: "lyricsMarquee")
    }
}

class MenuBarManager: NSObject {
    private static let closeToMenubarKey = "closeToMenubar"
    private static let showMenuBarLyricsKey = "showMenuBarLyrics"

    private var statusItem: NSStatusItem?
    private var lyricsView: MenuBarLyricsView?
    private let playbackManager: PlaybackManager
    private let playlistManager: PlaylistManager
    private let libraryManager: LibraryManager

    private var cancellables = Set<AnyCancellable>()
    private var lyricsLoadTask: Task<Void, Never>?
    private var currentTrackId: UUID?
    private var currentLyrics: [LyricLine] = []
    private var hasTimedLyrics = false
    private var lastDisplayedText: String?
    private var lastCloseToMenubar = false
    private var lastShowMenuBarLyrics = false
    private var isShowingLyricsSlot = false

    private var isCloseToMenubarEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.closeToMenubarKey)
    }

    private var isMenuBarLyricsEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.showMenuBarLyricsKey)
    }

    private var shouldShowStatusItem: Bool {
        isCloseToMenubarEnabled || isMenuBarLyricsEnabled
    }

    init(
        playbackManager: PlaybackManager,
        playlistManager: PlaylistManager,
        libraryManager: LibraryManager
    ) {
        self.playbackManager = playbackManager
        self.playlistManager = playlistManager
        self.libraryManager = libraryManager
        super.init()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePreferencesChange),
            name: UserDefaults.didChangeNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateMenuBarIcon),
            name: NSNotification.Name("PlaybackStateChanged"),
            object: nil
        )

        setupBindings()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.lastCloseToMenubar = self.isCloseToMenubarEnabled
            self.lastShowMenuBarLyrics = self.isMenuBarLyricsEnabled
            if self.shouldShowStatusItem {
                self.setupMenuBar()
                self.handleTrackChange(self.playbackManager.currentTrack)
            }
        }
    }

    deinit {
        lyricsLoadTask?.cancel()
        cancellables.removeAll()
        NotificationCenter.default.removeObserver(self)
    }

    private func setupBindings() {
        playbackManager.$currentTrack
            .receive(on: DispatchQueue.main)
            .sink { [weak self] track in
                self?.handleTrackChange(track)
            }
            .store(in: &cancellables)

        playbackManager.$isPlaying
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateMenuBarIcon()
                self?.updateStatusBarLyrics(for: self?.playbackManager.playbackProgressState.currentTime ?? 0)
            }
            .store(in: &cancellables)

        playbackManager.playbackProgressState.$currentTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] time in
                self?.updateStatusBarLyrics(for: time)
            }
            .store(in: &cancellables)

        Task { @MainActor [weak self] in
            guard let self else { return }
            LyricsStore.shared.$cached
                .receive(on: DispatchQueue.main)
                .sink { [weak self] cached in
                    guard let self, let cached, cached.trackId == self.currentTrackId else { return }
                    self.currentLyrics = cached.lines
                    self.hasTimedLyrics = cached.hasTimed
                    self.updateStatusBarLyrics(for: self.playbackManager.playbackProgressState.currentTime)
                }
                .store(in: &self.cancellables)
        }
    }

    @objc
    private func handlePreferencesChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let closeEnabled = self.isCloseToMenubarEnabled
            let lyricsEnabled = self.isMenuBarLyricsEnabled
            let changed = closeEnabled != self.lastCloseToMenubar ||
                lyricsEnabled != self.lastShowMenuBarLyrics ||
                (self.shouldShowStatusItem && self.statusItem == nil)
            guard changed else { return }
            self.lastCloseToMenubar = closeEnabled
            self.lastShowMenuBarLyrics = lyricsEnabled
            if self.shouldShowStatusItem {
                let wasHidden = self.statusItem == nil
                self.setupMenuBar()
                if lyricsEnabled {
                    if self.currentTrackId != self.playbackManager.currentTrack?.id || self.currentLyrics.isEmpty {
                        self.handleTrackChange(self.playbackManager.currentTrack)
                    } else {
                        self.updateStatusBarLyrics(for: self.playbackManager.playbackProgressState.currentTime)
                    }
                } else {
                    self.deactivateLyricsSlot()
                }
                if !wasHidden {
                    self.updateMenu()
                }
            } else {
                self.removeMenuBar()
            }
        }
    }

    private func setupMenuBar() {
        guard statusItem == nil else { return }

        guard !NSApp.windows.isEmpty else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.shouldShowStatusItem else { return }
                self.setupMenuBar()
            }
            return
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        isShowingLyricsSlot = false

        updateMenuBarIcon()
        updateMenu()
        updateStatusBarLyrics(for: playbackManager.playbackProgressState.currentTime)

        Logger.info("Menubar setup complete")
    }

    @objc
    private func updateMenuBarIcon() {
        let iconName = playbackManager.isPlaying ? Icons.playCircleFill : Icons.pauseCircleFill
        if isShowingLyricsSlot {
            lyricsView?.setIcon(systemSymbolName: iconName, isPlaying: playbackManager.isPlaying)
        } else {
            applyCompactIcon()
        }
        updateMenu()
    }

    private func removeMenuBar() {
        lyricsLoadTask?.cancel()
        lyricsLoadTask = nil
        lastDisplayedText = nil
        lyricsView?.removeFromSuperview()
        lyricsView = nil
        isShowingLyricsSlot = false
        if let statusItem = statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    @objc
    private func updateMenu() {
        guard let statusItem = statusItem else { return }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.minimumWidth = 180

        let isStream = playbackManager.hasStation

        let playPauseItem = NSMenuItem(
            title: playbackManager.playPauseActionTitle,
            action: #selector(togglePlayPause),
            keyEquivalent: ""
        )
        playPauseItem.target = self
        playPauseItem.isEnabled = true
        if #available(macOS 26.0, *) {
            playPauseItem.image = NSImage(systemSymbolName: Icons.playPauseFill, accessibilityDescription: nil)
            playPauseItem.image?.size = NSSize(width: 16, height: 16)
            playPauseItem.image?.isTemplate = true
        }
        menu.addItem(playPauseItem)

        let nextItem = NSMenuItem(
            title: String(localized: "Next"),
            action: #selector(playNext),
            keyEquivalent: ""
        )
        nextItem.target = self
        nextItem.isEnabled = !isStream
        if #available(macOS 26.0, *) {
            nextItem.image = NSImage(systemSymbolName: Icons.nextFill, accessibilityDescription: nil)
            nextItem.image?.size = NSSize(width: 16, height: 16)
            nextItem.image?.isTemplate = true
        }
        menu.addItem(nextItem)

        let previousItem = NSMenuItem(
            title: String(localized: "Previous"),
            action: #selector(playPrevious),
            keyEquivalent: ""
        )
        previousItem.target = self
        previousItem.isEnabled = !isStream
        if #available(macOS 26.0, *) {
            previousItem.image = NSImage(systemSymbolName: Icons.previousFIll, accessibilityDescription: nil)
            previousItem.image?.size = NSSize(width: 16, height: 16)
            previousItem.image?.isTemplate = true
        }
        menu.addItem(previousItem)

        menu.addItem(NSMenuItem.separator())

        let shuffleItem = NSMenuItem(
            title: String(localized: "Shuffle"),
            action: #selector(toggleShuffle),
            keyEquivalent: ""
        )
        shuffleItem.target = self
        shuffleItem.state = playlistManager.isShuffleEnabled ? .on : .off
        shuffleItem.isEnabled = true
        if #available(macOS 26.0, *) {
            shuffleItem.image = NSImage(systemSymbolName: Icons.shuffleFill, accessibilityDescription: nil)
            shuffleItem.image?.size = NSSize(width: 16, height: 16)
            shuffleItem.image?.isTemplate = true
        }
        menu.addItem(shuffleItem)

        let lyricsItem = NSMenuItem(
            title: String(localized: "Show Menu Bar Lyrics"),
            action: #selector(toggleMenuBarLyrics),
            keyEquivalent: ""
        )
        lyricsItem.target = self
        lyricsItem.state = isMenuBarLyricsEnabled ? .on : .off
        lyricsItem.isEnabled = true
        menu.addItem(lyricsItem)

        menu.addItem(NSMenuItem.separator())

        let showWindowItem = NSMenuItem(
            title: String(localized: "Show Petrichor"),
            action: #selector(showMainWindow),
            keyEquivalent: ""
        )
        showWindowItem.target = self
        showWindowItem.isEnabled = true
        menu.addItem(showWindowItem)

        let showMiniPlayerItem = NSMenuItem(
            title: String(localized: "Show Mini Player"),
            action: #selector(showMiniPlayer),
            keyEquivalent: ""
        )
        showMiniPlayerItem.target = self
        showMiniPlayerItem.isEnabled = playbackManager.hasPlayableContent
        menu.addItem(showMiniPlayerItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: String(localized: "Quit Petrichor"),
            action: #selector(quitApp),
            keyEquivalent: ""
        )
        quitItem.target = self
        quitItem.isEnabled = true
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Actions

    @objc
    private func togglePlayPause() {
        playbackManager.togglePlayPause()
        updateMenu()
    }

    @objc
    private func playNext() {
        playlistManager.playNextTrack()
        updateMenu()
    }

    @objc
    private func playPrevious() {
        playlistManager.playPreviousTrack()
        updateMenu()
    }

    @objc
    private func toggleShuffle() {
        playlistManager.toggleShuffle()
        updateMenu()
    }

    @objc
    private func toggleMenuBarLyrics() {
        let newValue = !isMenuBarLyricsEnabled
        UserDefaults.standard.set(newValue, forKey: Self.showMenuBarLyricsKey)
        handlePreferencesChange()
    }

    @objc
    private func showMainWindow() {
        Logger.info("Showing main window from menubar")

        NSApp.setActivationPolicy(.regular)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let window = WindowManager.shared.mainWindow {
                window.makeKeyAndOrderFront(nil)
                window.level = .floating

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    window.level = .normal
                }
            } else if let window = NSApp.windows.first {
                window.makeKeyAndOrderFront(nil)
                window.level = .floating

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    window.level = .normal
                }
            }
        }
    }

    @MainActor
    @objc
    private func showMiniPlayer() {
        MiniPlayerWindowManager.shared.show()
    }

    @objc
    private func quitApp() {
        NSApp.terminate(nil)
    }
}

// MARK: - Menu Bar Lyrics

private extension MenuBarManager {
    func activateLyricsSlot() {
        guard let statusItem, let button = statusItem.button else { return }
        guard !isShowingLyricsSlot else { return }

        isShowingLyricsSlot = true
        button.image = nil
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        statusItem.length = MenuBarLyricsView.lyricsItemWidth

        let view = lyricsView ?? MenuBarLyricsView(frame: button.bounds)
        view.frame = button.bounds
        if view.superview !== button {
            button.addSubview(view)
        }
        lyricsView = view

        let iconName = playbackManager.isPlaying ? Icons.playCircleFill : Icons.pauseCircleFill
        view.setIcon(systemSymbolName: iconName, isPlaying: playbackManager.isPlaying)
    }

    func deactivateLyricsSlot() {
        lastDisplayedText = nil
        lyricsView?.removeFromSuperview()
        isShowingLyricsSlot = false

        guard let statusItem, let button = statusItem.button else { return }
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        statusItem.length = NSStatusItem.squareLength
        applyCompactIcon()
    }

    func applyCompactIcon() {
        guard let button = statusItem?.button, !isShowingLyricsSlot else { return }
        let iconName = playbackManager.isPlaying ? Icons.playCircleFill : Icons.pauseCircleFill
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Petrichor") {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            button.image = image
        }
    }

    func handleTrackChange(_ track: Track?) {
        lyricsLoadTask?.cancel()
        lyricsLoadTask = nil

        guard let track else {
            currentTrackId = nil
            currentLyrics = []
            hasTimedLyrics = false
            deactivateLyricsSlot()
            return
        }

        currentTrackId = track.id
        currentLyrics = []
        hasTimedLyrics = false

        guard isMenuBarLyricsEnabled else {
            deactivateLyricsSlot()
            return
        }

        updateStatusBarLyrics(for: playbackManager.playbackProgressState.currentTime)

        let trackId = track.id
        let dbQueue = libraryManager.databaseManager.dbQueue
        let databaseManager = libraryManager.databaseManager

        lyricsLoadTask = Task { [weak self] in
            do {
                let loaded = try await LyricsStore.shared.lyrics(
                    for: track,
                    using: dbQueue,
                    databaseManager: databaseManager
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.currentTrackId == trackId else { return }
                    self.currentLyrics = loaded.lines
                    self.hasTimedLyrics = loaded.hasTimed
                    self.updateStatusBarLyrics(for: self.playbackManager.playbackProgressState.currentTime)
                }
            } catch is CancellationError {
                return
            } catch {
                Logger.info("MenuBarManager: Failed to load lyrics for '\(track.title)': \(error.localizedDescription)")
            }
        }
    }

    func updateStatusBarLyrics(for time: TimeInterval) {
        guard statusItem != nil else { return }

        guard isMenuBarLyricsEnabled, let track = playbackManager.currentTrack else {
            if isShowingLyricsSlot {
                deactivateLyricsSlot()
            }
            return
        }

        let active = activeLyric(at: time)
        let resolved = active?.text ?? fallbackTrackLabel(for: track)
        guard !resolved.isEmpty else {
            if isShowingLyricsSlot {
                deactivateLyricsSlot()
            }
            return
        }

        activateLyricsSlot()

        guard resolved != lastDisplayedText else { return }
        lastDisplayedText = resolved
        lyricsView?.setText(resolved, lineDuration: active?.duration)
    }

    func activeLyric(at time: TimeInterval) -> (text: String, duration: TimeInterval?)? {
        guard hasTimedLyrics, !currentLyrics.isEmpty else { return nil }

        guard let line = currentLyrics.first(where: { line in
            if let end = line.endTime {
                return time >= line.startTime && time < end
            } else {
                return line.startTime <= time
            }
        }) else {
            return nil
        }

        let cleaned = normalizeSingleLine(line.text)
        guard !cleaned.isEmpty else { return nil }
        let duration = line.endTime.map { max(0, $0 - line.startTime) }
        return (cleaned, duration)
    }

    func fallbackTrackLabel(for track: Track) -> String {
        let title = normalizeSingleLine(track.title)
        let artist = normalizeSingleLine(track.artist)
        if !title.isEmpty && !artist.isEmpty && artist != "Unknown Artist" {
            return "\(title) - \(artist)"
        }
        return title
    }

    func normalizeSingleLine(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

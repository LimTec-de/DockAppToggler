import AppKit

/// One permission the wizard walks the user through.
@MainActor
struct PermissionStep {
    let title: String
    /// What the app needs this permission for, in a few words.
    let purpose: String
    let settingsURLString: String
    let isGranted: () -> Bool
    /// For grants macOS only applies to new processes: asks a new one. Nil if the
    /// running app sees the grant itself.
    let isGrantedAfterRestart: (() async -> Bool)?
    /// Removes a list entry that belongs to a differently signed copy of the app. macOS
    /// shows it as enabled, but it does not apply to this copy.
    let resetEntry: (() async throws -> Void)?
    /// System consent dialogs (microphone/speech) must finish before the next step.
    let requestAccess: ((@escaping @MainActor @Sendable () -> Void) -> Void)?

    init(title: String, purpose: String = "", settingsURLString: String, isGranted: @escaping () -> Bool,
         isGrantedAfterRestart: (() async -> Bool)? = nil,
         resetEntry: (() async throws -> Void)? = nil,
         requestAccess: ((@escaping @MainActor @Sendable () -> Void) -> Void)? = nil) {
        self.title = title
        self.purpose = purpose
        self.settingsURLString = settingsURLString
        self.isGranted = isGranted
        self.isGrantedAfterRestart = isGrantedAfterRestart
        self.resetEntry = resetEntry
        self.requestAccess = requestAccess
    }
}

/// One ordered permission flow: drag the app into supported Privacy lists, or use
/// the system consent dialog. Recheck grants and defer any relaunch until the end.
@MainActor
final class PermissionAssistantWindowController: NSWindowController, NSWindowDelegate {
    private static var current: PermissionAssistantWindowController?

    static func present(steps: [PermissionStep], onGranted: @escaping () -> Void = {},
                        onRestart: @escaping () -> Void = { NSApplication.restart() }) {
        if let existing = current {
            existing.completions.append(onGranted)
            existing.contentVC.update(steps: steps)
            existing.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }

        guard steps.contains(where: { !$0.isGranted() }) else {
            onGranted()
            return
        }

        let controller = PermissionAssistantWindowController(steps: steps, onGranted: onGranted, onRestart: onRestart)
        current = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private let contentVC: PermissionAssistantViewController
    private var completions: [() -> Void]

    private init(steps: [PermissionStep], onGranted: @escaping () -> Void, onRestart: @escaping () -> Void) {
        completions = [onGranted]
        contentVC = PermissionAssistantViewController(steps: steps)
        let window = NSWindow(contentViewController: contentVC)
        window.title = "Berechtigungen erteilen"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.setContentSize(NSSize(width: 540, height: 560))
        super.init(window: window)
        window.delegate = self
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: frame.minX + 24, y: frame.midY - window.frame.height / 2))
        }

        contentVC.onFinished = { [weak self] in
            guard let self else { return }
            let callbacks = self.completions
            self.completions.removeAll()
            Self.current = nil
            self.close()
            callbacks.forEach { $0() }
        }
        contentVC.onRestartRequested = onRestart
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowWillClose(_ notification: Notification) {
        // Retain an unfinished sequence and its startup callback when dismissed.
        contentVC.stop()
    }

    override func close() {
        contentVC.stop()
        super.close()
    }
}

@MainActor
private final class PermissionAssistantViewController: NSViewController {
    private var progress: PermissionWizardProgress
    private var stage: PermissionWizardProgress.Stage?
    private var automaticallyRequestedStage: PermissionWizardProgress.Stage?
    private var timer: Timer?
    private var newProcessCheck: Task<Void, Never>?
    private var restartTask: Task<Void, Never>?
    var onFinished: (() -> Void)?
    var onRestartRequested: (() -> Void)?

    private let appDisplayName = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
    private let progressLabel = NSTextField(labelWithString: "")
    private let headingLabel = NSTextField(labelWithString: "")
    private let overviewView = PermissionOverviewView()
    private let instructionsLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let dragGuideView = PermissionDragGuideView()
    private lazy var openButton = NSButton(title: "Einstellungen erneut öffnen", target: self, action: #selector(reopenSettings))
    private lazy var resetButton = NSButton(title: "Schon eingeschaltet, aber hier noch offen?", target: self, action: #selector(resetEntry))
    private lazy var restartButton = NSButton(title: "Jetzt neu starten", target: self, action: #selector(restartApp))

    init(steps: [PermissionStep]) {
        progress = PermissionWizardProgress(steps: steps)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = NSView()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        progressLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        progressLabel.textColor = .secondaryLabelColor

        headingLabel.font = .boldSystemFont(ofSize: 16)
        headingLabel.alignment = .center

        instructionsLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        instructionsLabel.textColor = .secondaryLabelColor
        instructionsLabel.alignment = .center
        instructionsLabel.preferredMaxLayoutWidth = 492

        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        statusLabel.preferredMaxLayoutWidth = 492

        openButton.bezelStyle = .rounded
        restartButton.bezelStyle = .rounded
        resetButton.isBordered = false
        resetButton.contentTintColor = .linkColor

        let buttonRow = NSStackView(views: [openButton, resetButton, restartButton])
        buttonRow.orientation = .vertical
        buttonRow.spacing = 8

        stack.addArrangedSubview(progressLabel)
        stack.addArrangedSubview(headingLabel)
        stack.addArrangedSubview(overviewView)
        stack.addArrangedSubview(instructionsLabel)
        stack.addArrangedSubview(dragGuideView)
        stack.addArrangedSubview(statusLabel)
        stack.setCustomSpacing(16, after: statusLabel)
        stack.addArrangedSubview(buttonRow)

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -22)
        ])
        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // A reopened window starts over with the current step.
        stage = nil
        automaticallyRequestedStage = nil
        startPolling()
        refresh()
    }

    func update(steps: [PermissionStep]) {
        progress.include(steps: steps)
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        newProcessCheck?.cancel()
        newProcessCheck = nil
        restartTask?.cancel()
        restartTask = nil
    }

    private func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        guard view.window?.isVisible == true else { return }
        openButton.isEnabled = progress.requestingIndex == nil
        let nextStage = progress.refresh()
        let currentIndex: Int?
        if case .permission(let index) = nextStage {
            currentIndex = index
        } else {
            currentIndex = nil
        }
        overviewView.update(progress: progress, currentIndex: currentIndex)
        let stageChanged = nextStage != stage
        if stageChanged {
            stage = nextStage
        }

        switch nextStage {
        case .permission(let index):
            if stageChanged {
                if timer == nil { startPolling() }
                showPermission(progress.steps[index], at: index)
            }
            checkInNewProcess(at: index)
            if automaticallyRequestedStage != nextStage {
                automaticallyRequestedStage = nextStage
                requestCurrentPermission()
            }
        case .restart:
            guard stageChanged else { return }
            showFinished(needsRestart: true)
            restartTask = Task { [weak self] in
                // Leave time to read why the app disappears for a moment.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.onRestartRequested?()
            }
        case .complete:
            guard stageChanged else { return }
            showFinished(needsRestart: false)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stage == .complete else { return }
                self.onFinished?()
            }
        }
    }

    private func showPermission(_ step: PermissionStep, at index: Int) {
        let usesSystemDialog = step.requestAccess != nil
        progressLabel.stringValue = "Schritt \(index + 1) von \(progress.steps.count)"
        headingLabel.stringValue = "\(step.title) freigeben"
        dragGuideView.permissionTitle = step.title
        dragGuideView.allowsDragging = !usesSystemDialog
        dragGuideView.isHidden = usesSystemDialog
        instructionsLabel.stringValue = usesSystemDialog
            ? "Erlaube \(step.title) im macOS-Dialog. Wurde die Freigabe bereits abgelehnt, öffnet der Assistent die passende Systemeinstellung automatisch."
            : "Ziehe das App-Symbol in die geöffnete Liste und schalte \(appDisplayName) dort ein. Steht die App schon in der Liste, genügt der Schalter."
        statusLabel.stringValue = step.isGrantedAfterRestart == nil
            ? "Sobald die Freigabe da ist, geht es hier automatisch weiter."
            : "Sobald die Freigabe da ist, startet \(appDisplayName) automatisch neu. Fragt macOS vorher selbst nach einem Neustart, kannst du zustimmen oder „Später“ wählen."
        openButton.title = usesSystemDialog ? "Freigabe erneut prüfen" : "Liste erneut öffnen"
        openButton.isHidden = false
        resetButton.isHidden = step.resetEntry == nil
        restartButton.isHidden = true
    }

    /// Runs one check at a time and at most every two seconds while the step is shown.
    private func checkInNewProcess(at index: Int) {
        guard newProcessCheck == nil, let isGranted = progress.steps[index].isGrantedAfterRestart else { return }
        newProcessCheck = Task { [weak self] in
            let granted = await isGranted()
            guard !Task.isCancelled else { return }
            if granted {
                self?.progress.confirmGrant(at: index)
            } else {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
            }
            self?.newProcessCheck = nil
            self?.refresh()
        }
    }

    private func showFinished(needsRestart: Bool) {
        stop()
        progressLabel.stringValue = ""
        headingLabel.stringValue = "Alle Berechtigungen erteilt ✓"
        instructionsLabel.stringValue = needsRestart
            ? "\(appDisplayName) startet jetzt neu, damit macOS die Freigaben übernimmt."
            : "Alle Funktionen sind bereit."
        statusLabel.stringValue = ""
        dragGuideView.isHidden = true
        openButton.isHidden = true
        resetButton.isHidden = true
        restartButton.isHidden = !needsRestart
    }

    @objc private func reopenSettings() {
        requestCurrentPermission()
    }

    private func requestCurrentPermission() {
        guard case .permission(let index) = stage else { return }
        let step = progress.steps[index]
        guard let request = step.requestAccess else {
            openSettings(step.settingsURLString)
            return
        }
        guard progress.beginRequest(at: index) else { return }
        openButton.isEnabled = false
        request { [weak self] in
            guard let self else { return }
            self.progress.finishRequest()
            self.refresh()
        }
    }

    @objc private func resetEntry() {
        guard case .permission(let index) = stage, let reset = progress.steps[index].resetEntry else { return }
        let step = progress.steps[index]
        resetButton.isEnabled = false
        Task {
            defer { resetButton.isEnabled = true }
            // Never remove an entry that is valid but not noticed yet.
            var isGranted = step.isGranted()
            if !isGranted, let isGrantedAfterRestart = step.isGrantedAfterRestart {
                isGranted = await isGrantedAfterRestart()
            }
            guard !isGranted else {
                progress.confirmGrant(at: index)
                refresh()
                return
            }
            do {
                try await reset()
                statusLabel.stringValue = "Der Eintrag gehörte zu einer anderen Version von \(appDisplayName) und ist entfernt. Ziehe das App-Symbol jetzt neu in die Liste und schalte es ein."
                openSettings(step.settingsURLString)
            } catch {
                Logger.error("Resetting \(step.title) failed: \(error.localizedDescription)")
                statusLabel.stringValue = "Der alte Eintrag ließ sich nicht entfernen. Wähle \(appDisplayName) in der Liste aus, klicke auf „–“ und ziehe das App-Symbol neu hinein."
            }
        }
    }

    @objc private func restartApp() {
        guard stage == .restart else { return }
        stop()
        onRestartRequested?()
    }

    private func openSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stop()
    }
}

@MainActor
private final class PermissionOverviewView: NSStackView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 492).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(progress: PermissionWizardProgress, currentIndex: Int?) {
        arrangedSubviews.forEach {
            removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for (index, step) in progress.steps.enumerated() {
            let row = PermissionOverviewRow(title: step.title, purpose: step.purpose,
                                            granted: progress.isDone(step), active: index == currentIndex)
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }
}

@MainActor
private final class PermissionOverviewRow: NSView {
    init(title: String, purpose: String, granted: Bool, active: Bool) {
        let titleLabel = NSTextField(labelWithString: title)
        let purposeLabel = NSTextField(labelWithString: purpose)
        let statusLabel = NSTextField(labelWithString: granted ? "Erteilt" : active ? "Jetzt einschalten" : "Offen")
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = active
            ? NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
            : NSColor.controlBackgroundColor.withAlphaComponent(0.75).cgColor

        let stateLabel = NSTextField(labelWithString: granted ? "✓" : active ? "●" : "○")
        stateLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        stateLabel.textColor = granted ? .systemGreen : active ? .controlAccentColor : .tertiaryLabelColor
        stateLabel.alignment = .center
        stateLabel.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        titleLabel.textColor = .labelColor

        purposeLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        purposeLabel.textColor = .secondaryLabelColor
        purposeLabel.isHidden = purpose.isEmpty
        let textStack = NSStackView(views: [titleLabel, purposeLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1

        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.textColor = granted ? .systemGreen : active ? .controlAccentColor : .secondaryLabelColor

        let row = NSStackView(views: [stateLabel, textStack, statusLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        row.setHuggingPriority(.required, for: .vertical)
        textStack.setHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)

        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            stateLabel.widthAnchor.constraint(equalToConstant: 20),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
private final class PermissionDragGuideView: NSView {
    private let appDragView = AppBundleDragView()
    private let appCaption = NSTextField(labelWithString: "Dieses Symbol ziehen")
    private let targetCaption = NSTextField(labelWithString: "in die Liste fallen lassen")
    private let targetView = PermissionDropTargetIllustrationView()

    var permissionTitle: String = "" {
        didSet { targetView.permissionTitle = permissionTitle }
    }

    var allowsDragging: Bool {
        get { appDragView.allowsDragging }
        set {
            appDragView.allowsDragging = newValue
            alphaValue = newValue ? 1.0 : 0.55
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.85).cgColor

        appCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        appCaption.textColor = .labelColor
        appCaption.alignment = .center

        targetCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        targetCaption.textColor = .labelColor
        targetCaption.alignment = .center

        [appDragView, appCaption, targetView, targetCaption].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 492),
            heightAnchor.constraint(equalToConstant: 152),

            appDragView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 30),
            appDragView.topAnchor.constraint(equalTo: topAnchor, constant: 22),

            appCaption.centerXAnchor.constraint(equalTo: appDragView.centerXAnchor),
            appCaption.topAnchor.constraint(equalTo: appDragView.bottomAnchor, constant: 8),
            appCaption.widthAnchor.constraint(equalToConstant: 150),

            targetView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            targetView.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            targetView.widthAnchor.constraint(equalToConstant: 192),
            targetView.heightAnchor.constraint(equalToConstant: 94),

            targetCaption.centerXAnchor.constraint(equalTo: targetView.centerXAnchor),
            targetCaption.topAnchor.constraint(equalTo: targetView.bottomAnchor, constant: 8),
            targetCaption.widthAnchor.constraint(equalToConstant: 190)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let start = NSPoint(x: 132, y: 88)
        let end = NSPoint(x: bounds.width - 242, y: 88)
        let path = NSBezierPath()
        path.move(to: start)
        path.curve(to: end, controlPoint1: NSPoint(x: 178, y: 116), controlPoint2: NSPoint(x: 222, y: 116))
        path.lineWidth = 3
        NSColor.controlAccentColor.withAlphaComponent(0.8).setStroke()
        path.stroke()

        let head = NSBezierPath()
        head.move(to: end)
        head.line(to: NSPoint(x: end.x - 12, y: end.y + 8))
        head.move(to: end)
        head.line(to: NSPoint(x: end.x - 4, y: end.y - 14))
        head.lineWidth = 3
        head.stroke()
    }
}

@MainActor
private final class PermissionDropTargetIllustrationView: NSView {
    var permissionTitle: String = "" {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let panel = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        NSColor.windowBackgroundColor.setFill()
        panel.fill()
        NSColor.separatorColor.setStroke()
        panel.lineWidth = 1
        panel.stroke()

        drawText("Datenschutz", in: NSRect(x: 12, y: 9, width: bounds.width - 24, height: 18),
                 font: .systemFont(ofSize: 11, weight: .semibold), color: .secondaryLabelColor)
        drawText(permissionTitle.isEmpty ? "Berechtigung" : permissionTitle,
                 in: NSRect(x: 12, y: 28, width: bounds.width - 24, height: 18),
                 font: .systemFont(ofSize: 12, weight: .semibold), color: .labelColor)

        let dropRect = NSRect(x: 10, y: 54, width: bounds.width - 20, height: 28)
        let dropPath = NSBezierPath(roundedRect: dropRect, xRadius: 7, yRadius: 7)
        NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
        dropPath.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.55).setStroke()
        dropPath.setLineDash([4, 3], count: 2, phase: 0)
        dropPath.lineWidth = 1.4
        dropPath.stroke()

        let appIconRect = NSRect(x: dropRect.minX + 8, y: dropRect.minY + 6, width: 16, height: 16)
        let appIcon = NSWorkspace.shared.icon(forFile: Bundle.main.bundleURL.path)
        appIcon.draw(in: appIconRect)
        let appName = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
        drawText("\(appName) hier ablegen",
                 in: NSRect(x: dropRect.minX + 30, y: dropRect.minY + 6, width: dropRect.width - 38, height: 17),
                 font: .systemFont(ofSize: 11, weight: .medium), color: .labelColor)
    }

    private func drawText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }
}

/// Shows the app's own icon and acts as a drag source providing the .app bundle's file URL,
/// so it can be dropped onto the Privacy & Security permission list.
@MainActor
private final class AppBundleDragView: NSView, NSDraggingSource {
    private let iconSize: CGFloat = 84
    var allowsDragging = true {
        didSet { window?.invalidateCursorRects(for: self) }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: iconSize),
            heightAnchor.constraint(equalToConstant: iconSize)
        ])

        let imageView = NSImageView()
        imageView.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundleURL.path)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // Route mouse events to this view, not the image subview, so dragging starts.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func resetCursorRects() {
        if allowsDragging { addCursorRect(bounds, cursor: .openHand) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard allowsDragging else { return }
        let bundleURL = Bundle.main.bundleURL
        let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        icon.size = bounds.size

        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

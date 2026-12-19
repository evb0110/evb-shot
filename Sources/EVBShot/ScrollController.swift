import AppKit

@MainActor
final class ScrollController: NSWindowController {
    private let source: CaptureSource
    private let spool: LongCapture
    private let onFinish: (CaptureArtifact) -> Void
    private let status = NSTextField(wrappingLabelWithString: "Preparing…")
    private let toggle = NSButton(title: "Pause", target: nil, action: nil)
    private let finishButton = NSButton(title: "Done", target: nil, action: nil)
    private var sampling: Task<Void, Never>?
    private var feed: ScrollFrameFeed?
    private var progress = "Scroll down"
    private var paused = false
    var isPaused:Bool { paused }
    private var finishing = false
    private let boundary = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let preview = NSImageView()
    var onCancel: (() -> Void)?

    init(source: CaptureSource, spool: LongCapture, onFinish: @escaping (CaptureArtifact) -> Void) {
        self.source = source; self.spool = spool; self.onFinish = onFinish
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 354, height: 48), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Scrolling Capture"; window.level = .floating; window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false; window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        window.isMovableByWindowBackground = true; window.isOpaque = false; window.backgroundColor = .clear
        super.init(window: window)
        let material = NSVisualEffectView()
        material.material = .hudWindow; material.state = .active
        material.wantsLayer = true; material.layer?.cornerRadius = 12; material.layer?.masksToBounds = true
        window.contentView = material
        status.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        status.maximumNumberOfLines = 2
        toggle.target = self; toggle.action = #selector(togglePause)
        finishButton.isEnabled = false
        finishButton.target = self; finishButton.action = #selector(finish)
        finishButton.bezelStyle = .rounded; finishButton.bezelColor = .controlAccentColor
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        finishButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        finishButton.imagePosition = .imageLeading
        // Keep each target stationary as the progress text and Pause/Resume change.
        for (index, button) in [toggle, cancel, finishButton].enumerated() {
            button.frame = CGRect(x: 119 + index * 76, y: 8, width: 70, height: 32)
            material.addSubview(button)
        }
        status.translatesAutoresizingMaskIntoConstraints = false; material.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 14),
            status.widthAnchor.constraint(equalToConstant: 105),
            status.centerYAnchor.constraint(equalTo: material.centerYAnchor)
        ])

        guard case let .display(id, selection?) = source,
              let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { window.center(); return }
        let bounds = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let region = CGRect(x: screen.frame.minX + selection.minX, y: screen.frame.maxY - selection.maxY,
                            width: selection.width, height: selection.height)
        let size = window.frame.size
        let x = max(bounds.minX, min(bounds.maxX - size.width, region.midX - size.width / 2))
        let above = region.maxY + 10, below = region.minY - size.height - 10
        let y = above + size.height <= bounds.maxY ? above : (below >= bounds.minY ? below : bounds.maxY - size.height)
        window.setFrameOrigin(CGPoint(x: x, y: y))

        // Keep the curtain independent of the draggable controls. All input goes
        // through to the target app, and the display stream excludes our process.
        boundary.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        boundary.setFrame(screen.frame, display: false)
        boundary.isOpaque = false; boundary.backgroundColor = .clear; boundary.hasShadow = false
        boundary.ignoresMouseEvents = true; boundary.hidesOnDeactivate = false; boundary.level = .floating
        let curtain = RecordingCurtainView(frame: CGRect(origin: .zero, size: screen.frame.size))
        curtain.region = region.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        boundary.contentView = curtain
        let left = region.minX - bounds.minX, right = bounds.maxX - region.maxX
        let width = min(240, max(100, max(left, right) - 12))
        let px = left >= right ? max(bounds.minX, region.minX - width - 12) : min(bounds.maxX - width, region.maxX + 12)
        let bottom = max(bounds.minY, min(region.minY, bounds.maxY - 200))
        preview.frame = CGRect(x: px - screen.frame.minX, y: bottom - screen.frame.minY,
                               width: width, height: bounds.maxY - bottom)
        preview.imageScaling = .scaleProportionallyUpOrDown; preview.imageAlignment = .alignBottom
        preview.setAccessibilityLabel("Stitched capture preview")
        curtain.addSubview(preview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func start() {
        if preview.superview != nil { boundary.orderFrontRegardless() }
        showWindow(nil)
        sampling = Task { [weak self] in
            guard let self else { return }
            do {
                let surface = try await CaptureEngine.surface(for:self.source)
                guard surface.height >= 48 else { throw ShotError("Choose a scrolling area at least 48 native pixels tall.") }
                let feed = ScrollFrameFeed(onFrame:{ [weak self] image in await self?.receive(image) },onError:{ [weak self] error in await self?.streamFailed(error) })
                self.feed = feed; try await feed.start(surface)
            } catch { await feed?.stop(); feed = nil; captureFailed(error) }
        }
    }
    func receive(_ image:CGImage) async {
        guard !paused, !finishing else { return }
        do {
            let frame = try await Task.detached(priority:.userInitiated) { try PixelFrame(image:image) }.value
            let update = try await spool.append(frame)
            guard case .appended = update else {
                if !paused && !finishing { status.stringValue = progress }
                return
            }
            let size = await spool.dimensions()
            if let thumbnail = try? await spool.thumbnail() {
                preview.image = NSImage(cgImage: thumbnail, size: NSSize(width: size.0, height: size.1))
            }
            guard !finishing else { return }
            finishButton.isEnabled = true
            status.toolTip = "\(size.0.formatted()) × \(size.1.formatted()) pixels"
            progress = size.1 == frame.height ? "Scroll down" : "\(size.0.formatted()) × \(size.1.formatted())"
            if !paused { status.stringValue = progress }
        } catch let error as ScrollAlignmentError {
            // Animation and intermediate scroll frames are not committed. The next
            // matching frame continues from the last good native viewport.
            guard !paused && !finishing else { return }
            status.toolTip = error.localizedDescription
            status.stringValue = error == .missing ? "Scroll back" : "Scroll slowly"
        } catch { captureFailed(error) }
    }
    private func captureFailed(_ error:Error) { paused = true; toggle.title = "Resume"; status.stringValue = error.localizedDescription; status.toolTip = error.localizedDescription }
    private func streamFailed(_ error:Error) { captureFailed(error); toggle.isEnabled = false }
    @objc private func togglePause() {
        paused.toggle(); toggle.title = paused ? "Resume" : "Pause"
        status.stringValue = paused ? "Paused" : progress
        if !paused, feed == nil { start() }
    }
    @objc private func finish() {
        guard !finishing else { return }
        finishing = true; sampling?.cancel()
        toggle.isEnabled = false; finishButton.isEnabled = false
        status.stringValue = "Saving…"
        Task {
            await sampling?.value
            await feed?.stop(); feed = nil
            do {
                let size = await spool.dimensions()
                let url = try await spool.finish()
                close()
                onFinish(CaptureArtifact(url: url, kind: .image, width: size.0, height: size.1, hasAudio: false, preview: preview.image))
            } catch {
                finishing = false; paused = true; toggle.title = "Resume"
                toggle.isEnabled = true; finishButton.isEnabled = true
                status.stringValue = error.localizedDescription
            }
        }
    }
    override func close() {
        boundary.orderOut(nil)
        super.close()
    }
    @objc private func cancel() {
        guard !finishing else { return }
        let alert = NSAlert(); alert.messageText = "Discard this scrolling capture?"
        alert.informativeText = "The captured pixels will be removed."
        alert.addButton(withTitle: "Keep Capturing"); alert.addButton(withTitle: "Discard")
        if alert.runModal() == .alertSecondButtonReturn {
            finishing = true
            sampling?.cancel()
            Task { await sampling?.value; await feed?.stop(); feed = nil; try? FileManager.default.removeItem(at: spool.folder); close(); onCancel?() }
        }
    }
}

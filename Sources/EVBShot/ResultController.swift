import AppKit
import AVKit
import UniformTypeIdentifiers

@MainActor
final class ResultController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    let artifact: CaptureArtifact
    private(set) var editDocument: ImageEditDocument?
    private(set) var canvas: ImageCanvas?
    private let scroll = NSScrollView()
    private let zoom = NSPopUpButton()
    private let dimensions = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let audio = NSButton(checkboxWithTitle: "Include audio", target: nil, action: nil)
    private let timeline = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let timeLabel = NSTextField(labelWithString: "0:00 / –:––")
    private var timeObserver: Any?
    private var durationObservation: NSKeyValueObservation?
    private let audioPlay = NSButton(title:"Play",target:nil,action:nil)
    private let savePath = NSButton(title: "Save & Copy Path", target: nil, action: nil)
    private let saveMedia = PrimaryButton(title: "Save & Copy", target: nil, action: nil)
    private let save = NSButton(title: "Save", target: nil, action: nil)
    private let cropApply = PrimaryButton(title: "Crop", target: nil, action: nil)
    private let cropCancel = NSButton(title: "Cancel", target: nil, action: nil)
    private let undoButton = NSButton()
    private let redoButton = NSButton()
    private let deleteButton = NSButton()
    let color = AnnotationColorButton(frame:.zero)
    private let stroke = NSPopUpButton()
    private let font = NSPopUpButton()
    private var toolButtons: [EditorTool: NSButton] = [:]
    private var actions = NSStackView()
    private var player: AVPlayer?
    private(set) var videoPlayerView:AVPlayerView?
    private(set) var videoCropView:VideoCropView?
    private let videoCropFrame = NSImageView()
    private(set) var videoEdits = VideoEdits()
    private(set) var videoTask:Task<Void,Never>?
    private var videoDuration:Double = 0
    private var trimming = false
    private var videoCropping = false
    private let trimVideo = NSButton(title:"Trim",target:nil,action:nil)
    private let cropVideo = NSButton(title:"Crop Frame",target:nil,action:nil)
    private let resetVideo = NSButton(title:"Reset",target:nil,action:nil)
    private var videoLoadObservation:NSKeyValueObservation?
    private weak var videoPoster:NSImageView?
    private weak var videoPlayButton:NSButton?
    private var previewTask: Task<Void,Never>?
    private var previewGenerator: AVAssetImageGenerator?
    private var playbackObservation: NSKeyValueObservation?
    private var resizeObserver: NSObjectProtocol?
    private let saveSettings: CaptureSaveSettings
    private let pasteboard: NSPasteboard
    private(set) var saveTask: Task<Void, Never>?
    var isSaving: Bool { saveTask != nil }
    private var busy: Bool { isSaving }
    private(set) var lastSavedURL: URL?
    private var savedState: ImageEditState?
    var onClose: (() -> Void)?

    init(_ artifact: CaptureArtifact, editingWorkspace: URL? = nil, saveSettings: CaptureSaveSettings = CaptureSaveSettings(), pasteboard: NSPasteboard = .general, mutePlayback:Bool = false) {
        self.artifact = artifact
        self.saveSettings = saveSettings; self.pasteboard = pasteboard
        let compact = artifact.kind == .audio
        let baseHeight:CGFloat = compact ? 150 : artifact.kind == .video ? 620 : 580
        let noticeHeight:CGFloat = compact ? artifact.notice.map {
            min(64,ceil(($0 as NSString).boundingRect(with:CGSize(width:392,height:10000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:NSFont.systemFont(ofSize:11)]).height)+12)
        } ?? 0 : 0
        let initialSize = NSSize(width:compact ? 468 : artifact.kind == .video ? 960 : 820,height:baseHeight+noticeHeight)
        let style:NSWindow.StyleMask = compact ? [.titled,.closable,.miniaturizable] : [.titled,.closable,.resizable,.miniaturizable]
        let window = EditorWindow(contentRect:CGRect(origin:.zero,size:initialSize), styleMask:style, backing:.buffered, defer:false)
        window.title = artifact.kind == .image ? "Screenshot" : compact ? "Audio Recording" : "Screen Recording"
        window.titleVisibility = compact ? .hidden : .visible
        window.toolbarStyle = .unifiedCompact
        window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false
        if compact { window.level = .floating; window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary] }
        super.init(window:window); window.delegate = self
        if artifact.kind == .image {
            window.historyCommand = { [weak self] redo in
                guard let self, !self.busy, self.canvas?.tool != .crop else { return }
                if redo { self.redo() } else { self.undo() }
            }
        }
        if artifact.kind == .image {
            do {
                let document = try ImageEditDocument(source: artifact.url, width: artifact.width, height: artifact.height, workspace: editingWorkspace)
                editDocument = document
                let canvas = ImageCanvas(document: document, preview: artifact.preview); self.canvas = canvas
                document.onChange = { [weak self] in self?.canvas?.refresh(); self?.updateControls() }
                canvas.onInteraction = { [weak self] in self?.updateControls() }
                canvas.onError = { [weak self] in self?.status.stringValue = $0.localizedDescription }
                scroll.documentView = canvas
            } catch { status.stringValue = error.localizedDescription }
        } else {
            player = AVPlayer(url:artifact.url)
            player?.isMuted = mutePlayback
        }
        setupControls()
        window.editorCommand = { [weak self] key, flags in
            self?.runCommand(key, flags: flags) ?? false
        }
        let toolbar = NSToolbar(identifier:"EVBShot.Editor")
        toolbar.delegate = self; toolbar.displayMode = .iconOnly; toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        let content = NSView(frame:CGRect(origin:.zero,size:initialSize))
        window.backgroundColor = .windowBackgroundColor
        let main: NSView
        if artifact.kind == .image {
            scroll.hasHorizontalScroller = true; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
            scroll.drawsBackground = true; scroll.backgroundColor = .controlBackgroundColor
            main = scroll
        } else {
            let view = AVPlayerView(); view.player = player; view.controlsStyle = .inline
            if artifact.kind == .video {
                view.controlsStyle = .floating; view.videoGravity = .resizeAspect
                videoPlayerView = view
                // AVKit can become trimmable after AVPlayerItem reaches ready.
                // Observe the capability itself so the button cannot stay stale.
                videoLoadObservation = view.observe(\.canBeginTrimming,options:[.initial,.new]) { [weak self] _,_ in
                    Task { @MainActor in self?.updateControls() }
                }
                let container = NSView(); view.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(view)
                NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo:container.leadingAnchor),view.trailingAnchor.constraint(equalTo:container.trailingAnchor),view.topAnchor.constraint(equalTo:container.topAnchor),view.bottomAnchor.constraint(equalTo:container.bottomAnchor)])
                videoCropFrame.imageScaling = .scaleProportionallyUpOrDown; videoCropFrame.isHidden = true
                videoCropFrame.wantsLayer = true; videoCropFrame.layer?.backgroundColor = NSColor.black.cgColor
                videoCropFrame.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(videoCropFrame)
                NSLayoutConstraint.activate([videoCropFrame.leadingAnchor.constraint(equalTo:container.leadingAnchor),videoCropFrame.trailingAnchor.constraint(equalTo:container.trailingAnchor),videoCropFrame.topAnchor.constraint(equalTo:container.topAnchor),videoCropFrame.bottomAnchor.constraint(equalTo:container.bottomAnchor)])
                let crop = VideoCropView(); crop.sourceSize = CGSize(width:artifact.width,height:artifact.height)
                crop.isHidden = true; crop.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(crop); videoCropView = crop
                NSLayoutConstraint.activate([crop.leadingAnchor.constraint(equalTo:container.leadingAnchor),crop.trailingAnchor.constraint(equalTo:container.trailingAnchor),crop.topAnchor.constraint(equalTo:container.topAnchor),crop.bottomAnchor.constraint(equalTo:container.bottomAnchor)])
                crop.onChange = { [weak self] _ in self?.updateControls() }
                main = container
                if let overlay = view.contentOverlayView {
                    let poster = RecordingPosterView(); poster.identifier = NSUserInterfaceItemIdentifier("RecordingPoster")
                    videoPoster = poster
                    poster.imageScaling = .scaleProportionallyUpOrDown; poster.image = artifact.preview
                    poster.translatesAutoresizingMaskIntoConstraints = false; overlay.addSubview(poster)
                    NSLayoutConstraint.activate([poster.leadingAnchor.constraint(equalTo:overlay.leadingAnchor),poster.trailingAnchor.constraint(equalTo:overlay.trailingAnchor),poster.topAnchor.constraint(equalTo:overlay.topAnchor),poster.bottomAnchor.constraint(equalTo:overlay.bottomAnchor)])
                    let play = NSButton(image:NSImage(systemSymbolName:"play.circle.fill",accessibilityDescription:"Play recording")!,target:self,action:#selector(togglePlayback))
                    play.identifier = NSUserInterfaceItemIdentifier("VideoPlayback"); play.isBordered = false; play.contentTintColor = .white
                    videoPlayButton = play
                    play.symbolConfiguration = .init(pointSize:44,weight:.regular); play.translatesAutoresizingMaskIntoConstraints = false
                    overlay.addSubview(play)
                    NSLayoutConstraint.activate([play.centerXAnchor.constraint(equalTo:overlay.centerXAnchor),play.centerYAnchor.constraint(equalTo:overlay.centerYAnchor)])
                    playbackObservation = player?.observe(\.rate,options:[.new]) { [weak poster,weak play] player,_ in
                        guard player.rate > 0 else { return }
                        Task { @MainActor in poster?.isHidden = true; play?.isHidden = true }
                    }
                    if poster.image == nil {
                        let generator = AVAssetImageGenerator(asset:AVURLAsset(url:artifact.url))
                        generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width:2200,height:1800)
                        previewGenerator = generator
                        previewTask = Task { [weak self, weak poster] in
                            do {
                                guard let track = try await generator.asset.loadTracks(withMediaType: .video).first else {
                                    throw ShotError("No video track to preview.")
                                }
                                let first = try await VideoEditing.firstFrameTime(track)
                                let frame = try await generator.image(at: first).image
                                guard !Task.isCancelled else { return }
                                poster?.image = NSImage(cgImage:frame,size:NSSize(width:frame.width,height:frame.height))
                            } catch {
                                if !Task.isCancelled { self?.status.stringValue = "Press Play to preview" }
                            }
                        }
                    }
                }
                videoTask = Task { [weak self] in
                    guard let self, let item = player?.currentItem else { return }
                    defer { videoTask = nil; updateControls() }
                    do {
                        videoDuration = try await item.asset.load(.duration).seconds
                        guard !Task.isCancelled else { return }
                    } catch { status.stringValue = error.localizedDescription }
                }
            } else {
                audioPlay.target = self
                audioPlay.action = #selector(togglePlayback)
                audioPlay.bezelStyle = .rounded
                audioPlay.identifier = NSUserInterfaceItemIdentifier("AudioPlayback")
                ShotUI.icon("play.fill", on: audioPlay)
                audioPlay.widthAnchor.constraint(equalToConstant: 88).isActive = true
                timeline.target = self
                timeline.action = #selector(seekAudio)
                timeline.isEnabled = false
                timeline.setAccessibilityLabel("Playback position")
                timeline.widthAnchor.constraint(equalToConstant: 192).isActive = true
                timeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                let playback = NSStackView(views: [audioPlay, timeline, timeLabel])
                playback.spacing = 12
                let audioCard = NSStackView(views: [ShotUI.heading("Audio recording", symbol: "waveform"), playback])
                audioCard.orientation = .vertical
                audioCard.alignment = .leading
                audioCard.spacing = 14
                audioCard.edgeInsets = NSEdgeInsets(top: 14, left: 24, bottom: 14, right: 24)
                // A paused player may never issue a periodic tick after loading.
                durationObservation = player?.currentItem?.observe(\.duration, options: [.initial, .new]) { [weak self] _, _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.updateAudioTime(self.player?.currentTime().seconds ?? 0)
                    }
                }
                timeObserver = player?.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] time in
                    Task { @MainActor in self?.updateAudioTime(time.seconds) }
                }
                playbackObservation = player?.observe(\.rate,options:[.new]) { [weak self] player,_ in
                    let playing = player.rate > 0
                    Task { @MainActor in
                        self?.audioPlay.title = playing ? "Pause" : "Play"
                        self?.audioPlay.image = NSImage(systemSymbolName:playing ? "pause.fill" : "play.fill",accessibilityDescription:nil)
                    }
                }
                main = audioCard
            }
        }
        let footer = NSStackView(); footer.spacing = 12; footer.alignment = .centerY
        footer.edgeInsets = NSEdgeInsets(top:0,left:14,bottom:0,right:14)
        if artifact.kind == .image {
            footer.addArrangedSubview(zoom)
            let fit = NSButton(image: NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Fit image")!, target: self, action: #selector(fitImage))
            fit.isBordered = false
            fit.toolTip = "Fit image (⌘0)"
            footer.addArrangedSubview(fit)
        }
        if artifact.kind == .video && artifact.hasAudio { audio.state = .on; footer.addArrangedSubview(audio) }
        dimensions.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular); dimensions.textColor = .secondaryLabelColor
        dimensions.lineBreakMode = .byTruncatingTail; dimensions.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        footer.addArrangedSubview(dimensions)
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal); footer.addArrangedSubview(spacer)
        status.font = .systemFont(ofSize:11); status.textColor = .secondaryLabelColor; status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.defaultLow,for:.horizontal); footer.addArrangedSubview(status)
        let reveal = NSButton(image:NSImage(systemSymbolName:"folder",accessibilityDescription:"Show capture in Finder")!,target:self,action:#selector(revealDraft))
        reveal.bezelStyle = .inline; reveal.isBordered = false; reveal.toolTip = "Show capture in Finder"; footer.addArrangedSubview(reveal)
        var workspaceTop = content.topAnchor
        if artifact.kind == .image {
            let tools = NSStackView(views: EditorTool.allCases.compactMap { toolButtons[$0] })
            tools.spacing = 6
            let style = NSStackView(views: [color, stroke, font])
            style.spacing = 8
            for view in [tools, style] {
                view.translatesAutoresizingMaskIntoConstraints = false
                content.addSubview(view)
            }
            let strip = NSLayoutGuide()
            content.addLayoutGuide(strip)
            NSLayoutConstraint.activate([
                strip.topAnchor.constraint(equalTo: content.topAnchor),
                strip.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                strip.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                strip.heightAnchor.constraint(equalToConstant: 50),
                tools.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 16),
                tools.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
                style.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -16),
                style.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
                style.leadingAnchor.constraint(greaterThanOrEqualTo: tools.trailingAnchor, constant: 12)
            ])
            workspaceTop = strip.bottomAnchor
        }
        main.translatesAutoresizingMaskIntoConstraints = false; footer.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(main); content.addSubview(footer)
        let available = NSScreen.underPointer.visibleFrame.insetBy(dx:16,dy:16)
        let maximum = window.contentRect(forFrameRect:available).size
        var mediaBottom = footer.topAnchor
        if let notice = artifact.notice {
            let warning = NSTextField(wrappingLabelWithString:notice)
            warning.identifier = NSUserInterfaceItemIdentifier("CaptureWarning")
            warning.font = .systemFont(ofSize:11); warning.textColor = .systemOrange
            warning.maximumNumberOfLines = compact ? 4 : 8; warning.toolTip = notice
            warning.translatesAutoresizingMaskIntoConstraints = false; warning.preferredMaxLayoutWidth = compact ? 392 : 740
            content.addSubview(warning)
            NSLayoutConstraint.activate([
                warning.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:14),
                warning.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-14),
                warning.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-8)
            ])
            mediaBottom = warning.topAnchor
        }
        NSLayoutConstraint.activate([
            main.leadingAnchor.constraint(equalTo:content.leadingAnchor), main.trailingAnchor.constraint(equalTo:content.trailingAnchor),
            main.topAnchor.constraint(equalTo:workspaceTop), main.bottomAnchor.constraint(equalTo:mediaBottom),
            footer.leadingAnchor.constraint(equalTo:content.leadingAnchor), footer.trailingAnchor.constraint(equalTo:content.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo:content.bottomAnchor), footer.heightAnchor.constraint(equalToConstant:40),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant:min(compact ? initialSize.width : 700,maximum.width)),
            content.widthAnchor.constraint(lessThanOrEqualToConstant:min(compact ? initialSize.width : 1100,maximum.width)),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant:min(compact ? initialSize.height : 380,maximum.height)),
            content.heightAnchor.constraint(lessThanOrEqualToConstant:min(compact ? initialSize.height : maximum.height,maximum.height))
        ])
        window.contentView = content
        window.setContentSize(NSSize(width:min(initialSize.width,maximum.width),height:min(initialSize.height,maximum.height)))
        let size = window.frame.size
        window.setFrameOrigin(compact ? CGPoint(x:available.maxX-size.width,y:available.minY) : CGPoint(x:available.midX-size.width/2,y:available.midY-size.height/2))
        resizeObserver = NotificationCenter.default.addObserver(forName:NSView.frameDidChangeNotification,object:scroll.contentView,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.canvas?.relayout(); self?.updateControls() }
        }
        scroll.contentView.postsFrameChangedNotifications = true
        content.layoutSubtreeIfNeeded(); canvas?.relayout(); updateControls()
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) is not supported") }
    private func setupControls() {
        for tool in EditorTool.allCases {
            let button = NSButton(image:NSImage(systemSymbolName:tool.symbol,accessibilityDescription:tool.rawValue)!,target:self,action:#selector(toolClicked))
            button.identifier = NSUserInterfaceItemIdentifier(tool.rawValue)
            button.title = tool.rawValue
            button.imagePosition = .imageLeading
            button.toolTip = "\(tool.rawValue) (\(tool.shortcut.uppercased()))"
            button.setAccessibilityLabel(tool.rawValue); button.setButtonType(.pushOnPushOff); button.bezelStyle = .texturedRounded
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            toolButtons[tool] = button
        }
        color.color = MarkColor.red.nsColor; color.colorChanged = { [weak self] in self?.styleChanged() }
        color.widthAnchor.constraint(equalToConstant:30).isActive = true; color.heightAnchor.constraint(equalToConstant:26).isActive = true
        color.setAccessibilityLabel("Annotation color")
        stroke.addItems(withTitles:["2 px","4 px","6 px","10 px","16 px"]); stroke.selectItem(at:2)
        stroke.target = self; stroke.action = #selector(styleChanged); stroke.setAccessibilityLabel("Line thickness")
        font.addItems(withTitles:["16 pt","24 pt","32 pt","48 pt","64 pt","96 pt"]); font.selectItem(at:3)
        font.target = self; font.action = #selector(styleChanged); font.setAccessibilityLabel("Text size")
        for (button,symbol,label,action) in [(undoButton,"arrow.uturn.backward","Undo",#selector(undo)),(redoButton,"arrow.uturn.forward","Redo",#selector(redo)),(deleteButton,"trash","Delete annotation",#selector(deleteMark))] {
            button.image = NSImage(systemSymbolName:symbol,accessibilityDescription:label); button.target = self; button.action = action
            button.toolTip = label; button.setAccessibilityLabel(label); button.isBordered = false
            button.contentTintColor = .labelColor
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        }
        zoom.addItems(withTitles:["Fit","Fit width","50%","100%","200%","400%"])
        if artifact.height > artifact.width * 3 { zoom.selectItem(at:1) }
        zoom.target = self; zoom.action = #selector(zoomChanged); zoom.controlSize = .small
        zoom.setAccessibilityLabel("Zoom")
        savePath.target = self; savePath.action = #selector(saveAndCopyPath); savePath.bezelStyle = .rounded
        savePath.toolTip = "Save and copy the full file path in shell-safe single quotes"
        saveMedia.target = self; saveMedia.action = #selector(saveAndCopyMedia); saveMedia.bezelStyle = .rounded; saveMedia.bezelColor = .controlAccentColor
        saveMedia.toolTip = artifact.kind == .image ? "Save and copy the edited image for pasting" : "Save and copy the recording file for pasting"
        saveMedia.setAccessibilityLabel("Save & Copy Media")
        save.target = self; save.action = #selector(saveOnly); save.bezelStyle = .rounded
        cropApply.target = self; cropApply.action = #selector(applyCrop); cropApply.bezelStyle = .rounded; cropApply.bezelColor = .controlAccentColor
        cropCancel.target = self; cropCancel.action = #selector(cancelCrop); cropCancel.bezelStyle = .rounded
        save.toolTip = "Save to \(saveSettings.folder.path) (⌘S)"
        savePath.toolTip?.append(" (⌥⌘S)")
        saveMedia.toolTip?.append(" (⇧⌘S)")
        ShotUI.icon("doc.on.doc", on: saveMedia)
        saveMedia.contentTintColor = .controlAccentColor
        actions = NSStackView(views:[save,savePath,saveMedia,cropCancel,cropApply]); actions.spacing = 8
        actions.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 6)
        for (button,symbol,action) in [(trimVideo,"timeline.selection",#selector(beginVideoTrim)),(cropVideo,"crop",#selector(beginVideoCrop)),(resetVideo,"arrow.counterclockwise",#selector(resetVideoEdits))] {
            button.target = self; button.action = action; button.bezelStyle = .texturedRounded
            button.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil); button.imagePosition = .imageLeading
            button.identifier = NSUserInterfaceItemIdentifier(button.title); button.setAccessibilityLabel(button.title)
        }
    }
    func toolbarDefaultItemIdentifiers(_ toolbar:NSToolbar) -> [NSToolbarItem.Identifier] {
        var ids: [NSToolbarItem.Identifier] = []
        if artifact.kind == .image { ids = [NSToolbarItem.Identifier("history")] }
        if artifact.kind == .video { ids = [NSToolbarItem.Identifier("videoTools")] }
        ids.append(.flexibleSpace); ids.append(NSToolbarItem.Identifier("save")); return ids
    }
    func toolbarAllowedItemIdentifiers(_ toolbar:NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    func toolbar(_ toolbar:NSToolbar,itemForItemIdentifier id:NSToolbarItem.Identifier,willBeInsertedIntoToolbar:Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier:id)
        switch id.rawValue {
        case "history": item.view = NSStackView(views:[undoButton,redoButton,deleteButton]); item.label = "History"
        case "videoTools": item.view = NSStackView(views:[trimVideo,cropVideo,resetVideo]); item.label = "Video editing"
        case "save": item.view = actions; item.label = "Save"
        default:return nil
        }
        if id.rawValue == "save" { item.visibilityPriority = .high }
        return item
    }
    func updateControls() {
        // Keep the displayed toolbar stable while export runs. The window blocks
        // input until it closes or a failed save restores editing.
        guard !busy else { return }
        if let document = editDocument, let canvas {
            let rect = canvas.pendingCrop ?? document.state.crop
            dimensions.stringValue = "\(Int(rect.width).formatted()) × \(Int(rect.height).formatted()) px"
            let cropping = canvas.tool == .crop
            toolButtons.forEach { $0.value.state = $0.key == canvas.tool ? .on : .off; $0.value.isEnabled = !busy }
            save.isHidden = cropping; savePath.isHidden = cropping; saveMedia.isHidden = cropping; cropApply.isHidden = !cropping; cropCancel.isHidden = !cropping
            cropApply.isEnabled = rect.width >= 2 && rect.height >= 2
            if let mark = canvas.selectedMark {
                color.color = mark.color.nsColor; canvas.color = mark.color; canvas.thickness = mark.thickness; canvas.fontSize = mark.fontSize
                stroke.selectItem(at:[2,4,6,10,16].firstIndex(of:Int(mark.thickness)) ?? 2)
                font.selectItem(at:[16,24,32,48,64,96].firstIndex(of:Int(mark.fontSize)) ?? 3)
            }
            font.isHidden = canvas.tool != .text && canvas.selectedMark?.kind != .text
            stroke.isHidden = !font.isHidden || cropping
            color.isHidden = cropping
            color.isEnabled = !cropping && !busy; font.isEnabled = !busy; stroke.isEnabled = !busy
            undoButton.isEnabled = document.history.canUndo && !cropping && !busy; redoButton.isEnabled = document.history.canRedo && !cropping && !busy
            deleteButton.isEnabled = canvas.selectedMark != nil && !cropping && !busy
            window?.isDocumentEdited = document.state != (savedState ?? ImageEditState(crop:CGRect(x:0,y:0,width:document.width,height:document.height)))
            if let error = document.persistenceError { status.stringValue = "Cannot keep draft edits: \(error.localizedDescription)" }
            else if cropping { status.stringValue = "Drag the crop handles · Return to apply · Esc to cancel" }
            else if status.stringValue.hasPrefix("Drag the crop") { status.stringValue = "" }
        } else if artifact.kind == .video {
            let rect = videoCropping ? videoCropView?.selection : videoEdits.crop
            let size = rect?.size ?? CGSize(width:artifact.width,height:artifact.height)
            let duration = (videoEdits.end ?? videoDuration)-videoEdits.start
            dimensions.stringValue = "\(Int(size.width).formatted()) × \(Int(size.height).formatted()) px · \(String(format:"%.2f",max(0,duration))) s"
            cropApply.isHidden = !videoCropping; cropCancel.isHidden = !videoCropping
            save.isHidden = videoCropping; savePath.isHidden = videoCropping; saveMedia.isHidden = videoCropping
            cropApply.isEnabled = (rect?.width ?? 0) >= 2 && (rect?.height ?? 0) >= 2 && videoTask == nil
            cropCancel.isEnabled = videoTask == nil
            trimVideo.isEnabled = videoTask == nil && !videoCropping && !trimming && videoPlayerView?.canBeginTrimming == true
            cropVideo.isEnabled = videoTask == nil && !trimming && !videoCropping && videoDuration > 0
            resetVideo.isEnabled = videoTask == nil && !trimming && videoEdits != VideoEdits()
            window?.isDocumentEdited = videoEdits != VideoEdits()
        } else {
            dimensions.stringValue = artifact.kind == .audio ? "AAC audio" : "\(artifact.width.formatted()) × \(artifact.height.formatted()) px"
            cropApply.isHidden = true; cropCancel.isHidden = true
        }
        savePath.isEnabled = !busy && !trimming; save.isEnabled = savePath.isEnabled; saveMedia.isEnabled = savePath.isEnabled
    }
    private func runCommand(_ key: String, flags: NSEvent.ModifierFlags) -> Bool {
        guard !busy, !trimming else { return false }
        if key == "s", canvas?.tool != .crop, !videoCropping {
            switch flags {
            case [.command]: saveOnly()
            case [.command, .shift]: saveAndCopyMedia()
            case [.command, .option]: saveAndCopyPath()
            default: return false
            }
            return true
        }
        if key == "\u{1b}", canvas?.tool == .crop || videoCropping { cancelCrop(); return true }
        if key == "\r", !cropApply.isHidden && cropApply.isEnabled { applyCrop(); return true }
        guard let canvas else { return false }
        if key == "0", flags == [.command] { fitImage(); return true }
        guard flags.isEmpty else { return false }
        if key == "\u{7f}", canvas.selectedMark != nil { deleteMark(); return true }
        if let tool = EditorTool.allCases.first(where: { $0.shortcut == key }) {
            canvas.setTool(tool)
            return true
        }
        return false
    }

    @objc private func fitImage() { zoom.selectItem(at: 0); zoomChanged() }

    private func updateAudioTime(_ seconds: Double) {
        guard let duration = player?.currentItem?.duration.seconds, duration.isFinite, duration > 0, seconds.isFinite else { return }
        timeline.isEnabled = true
        timeline.maxValue = duration
        if !timeline.isHighlighted { timeline.doubleValue = seconds }
        func clock(_ value: Double) -> String {
            let n = Int(max(0, value))
            return String(format: "%d:%02d", n / 60, n % 60)
        }
        timeLabel.stringValue = "\(clock(seconds)) / \(clock(duration))"
    }

    @objc private func seekAudio() {
        player?.seek(to: CMTime(seconds: timeline.doubleValue, preferredTimescale: 600))
    }

    @objc private func toolClicked(_ sender:NSButton) {
        guard let id = sender.identifier?.rawValue, let tool = EditorTool(rawValue:id) else { return }
        canvas?.setTool(tool); updateControls()
    }
    @objc private func styleChanged() {
        guard !busy else { return }
        canvas?.color = MarkColor(color.color); canvas?.thickness = CGFloat([2,4,6,10,16][stroke.indexOfSelectedItem])
        canvas?.fontSize = CGFloat([16,24,32,48,64,96][font.indexOfSelectedItem]); canvas?.updateStyle()
    }
    @objc private func zoomChanged() { canvas?.setZoom(zoom.indexOfSelectedItem) }
    @objc private func undo() { canvas?.commitText(); editDocument?.history.undo(); updateControls() }
    @objc private func redo() { canvas?.commitText(); editDocument?.history.redo(); updateControls() }
    @objc private func deleteMark() { canvas?.deleteSelection() }
    @objc private func applyCrop() {
        if videoCropping, let crop = videoCropView {
            guard videoTask == nil else { return }
            videoEdits.crop = VideoEdits.pixelCrop(crop.selection,in:crop.sourceSize)
            if videoEdits.crop == CGRect(origin:.zero,size:crop.sourceSize) { videoEdits.crop = nil }
            finishVideoCrop()
        } else { canvas?.applyCrop(); updateControls() }
    }
    @objc private func cancelCrop() {
        if videoCropping { guard videoTask == nil else { return }; finishVideoCrop() }
        else { canvas?.setTool(.select); updateControls() }
    }
    private func revealVideoFrame() {
        player?.pause(); previewTask?.cancel(); previewGenerator?.cancelAllCGImageGeneration()
        videoPoster?.isHidden = true; videoPlayButton?.isHidden = true
    }
    @objc private func beginVideoTrim() {
        guard !busy, videoTask == nil, !videoCropping, let view = videoPlayerView, view.canBeginTrimming else { return }
        revealVideoFrame(); trimming = true; updateControls()
        view.beginTrimming { [weak self] result in
            // AVKit restores toolbar states after invoking its completion handler.
            // Refresh on the next main-actor turn, after that cleanup has returned.
            Task { @MainActor [weak self] in
                guard let self else { return }
                if result == .okButton, let item = player?.currentItem {
                    videoEdits.start = item.reversePlaybackEndTime.isNumeric ? max(0,item.reversePlaybackEndTime.seconds) : 0
                    videoEdits.end = item.forwardPlaybackEndTime.isNumeric ? min(videoDuration,item.forwardPlaybackEndTime.seconds) : nil
                }
                trimming = false; updateControls()
            }
        }
    }
    @objc private func beginVideoCrop() {
        guard !busy, videoTask == nil, !trimming, let crop = videoCropView else { return }
        revealVideoFrame(); videoCropping = true
        // A paused original frame avoids retaining AVKit's floating controls backdrop
        // or Live Text overlay above the crop. Playback keeps its current composition.
        let time = player?.currentTime() ?? .zero
        videoTask = Task { [weak self] in
            guard let self else { return }
            defer { videoTask = nil; updateControls() }
            let asset = AVURLAsset(url:artifact.url), generator = AVAssetImageGenerator(asset:asset)
            generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width:2200,height:1800)
            generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
            do {
                guard let track = try await asset.loadTracks(withMediaType:.video).first else { throw ShotError("This file has no video.") }
                let range = try await track.load(.timeRange), interval = try await track.load(.minFrameDuration)
                let step = interval.isNumeric && interval.seconds > 0 ? interval.seconds : 1/Double(max(1,try await track.load(.nominalFrameRate)))
                let first = try await VideoEditing.firstFrameTime(track)
                let position = min(max(first.seconds, time.seconds), max(first.seconds, range.end.seconds - step))
                let image = try await generator.image(at:CMTime(seconds:position,preferredTimescale:60000)).image
                guard !Task.isCancelled else { return }
                videoCropFrame.image = NSImage(cgImage:image,size:CGSize(width:image.width,height:image.height))
                videoCropFrame.isHidden = false; videoPlayerView?.isHidden = true
                crop.selection = videoEdits.crop ?? CGRect(origin:.zero,size:crop.sourceSize); crop.isHidden = false
                status.stringValue = "Drag to move or resize · Return to apply · Esc to cancel"
            } catch { videoCropping = false; status.stringValue = error.localizedDescription }
        }
        updateControls()
    }
    private func finishVideoCrop() {
        videoCropping = false; videoCropView?.isHidden = true; videoCropFrame.isHidden = true; videoCropFrame.image = nil; videoPlayerView?.isHidden = false
        status.stringValue = ""
        refreshVideoComposition()
    }
    @objc private func resetVideoEdits() {
        guard !busy, videoTask == nil, !trimming else { return }
        videoEdits = VideoEdits(); player?.currentItem?.reversePlaybackEndTime = .zero; player?.currentItem?.forwardPlaybackEndTime = .invalid
        if videoCropping { videoCropping = false; videoCropView?.isHidden = true; videoCropFrame.isHidden = true; videoCropFrame.image = nil; videoPlayerView?.isHidden = false }
        refreshVideoComposition()
    }
    private func refreshVideoComposition() {
        guard let item = player?.currentItem else { return }
        videoTask = Task { [weak self] in
            guard let self else { return }
            defer { videoTask = nil; updateControls() }
            do {
                if let crop = videoEdits.crop { item.videoComposition = try await VideoEditing.composition(asset:item.asset,crop:crop) }
                else { item.videoComposition = nil }
                refreshVideoFrame()
            } catch { status.stringValue = error.localizedDescription }
        }
        updateControls()
    }
    private func refreshVideoFrame() {
        guard let player else { return }
        player.seek(to:player.currentTime(),toleranceBefore:.zero,toleranceAfter:.zero)
    }
    @objc private func saveAndCopyPath() { saveCapture(copy:.filePath) }
    @objc private func saveAndCopyMedia() { saveCapture(copy:.media) }
    @objc private func togglePlayback() {
        guard let player else { return }
        if player.rate > 0 { player.pause(); return }
        let duration = videoEdits.end ?? player.currentItem?.duration.seconds ?? .nan
        if duration.isFinite, duration > 0, player.currentTime().seconds >= duration - 0.1 {
            player.seek(to:CMTime(seconds:videoEdits.start,preferredTimescale:60000),toleranceBefore:.zero,toleranceAfter:.zero) { [weak player] finished in if finished { player?.play() } }
        } else { player.play() }
    }
    @objc private func saveOnly() { saveCapture(copy:.none) }
    @objc private func revealDraft() { NSWorkspace.shared.activateFileViewerSelecting([lastSavedURL ?? artifact.url]) }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        canvas?.commitText()
        if busy { return false }
        if let error = editDocument?.persistenceError {
            let alert = NSAlert(); alert.messageText = "These edits could not be kept in Drafts."
            alert.informativeText = "Keep the editor open to save your work. \(error.localizedDescription)"
            alert.addButton(withTitle:"Keep Open"); alert.addButton(withTitle:"Discard Edits")
            return alert.runModal() == .alertSecondButtonReturn
        }
        return true
    }
    func windowWillClose(_ notification:Notification) {
        previewTask?.cancel(); previewTask = nil; previewGenerator?.cancelAllCGImageGeneration(); previewGenerator = nil; playbackObservation = nil
        videoTask?.cancel(); videoLoadObservation = nil
        durationObservation = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver); self.timeObserver = nil }
        canvas?.commitText(); color.detachPanel(); player?.pause(); player = nil
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        onClose?()
    }
    private func saveCapture(copy:CaptureCopyMode) {
        guard !busy, !trimming, !videoCropping else { return }
        canvas?.commitText()
        guard let window else { return }
        let folder = saveSettings.folder
        let includeAudio = artifact.kind != .video || audio.state == .on || !artifact.hasAudio
        canvas?.editingEnabled = false
        (window as? EditorWindow)?.interactionBlocked = true
        status.stringValue = "Saving…"
        saveTask = Task { [self] in
            var succeeded = false
            defer {
                saveTask = nil; (window as? EditorWindow)?.interactionBlocked = false
                if !succeeded { canvas?.editingEnabled = true; updateControls() }
            }
            do {
                let source:URL
                if let document = editDocument { source = try await document.export() }
                else if artifact.kind == .image { source = artifact.url }
                else if artifact.kind == .video { source = try await VideoEditing.export(artifact.url,edits:videoEdits,includeAudio:includeAudio) }
                else { source = try await MediaExport.normalized(artifact.url,includeAudio:includeAudio) }
                defer { if artifact.kind != .image && source != artifact.url { try? FileManager.default.removeItem(at:source) } }
                lastSavedURL = try await saveCaptureFile(from:source,toFolder:folder,kind:artifact.kind,copy:copy,pasteboard:pasteboard)
                savedState = editDocument?.state; window.isDocumentEdited = false
                succeeded = true
                window.close()
            } catch { status.stringValue = error.localizedDescription }
        }
    }
}

private final class RecordingPosterView:NSImageView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

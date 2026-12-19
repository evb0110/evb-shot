import AppKit
import ScreenCaptureKit

@MainActor
private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AreaSelector {
    private var panels: [NSPanel] = []
    private var completion: ((CaptureSource?) -> Void)?

    func select(title:String = "Drag to select the area to capture", completion: @escaping (CaptureSource?) -> Void) {
        self.completion = completion
        for screen in NSScreen.screens {
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear
            panel.level = .screenSaver; panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.prompt = title
            view.finished = { [weak self] rect in
                let source = rect.map { selected in
                    CaptureSource.display(screen.displayID,
                        CGRect(x: selected.minX, y: screen.frame.height - selected.maxY,
                               width: selected.width, height: selected.height))
                }
                self?.finish(source)
            }
            panel.contentView = view
            panel.orderFrontRegardless()
            if screen == NSScreen.underPointer {
                panel.makeKey()
                panel.makeFirstResponder(view)
            }
            panels.append(panel)
        }
        NSCursor.crosshair.push()
    }

    private func finish(_ source: CaptureSource?) {
        panels.forEach { $0.orderOut(nil) }; panels.removeAll()
        NSCursor.pop()
        let callback = completion; completion = nil
        callback?(source)
    }
}

private final class SelectionView: NSView {
    var finished: ((CGRect?) -> Void)?
    var prompt = "Drag to select the area to capture"
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    private var anchor: CGPoint?
    private var rectangle: CGRect?
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        cancel.target = self; cancel.action = #selector(cancelSelection)
        cancel.bezelStyle = .rounded
        cancel.frame = CGRect(x: frame.width / 2 - 40, y: frame.height - 100, width: 80, height: 30)
        addSubview(cancel)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    @objc private func cancelSelection() { finished?(nil) }
    override func cancelOperation(_ sender: Any?) { cancelSelection() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelSelection() } else { super.keyDown(with: event) }
    }
    override func rightMouseDown(with event: NSEvent) { cancelSelection() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.38).setFill()
        let mask = NSBezierPath(rect: bounds)
        if let rectangle { mask.appendRect(rectangle); mask.windingRule = .evenOdd }
        mask.fill()
        if let rectangle {
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: rectangle); border.lineWidth = 2; border.stroke()
            let size = convertToBacking(rectangle).size
            let text = "\(Int(size.width.rounded())) × \(Int(size.height.rounded())) px"
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
            let extent = text.size(withAttributes: attributes)
            let x = max(14, min(bounds.width - extent.width - 14, rectangle.midX - extent.width / 2))
            let y = rectangle.maxY + 38 < bounds.height ? rectangle.maxY + 12 : max(10, rectangle.minY - 28)
            let badge = CGRect(origin: CGPoint(x: x, y: y), size: extent)
            NSColor.black.withAlphaComponent(0.82).setFill()
            NSBezierPath(roundedRect: badge.insetBy(dx: -10, dy: -5), xRadius: 8, yRadius: 8).fill()
            text.draw(in: badge, withAttributes: attributes)
        }
        guard rectangle == nil else { return }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]
        let size = prompt.size(withAttributes: attributes)
        let label = CGRect(x: bounds.midX - size.width / 2, y: bounds.height - 58, width: size.width, height: size.height)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: label.insetBy(dx: -16, dy: -8), xRadius: 18, yRadius: 18).fill()
        prompt.draw(in: label, withAttributes: attributes)
    }
    override func mouseDown(with event: NSEvent) { anchor = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let p = convert(event.locationInWindow, from: nil)
        cancel.isHidden = true
        rectangle = CGRect(x: min(p.x, anchor.x), y: min(p.y, anchor.y), width: abs(p.x - anchor.x), height: abs(p.y - anchor.y)).intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if let rectangle, rectangle.width >= 2, rectangle.height >= 2 { finished?(rectangle) }
        else { rectangle = nil; cancel.isHidden = false; needsDisplay = true }
    }
}

@MainActor
final class WindowPicker: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    struct Choice {
        let id: CGWindowID
        let name: String
        let title: String
        let size: CGSize
        let process: pid_t?
    }
    private let windows: [Choice]
    private var matches: [Choice] = []
    private let search = NSSearchField()
    private let table = NSTableView()
    private let choose = NSButton(title: "Choose Window", target: nil, action: nil)
    private let empty = NSTextField(labelWithString: "No matching windows")
    private var completion: ((CaptureSource?) -> Void)?

    convenience init(content: SCShareableContent, completion: @escaping (CaptureSource?) -> Void) {
        let choices = content.windows.filter {
            $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60 &&
            $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
        }.map { source in
            Choice(id: source.windowID, name: source.owningApplication?.applicationName ?? "Window",
                   title: source.title ?? "", size: source.frame.size, process: source.owningApplication?.processID)
        }
        self.init(choices: choices, completion: completion)
    }

    init(choices: [Choice], completion: @escaping (CaptureSource?) -> Void) {
        windows = choices
        self.completion = completion
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 404),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Choose a Window"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let contentView = window.contentView!
        search.placeholderString = "Search apps and window titles"
        search.delegate = self
        search.frame = CGRect(x: 16, y: 356, width: 488, height: 28)
        contentView.addSubview(search)
        window.initialFirstResponder = search
        let list = NSScrollView(frame: CGRect(x: 0, y: 60, width: 520, height: 284))
        list.hasVerticalScroller = true
        table.headerView = nil
        table.rowHeight = 48
        table.style = .inset
        let column = NSTableColumn(identifier: .init("window"))
        column.width = 490
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(confirm)
        table.setAccessibilityLabel("Available windows")
        list.documentView = table
        contentView.addSubview(list)
        empty.frame = CGRect(x: 16, y: 190, width: 488, height: 22)
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        contentView.addSubview(empty)
        choose.frame = CGRect(x: 360, y: 14, width: 144, height: 32)
        choose.target = self
        choose.action = #selector(confirm)
        choose.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPicker))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = CGRect(x: 268, y: 14, width: 84, height: 32)
        contentView.addSubview(choose)
        contentView.addSubview(cancel)
        refresh()
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func controlTextDidChange(_ notification: Notification) { refresh() }
    private func refresh() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = windows.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query)
        }
        table.reloadData()
        empty.isHidden = !matches.isEmpty
        choose.isEnabled = !matches.isEmpty
        if !matches.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let source = matches[row]
        let cell = NSTableCellView()
        let icon = NSImageView(frame: CGRect(x: 6, y: 8, width: 32, height: 32))
        if let pid = source.process { icon.image = NSRunningApplication(processIdentifier: pid)?.icon }
        if icon.image == nil { icon.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil) }
        cell.addSubview(icon)
        let name = source.name
        let title = NSTextField(labelWithString: source.title.isEmpty ? name : source.title)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        title.frame = CGRect(x: 48, y: 24, width: 416, height: 18)
        cell.addSubview(title)
        let detail = NSTextField(labelWithString: "\(name)  ·  \(Int(source.size.width)) × \(Int(source.size.height)) pt")
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.frame = CGRect(x: 48, y: 6, width: 416, height: 16)
        cell.addSubview(detail)
        return cell
    }
    @objc private func confirm() {
        guard matches.indices.contains(table.selectedRow) else { return }
        let source = CaptureSource.window(matches[table.selectedRow].id)
        let callback = completion
        completion = nil
        close()
        callback?(source)
    }
    @objc private func cancelPicker() { close() }
    func windowWillClose(_ notification: Notification) {
        let callback = completion
        completion = nil
        callback?(nil)
    }
}

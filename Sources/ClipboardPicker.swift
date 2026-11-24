import AppKit
import Carbon
import ApplicationServices

private final class ClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

private final class ClipTable: NSTableView {
    var choose: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: choose?()
        case kVK_Escape: window?.orderOut(nil)
        default: super.keyDown(with: event)
        }
    }
}

final class ClipboardPicker: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let history: ClipboardHistory
    private let notify: (String) -> Void
    private let panel: ClipPanel
    private let table = ClipTable()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let useButton = NSButton()
    private let clearButton = NSButton()
    private var displayed: [ClipEntry] = []
    private var target: NSRunningApplication?

    init(history: ClipboardHistory, notify: @escaping (String) -> Void) {
        self.history = history
        self.notify = notify
        panel = ClipPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 420),
                          styleMask: [.titled, .closable, .nonactivatingPanel, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        panel.title = "Clipboard History"
        panel.minSize = NSSize(width: 390, height: 260)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let column = NSTableColumn(identifier: .init("item"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 41
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(chooseEntry)
        table.choose = { [weak self] in self?.chooseEntry() }
        table.setAccessibilityLabel("Recent clipboard entries")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        useButton.title = "Use Selected Item"
        useButton.target = self
        useButton.action = #selector(chooseEntry)
        clearButton.title = "Clear History…"
        clearButton.target = self
        clearButton.action = #selector(clearHistory)
        let buttons = NSStackView(views: [clearButton, NSView(), useButton])
        for view in [hint, scroll, buttons] { view.translatesAutoresizingMaskIntoConstraints = false }
        let root = NSView()
        [hint, scroll, buttons].forEach(root.addSubview)
        panel.contentView = root
        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            hint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            hint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10)
        ])
        history.onUpdate = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.reload()
        }
    }

    func show() {
        if !panel.isVisible {
            target = NSWorkspace.shared.frontmostApplication
            let area = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.visibleFrame
            if let area {
                panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2,
                                             y: area.midY - panel.frame.height / 2))
            }
        }
        reload(preserveSelection: panel.isVisible)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(table)
    }

    private func reload(preserveSelection: Bool = true) {
        let selected = preserveSelection && displayed.indices.contains(table.selectedRow) ? displayed[table.selectedRow].id : nil
        displayed = history.entries
        table.reloadData()
        if !displayed.isEmpty {
            let row = displayed.firstIndex { $0.id == selected } ?? 0
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        let usage = AXIsProcessTrusted() ? "Return or double-click to paste." : "Return copies the selection. Press ⌘V to paste."
        hint.stringValue = history.status ?? (displayed.isEmpty ? "Copy text or a picture to start your history." : usage)
        clearButton.isEnabled = !displayed.isEmpty
        useButton.isEnabled = !displayed.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int { displayed.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard displayed.indices.contains(row) else { return nil }
        let entry = displayed[row]
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.image = entry.thumbnail.flatMap(NSImage.init(data:)) ?? NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: nil)
        icon.widthAnchor.constraint(equalToConstant: 42).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let text = NSTextField(labelWithString: entry.caption)
        text.lineBreakMode = .byTruncatingTail
        let cell = NSStackView(views: [icon, text])
        cell.spacing = 12
        cell.alignment = .centerY
        cell.setAccessibilityLabel(entry.caption)
        return cell
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "This removes the saved entries from this Mac."
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: panel) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.history.clear() }
        }
    }

    @objc private func chooseEntry() {
        guard displayed.indices.contains(table.selectedRow) else { return }
        let entry = displayed[table.selectedRow], destination = target
        panel.orderOut(nil)
        history.restore(entry) { [weak self] success in
            guard let self else { return }
            guard success else { self.notify("Couldn’t restore the clipboard item."); return }
            self.paste(to: destination, retries: 12)
        }
    }

    private func paste(to destination: NSRunningApplication?, retries: Int) {
        guard let destination, destination.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.processIdentifier,
              AXIsProcessTrusted() else {
            notify("Copied to clipboard. Press ⌘V to paste.")
            return
        }
        if !NSEvent.modifierFlags.intersection([.control, .shift, .command, .option]).isEmpty {
            if retries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.paste(to: destination, retries: retries - 1) }
            } else { notify("Copied to clipboard. Press ⌘V to paste.") }
            return
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            notify("Copied to clipboard. Press ⌘V to paste.")
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(destination.processIdentifier)
        up.postToPid(destination.processIdentifier)
    }
}

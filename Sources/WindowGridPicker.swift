import AppKit

private final class GridPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var dismiss: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { dismiss?() }
}

private final class GridView: NSView {
    private let columns = 6
    private let rows = 4
    private let gap: CGFloat = 4
    private var start: (Int, Int)?
    private var end: (Int, Int)?
    var onSelect: ((CGRect) -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func cell(_ event: NSEvent) -> (Int, Int) {
        let p = convert(event.locationInWindow, from: nil)
        let x = min(columns - 1, max(0, Int(floor(p.x * CGFloat(columns) / bounds.width))))
        let y = min(rows - 1, max(0, Int(floor(p.y * CGFloat(rows) / bounds.height))))
        return (x, y)
    }

    private var selection: CGRect? {
        guard let start, let end else { return nil }
        return CGRect(x: min(start.0, end.0), y: min(start.1, end.1),
                      width: abs(end.0 - start.0) + 1, height: abs(end.1 - start.1) + 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width / CGFloat(columns), h = bounds.height / CGFloat(rows)
        for row in 0..<rows {
            for col in 0..<columns {
                let active = selection?.contains(CGPoint(x: CGFloat(col) + 0.5, y: CGFloat(row) + 0.5)) == true
                (active ? NSColor.controlAccentColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
                let tile = NSRect(x: CGFloat(col) * w, y: CGFloat(row) * h, width: w, height: h)
                NSBezierPath(roundedRect: tile.insetBy(dx: gap/2, dy: gap/2), xRadius: 5, yRadius: 5).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = cell(event); end = start; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        end = cell(event); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        end = cell(event)
        guard let rect = selection else { return }
        onSelect?(CGRect(x: rect.minX / CGFloat(columns), y: rect.minY / CGFloat(rows),
                         width: rect.width / CGFloat(columns), height: rect.height / CGFloat(rows)))
    }
}

final class WindowGridPicker: NSObject, NSWindowDelegate {
    private var panel: GridPanel?
    private var callback: ((CGRect) -> Void)?

    func show(onSelect: @escaping (CGRect) -> Void) {
        dismiss()
        let frame = NSRect(x: 0, y: 0, width: 400, height: 270)
        let panel = GridPanel(contentRect: frame, styleMask: [.titled, .closable, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.title = "Choose Grid Region"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.dismiss = { [weak self] in self?.dismiss() }
        let content = NSView(frame: frame)
        let label = NSTextField(labelWithString: "Drag across the cells your window should fill.")
        label.frame = NSRect(x: 20, y: 229, width: 365, height: 20)
        let grid = GridView(frame: NSRect(x: 18, y: 18, width: 364, height: 196))
        grid.setAccessibilityLabel("Six-column, four-row window placement grid")
        grid.onSelect = { [weak self] rect in
            let perform = self?.callback
            self?.dismiss()
            DispatchQueue.main.async { perform?(rect) }
        }
        content.addSubview(label)
        content.addSubview(grid)
        panel.contentView = content
        self.panel = panel
        callback = onSelect
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2,
                                         y: area.midY - panel.frame.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(grid)
    }

    private func dismiss() {
        panel?.orderOut(nil)
        panel = nil
        callback = nil
    }
    func windowWillClose(_ notification: Notification) { dismiss() }
}
